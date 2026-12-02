import FitraCore
import SwiftUI

/// La conversation en texte avec l'IA de démonstration. Avant le premier message : l'accord qui NOMME l'IA tierce. Rien n'est envoyé sans un geste
/// (« Envoyer », « Réessayer »), rien n'est gardé sur le téléphone, et « Arrêter et signaler » efface la conversation.
/// Les pièces jointes (galerie, appareil photo, Fichiers) passent par `BoutonJoindre` : un aperçu d'abord, rien ne part avant « Envoyer » ; « Fermer »
/// efface leurs fichiers. Tant qu'une pièce attend, la feuille ne se ferme pas d'un glissement (pour que « Fermer » efface tout).
struct ConversationView: View {
    @State var modele: ModeleConversation
    /// « Relier de nouveau » sous l'erreur « appareil révoqué » (la conversation de démo) ; absent pour « Mon ordinateur ».
    var relierDeNouveau: (() -> Void)? = nil

    /// `signalerDesLOuverture` : la feuille « Arrêter et signaler » ouverte d'emblée (les captures de l'App Store) ; ouvrir la feuille n'envoie rien.
    init(modele: ModeleConversation, relierDeNouveau: (() -> Void)? = nil, signalerDesLOuverture: Bool = false) {
        _modele = State(initialValue: modele)
        self.relierDeNouveau = relierDeNouveau
        _signalerOuvert = State(initialValue: signalerDesLOuverture)
    }
    @State private var signalerOuvert = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if modele.ecran == .accordRequis {
                    AccordView(modele: modele, plusTard: { dismiss() })
                } else {
                    conversation
                }
            }
            .navigationTitle(Textes.conversationTitre)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Textes.fermer) { modele.fermer(); dismiss() } }
                if modele.ecran != .accordRequis {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button(Textes.nouvelleConversation) { modele.nouvelleConversation() }
                            // « Arrêter et signaler » n'existe que pour la démonstration (IA tierce) : sur SON ordinateur, il n'y a pas de service de Fitra à qui signaler
                            if modele.signalementDisponible { Button(Textes.signalerTitre, role: .destructive) { signalerOuvert = true } }
                        } label: { Image(systemName: "ellipsis.circle").accessibilityLabel(Textes.conversationMenu) }
                    }
                }
            }
        }
        .sheet(isPresented: $signalerOuvert) { SignalerView(modele: modele) }
        .interactiveDismissDisabled(!modele.pieces.isEmpty || modele.ecran == .enCours)
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            ScrollViewReader { lecteur in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(Textes.phraseIA).font(.footnote).foregroundStyle(.secondary)
                        if !modele.signalementDisponible { Text(Textes.personneSeulementOuvert).font(.footnote).foregroundStyle(.secondary) }
                        ForEach(modele.messages) { m in bulle(m).id(m.id) }
                    }
                    .padding(16)
                }
                .onChange(of: modele.messages.last?.texte) { _, _ in
                    if let dernier = modele.messages.last { lecteur.scrollTo(dernier.id, anchor: .bottom) }
                }
            }
            etat
            ApercuDesPieces(modele: modele)
            saisie
        }
    }

    // MARK: - les messages

    @ViewBuilder private func bulle(_ m: MessageAffiche) -> some View {
        VStack(alignment: m.role == .personne ? .trailing : .leading, spacing: 4) {
            if !m.pieces.isEmpty {
                HStack(spacing: 6) { ForEach(m.pieces) { VignetteDePiece(piece: $0).frame(width: 56, height: 56) } }
            }
            if m.etat == .retenu {
                Text(Textes.reponseRetenue).italic().foregroundStyle(.secondary)
            } else if m.texte.isEmpty && m.etat == .enCours {
                ProgressView()
            } else if !m.texte.isEmpty {
                Text(m.texte)
                    .padding(10)
                    .background(m.role == .personne ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                    .textSelection(.enabled)
            }
            if let note = Textes.note(m.etat) { Text(note).font(.footnote).foregroundStyle(.secondary) }
            if peutReessayer(m) { Button(Textes.reessayer) { Task { await modele.reessayer() } }.font(.footnote) }
        }
        .frame(maxWidth: .infinity, alignment: m.role == .personne ? .trailing : .leading)
    }

    private func peutReessayer(_ m: MessageAffiche) -> Bool {
        guard m.id == modele.messages.last?.id, m.role == .ia, modele.ecran == .pret else { return false }
        switch m.etat {
        case .interrompu, .arrete, .retenu, .enErreur: return true
        default: return false
        }
    }

    // MARK: - l'état, la saisie

    @ViewBuilder private var etat: some View {
        switch modele.ecran {
        case .refuse(let motifs):
            VStack(alignment: .leading, spacing: 4) {
                Text(Textes.refuseDemo)
                Text(Textes.refuseTrouve(motifs)).font(.footnote)
            }
            .foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 6)
        case .erreur(let e):
            VStack(alignment: .leading, spacing: 6) {
                Text(Textes.erreurConversation(e)).foregroundStyle(.red)
                if modele.appareilRevoque, let relier = relierDeNouveau {
                    Button(Textes.relierDeNouveau) { modele.fermer(); relier(); dismiss() }.buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 6)
        case .messageTropLong:
            Text(Textes.messageTropLong).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 6)
        case .conversationPleine:
            HStack {
                Text(Textes.conversationPleine)
                Button(Textes.nouvelleConversation) { modele.nouvelleConversation() }
            }.padding(.horizontal, 16).padding(.vertical, 6)
        case .signalementEnvoye:
            Text(Textes.signalementEnvoye).padding(.horizontal, 16).padding(.vertical, 6)
        case .rienASignaler:
            Text(Textes.signalementRienASignaler).padding(.horizontal, 16).padding(.vertical, 6)
        case .signalementEnEchec(let e):
            VStack(alignment: .leading, spacing: 4) {
                Text(Textes.signalementEchec).foregroundStyle(.red)
                Text(Textes.erreurConversation(e)).font(.footnote)
                HStack {
                    Button(Textes.reessayer) { Task { await modele.reessayerLeSignalement() } }
                    Button(Textes.renoncer) { modele.abandonnerLeSignalement() }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 6)
        case .accordRequis, .pret, .enCours:
            EmptyView()
        }
    }

    private var saisie: some View {
        HStack(alignment: .bottom, spacing: 8) {
            BoutonJoindre(modele: modele)
            TextField(Textes.ecrisTonMessage, text: Bindable(modele).saisie, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
            if modele.ecran == .enCours {
                Button(Textes.arreter) { modele.arreter() }.buttonStyle(.bordered)
            } else {
                Button(Textes.envoyer) { Task { await modele.envoyer() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!modele.peutEnvoyer)
            }
        }
        .padding(12)
    }
}

/// L'accord qui NOMME l'IA tierce (règle 5.1.2(i) d'Apple), avec le texte de la session 2 dans la langue de la personne, et DEUX boutons explicites
/// de même poids : « J'accepte » et « Non merci ». Rien n'est précoché, rien ne s'accepte en silence.
struct AccordView: View {
    let modele: ModeleConversation
    let plusTard: () -> Void
    private let langue = LangueConversation.choisir(preferees: Locale.preferredLanguages)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(TextesAccordIA.titre(langue)).font(.title3.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(TextesAccordIA.texte(langue))
                    Text(TextesAccordIA.eviter(langue))
                }
            }
            Button(TextesAccordIA.accepter(langue)) { modele.accepterLAccord() }
                .buttonStyle(.borderedProminent).controlSize(.large)
            Button(TextesAccordIA.refuser(langue), action: plusTard)
                .buttonStyle(.bordered).controlSize(.large)
        }
        .padding(24)
        .environment(\.layoutDirection, langue == .ar ? .rightToLeft : .leftToRight)
    }
}

/// « Arrêter cette conversation et signaler » : le motif, ce qui part (la dernière réponse seulement), et le geste qui l'envoie.
struct SignalerView: View {
    let modele: ModeleConversation
    @State private var motif: MotifSignalement = .offensant
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section { Text(Textes.signalerExplication) }
                Section {
                    Picker(Textes.signalerMotif, selection: $motif) {
                        ForEach(MotifSignalement.allCases, id: \.self) { Text(Textes.libelle($0)).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
                Section {
                    Button(Textes.signalerEnvoyer, role: .destructive) { Task { await modele.arreterEtSignaler(motif: motif); dismiss() } }
                }
            }
            .navigationTitle(Textes.signalerTitre)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Textes.renoncer) { dismiss() } } }
        }
    }
}
