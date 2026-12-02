import FitraCore
import SwiftUI

/// La conversation en texte sur la montre, avec le MÊME client et le MÊME modèle que l'iPhone. Le champ de saisie est celui du système : la dictée part au
/// TOUCHER du champ (l'appli n'écoute jamais d'elle-même), le griffonnage et le clavier aussi. Rien ne part sans « Envoyer », rien n'est gardé sur la montre.
struct ConversationMontreView: View {
    let connexion: ModeleConnexion
    /// Ouvert par la complication « Micro » : le rappel « Touche le champ pour dicter. » reste affiché.
    let micro: Bool
    @State private var usage: ModeleUsageCharte?
    @State private var modele: ModeleConversation?

    var body: some View {
        Group {
            if case .reliee = connexion.ecran { contenuRelie } else { Text(Textes.relieDAbord).font(.footnote).multilineTextAlignment(.center) }
        }
        .navigationTitle(Textes.conversationTitre)
        .task { await preparer() }
    }

    @ViewBuilder private var contenuRelie: some View {
        if let usage, usage.usagePermis {
            if let modele {
                ConversationMontre(modele: modele, rappelDicter: micro)
            } else {
                // la conversation n'a pas pu s'ouvrir : on le dit, avec « Réessayer » (jamais une roue qui tourne sans fin)
                VStack(spacing: 6) {
                    Text(Textes.conversationIndisponible).font(.footnote).multilineTextAlignment(.center)
                    Button(Textes.reessayer) { Task { await preparer(encore: true) } }
                }
            }
        } else if let usage {
            raison(usage)
        } else {
            ProgressView()
        }
    }

    /// Pourquoi on ne parle pas encore : la charte est à accepter sur l'iPhone, ou on ne sait pas (pas de réseau, erreur).
    @ViewBuilder private func raison(_ usage: ModeleUsageCharte) -> some View {
        switch usage.etat {
        case .chargement, .ouvert, .annoncee:
            ProgressView()
        case .aAccepterSurLiPhone:
            Text(Textes.charteSurLiPhone).font(.footnote).multilineTextAlignment(.center)
        case .horsLigne:
            VStack(spacing: 6) {
                Text(Textes.pasDeReseau).font(.footnote).multilineTextAlignment(.center)
                Button(Textes.reessayer) { Task { await preparer(encore: true) } }
            }
        case .erreur:
            VStack(spacing: 6) {
                Text(Textes.charteNonLue).font(.footnote).multilineTextAlignment(.center)
                Button(Textes.reessayer) { Task { await preparer(encore: true) } }
            }
        }
    }

    private func preparer(encore: Bool = false) async {
        guard let pilote = connexion.pilote else { return }
        if usage == nil || encore {
            let u = usage ?? ModeleUsageCharte(liaison: pilote, horloge: pilote.horloge)
            usage = u
            await u.charger()
        }
        // une conversation NEUVE à chaque ouverture : rien n'est gardé d'une fois sur l'autre
        if modele == nil, usage?.usagePermis == true, let client = try? ClientIADemo.creer(fournisseur: pilote, horloge: pilote.horloge) {
            let stockage: any StockageAccord = (try? AccordDansUnFichier.parDefaut()) ?? AccordEnMemoireVolatile()
            modele = ModeleConversation(client: client, signalement: client, ia: .demo, accord: AccordIATierce(stockage: stockage), langues: Locale.preferredLanguages)
        }
    }
}

/// L'accord, puis les messages, la saisie, l'arrêt et le signalement.
struct ConversationMontre: View {
    @State var modele: ModeleConversation
    let rappelDicter: Bool
    @State private var signalerOuvert = false
    @Environment(\.dismiss) private var fermer
    private let langue = LangueConversation.choisir(preferees: Locale.preferredLanguages)

    var body: some View {
        ScrollView {
            if modele.ecran == .accordRequis {
                accord
            } else {
                conversation
            }
        }
        .environment(\.layoutDirection, langue == .ar ? .rightToLeft : .leftToRight)
        .sheet(isPresented: $signalerOuvert) { SignalerMontreView(modele: modele) }
    }

    // MARK: - l'accord qui nomme l'IA tierce (règle 5.1.2(i)), deux boutons explicites

