import FitraCore
import SwiftUI

/// « Mon ordinateur » : relier cet iPhone à l'IA qui tourne sur l'ordinateur de la personne, par le pont réseau de l'appli. Deux voies pour le code :
/// la caméra, ou un champ pour le coller (le simulateur n'a pas de caméra). Rien ne démarre à l'ouverture de l'écran : seulement un geste (scanner, relier,
/// rouvrir, délier). L'écran dit honnêtement que l'IA répond quand Fitra est ouvert : le pont se ferme en arrière-plan.
struct PersonneView: View {
    let modele: ModelePersonne
    @State private var scanOuvert = false
    @State private var collage = ""
    @State private var parler: FeuilleParler?
    @Environment(\.dismiss) private var fermer

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(Textes.personneExplication)
                    Text(Textes.personneSeulementOuvert).font(.footnote).foregroundStyle(.secondary)
                }
                // le verrou de l'appareil (visage, empreinte, sinon le code) d'abord : sans lui, rien de ce qui suit n'est offert
                if modele.verrou != .ouvert { verrouFerme } else { contenu }
            }
            .navigationTitle(Textes.personneTitre)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Textes.fermer) { fermer() } } }
            .interactiveDismissDisabled(modele.ecran == .enCours)
        }
        .sheet(isPresented: $scanOuvert) { LecteurQRView(surLu: relierDepuisLaCamera) }
        // « Parler à mon IA » (décision du propriétaire, spec §1.11 a) : la coquille du cockpit sur /parler ; la conversation native en secours seulement
        .sheet(item: $parler) { f in
            switch f.ouverture {
            case .coquille(let c): CoquilleView(modele: c, personne: modele)
            case .conversation(let m): ConversationView(modele: m)
            }
        }
    }

    /// Sans aucun code sur l'iPhone, le chemin « personne » reste fermé ; sinon, un geste redemande le verrou.
    @ViewBuilder private var verrouFerme: some View {
        if modele.verrou == .sansCode {
            Section { Text(Textes.personneSansCode) }
        } else {
            Section { Button(Textes.personneDeverrouiller) { Task { await modele.deverrouiller() } } }
        }
    }

    @ViewBuilder private var contenu: some View {
        switch modele.ecran {
        case .aucune, .erreur:
            saisieDuCode
        case .enCours:
            Section { HStack(spacing: 12) { ProgressView(); Text(Textes.personneEnCours) } }
        case .attenteDuOui:
            Section {
                HStack(spacing: 12) { ProgressView(); Text(Textes.personneDisOui) }
                Button(Textes.annuler) { modele.oublier() }
            }
        case .endormie:
            Section {
                Text(Textes.personneEndormie)
                Button(Textes.personneRouvrir) { Task { await modele.revenirAuPremierPlan() } }
            }
        case .prete:
            Section {
                Button(Textes.parlerAMonIA) { parler = modele.parler(amorcage: AmorcageParLePont(), nettoyeur: NettoyeurWebKit(), langues: Locale.preferredLanguages).map(FeuilleParler.init) }
                    .buttonStyle(.borderedProminent)
            }
            Section {
                Button(Textes.personneDelier, role: .destructive) { modele.oublier(); NettoyeurWebKit.effacerEnFond() }
                Text(Textes.personneDelierExplication).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var saisieDuCode: some View {
        if case .erreur(let e) = modele.ecran {
            Section {
                Text(TextesPersonne.erreur(e)).foregroundStyle(.red)
                if modele.peutReessayer { Button(Textes.reessayer) { Task { await modele.reessayer() } } }
            }
        }
        Section { Button(Textes.personneScanner) { scanOuvert = true } }
        Section(Textes.personneColler) {
            TextField(Textes.personneCodePlaceholder, text: $collage, axis: .vertical)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            Button(Textes.personneRelier) { let texte = collage; collage = ""; Task { await modele.relierDepuisLeCollage(texte) } }
                .disabled(collage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    /// La caméra a lu un QR : son texte part au pont TEL QUEL (c'est le geste de la personne qui l'a présenté à la caméra).
    private func relierDepuisLaCamera(_ texte: String) {
        scanOuvert = false
        Task { await modele.relier(qr: texte) }
    }
}

/// Ce que « Parler à mon IA » a ouvert, en feuille (par son OBJET : une feuille qui lit un @State optionnel l'a déjà vu nil, et s'est ouverte blanche).
struct FeuilleParler: Identifiable {
    let id = UUID()
    let ouverture: ModelePersonne.Parler
    init(_ ouverture: ModelePersonne.Parler) { self.ouverture = ouverture }
}