    private var accord: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(TextesAccordIA.titre(langue)).font(.headline)
            Text(TextesAccordIA.texte(langue)).font(.footnote)
            Text(TextesAccordIA.eviter(langue)).font(.footnote)
            Button(TextesAccordIA.accepter(langue)) { modele.accepterLAccord() }.buttonStyle(.borderedProminent)
            Button(TextesAccordIA.refuser(langue)) { fermer() }
        }
    }

    // MARK: - la conversation

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !modele.signalementDisponible { Text(Textes.personneSeulementOuvert).font(.caption2).foregroundStyle(.secondary) }
            ForEach(modele.messages) { m in bulle(m) }
            etat
            TextField(Textes.ecrisTonMessage, text: Bindable(modele).saisie)
            if rappelDicter || (modele.messages.isEmpty && modele.saisie.isEmpty) { Text(Textes.touchePourDicter).font(.caption2).foregroundStyle(.secondary) }
            if modele.ecran == .enCours {
                Button(Textes.arreter) { modele.arreter() }
            } else {
                Button(Textes.envoyer) { Task { await modele.envoyer() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(modele.saisie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Button(Textes.nouvelleConversation) { modele.nouvelleConversation() }.font(.footnote)
            // « Arrêter et signaler » n'existe que pour la démonstration (IA tierce) : sur SON ordinateur, il n'y a pas de service de Fitra à qui signaler
            if modele.signalementDisponible { Button(Textes.signalerTitre, role: .destructive) { signalerOuvert = true }.font(.footnote) }
        }
    }

    @ViewBuilder private func bulle(_ m: MessageAffiche) -> some View {
        VStack(alignment: m.role == .personne ? .trailing : .leading, spacing: 2) {
            if m.etat == .retenu {
                Text(Textes.reponseRetenue).font(.footnote).italic().foregroundStyle(.secondary)
            } else if m.texte.isEmpty && m.etat == .enCours {
                ProgressView()
            } else if !m.texte.isEmpty {
                Text(m.texte).font(.footnote)
                    .padding(6)
                    .background(m.role == .personne ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
            }
            if let note = Textes.note(m.etat) { Text(note).font(.caption2).foregroundStyle(.secondary) }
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

    @ViewBuilder private var etat: some View {
        switch modele.ecran {
        case .refuse(let motifs):
            VStack(alignment: .leading, spacing: 2) {
                Text(Textes.refuseDemo).font(.footnote)
                Text(Textes.refuseTrouve(motifs)).font(.caption2)
            }.foregroundStyle(.red)
        case .erreur(let e):
            Text(Textes.erreurConversation(e)).font(.footnote).foregroundStyle(.red)
        case .messageTropLong:
            Text(Textes.messageTropLong).font(.footnote).foregroundStyle(.red)
        case .conversationPleine:
            Text(Textes.conversationPleine).font(.footnote)
        case .signalementEnvoye:
            Text(Textes.signalementEnvoye).font(.footnote)
        case .rienASignaler:
            Text(Textes.signalementRienASignaler).font(.footnote)
        case .signalementEnEchec(let e):
            VStack(alignment: .leading, spacing: 4) {
                Text(Textes.signalementEchec).font(.footnote).foregroundStyle(.red)
                Text(Textes.erreurConversation(e)).font(.caption2)
                Button(Textes.reessayer) { Task { await modele.reessayerLeSignalement() } }
                Button(Textes.renoncer) { modele.abandonnerLeSignalement() }
            }
        case .accordRequis, .pret, .enCours:
            EmptyView()
        }
    }
}

/// « Arrêter et signaler » : le motif, ce qui part (la dernière réponse seulement), le geste qui l'envoie.
struct SignalerMontreView: View {
    let modele: ModeleConversation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(Textes.signalerTitre).font(.headline)
                Text(Textes.signalerExplication).font(.footnote)
                ForEach(MotifSignalement.allCases, id: \.self) { motif in
                    Button(Textes.libelle(motif), role: .destructive) { Task { await modele.arreterEtSignaler(motif: motif); dismiss() } }
                }
                Button(Textes.renoncer) { dismiss() }
            }
        }
    }
}
