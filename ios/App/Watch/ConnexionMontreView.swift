import FitraCore
import SwiftUI

/// Relier LA MONTRE : son propre code, affiché sur la montre, à entrer sur le compte (jamais par l'iPhone : sa clé est la sienne). L'écran ne décide rien :
/// il montre l'état que `ModeleConnexion` traduit de la machine de liaison, comme sur l'iPhone, en plus petit.
struct ConnexionMontreView: View {
    @State var modele: ModeleConnexion
    @State private var deliaison: ModeleDeliaison?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text(Textes.badgeIA).font(.caption2.bold()).foregroundStyle(Color.accentColor)
                contenu
                // « Délier cet appareil » est ICI, hors de l'écran « reliée » : sa feuille ne se ferme pas quand l'écran dessous change après un refus du service.
                if modele.peutDelier {
                    Button(Textes.delierTitre) { deliaison = modele.modeleDeliaison(effacerAussi: Services.oublierLAccord) }.font(.footnote)
                }
                // l'IA de l'ordinateur de la personne, PAR L'IPHONE : il doit être ouvert (la montre n'ouvre aucune connexion réseau « bas niveau »)
                NavigationLink(Textes.personneOuvrir) { ConversationViaIPhoneView() }.font(.footnote)
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Fitra")
        .sheet(item: $deliaison) { DeliaisonMontreView(modele: $0) }
        .task { await modele.ouvrir() }
        .onChange(of: phase) { _, nouvelle in
            // la montre s'endort vite : le sondage s'arrête quand l'appli n'est plus au premier plan et reprend à son retour
            if nouvelle == .active { Task { await modele.ouvrir() } } else { modele.quitterLEcran() }
        }
    }

    @ViewBuilder private var contenu: some View {
        switch modele.ecran {
        case .debut:
            Text(Textes.phraseRelierMontre).font(.footnote).multilineTextAlignment(.center)
            bouton(Textes.relierMaMontre)
        case .enCours:
            ProgressView()
        case .code(let code):
            CodeMontreView(code: code, modele: modele)
            Button(Textes.nouveauCode) { Task { await modele.relier() } }
        case .question(let texte):
            Text(texte).font(.footnote).multilineTextAlignment(.center)
            if modele.pannePassagere { Text(Textes.pasDeReseau).font(.footnote).foregroundStyle(.red) }
            Button(Textes.oui) { Task { await modele.repondre(oui: true) } }.buttonStyle(.borderedProminent)
            Button(Textes.non) { Task { await modele.repondre(oui: false) } }
        case .reliee:
            RelieMontreView(connexion: modele)
        case .expire:
            Text(Textes.codeExpire).font(.footnote).foregroundStyle(.red)
            bouton(Textes.nouveauCode)
        case .aVerifier:
            Text(Textes.aVerifier).font(.footnote).multilineTextAlignment(.center)
            boutonRelierDeNouveau
        case .revoquee:
            // jamais une impasse, comme sur l'iPhone : le relecteur d'Apple supprime souvent le compte puis rouvre l'appli
            Text(Textes.revoquee).font(.footnote).multilineTextAlignment(.center)
            boutonRelierDeNouveau
        case .attendre(let secondes):
            Text(Textes.reessayerDans(secondes)).font(.footnote).multilineTextAlignment(.center)
        case .horsLigne:
            Text(Textes.pasDeReseau).font(.footnote).multilineTextAlignment(.center)
            bouton(Textes.reessayer)
        case .erreur(let raison):
            Text(Textes.erreur(raison)).font(.footnote).multilineTextAlignment(.center)
            bouton(Textes.reessayer)
        }
    }

    private func bouton(_ titre: String) -> some View {
        Button(titre) { Task { await modele.relier() } }.buttonStyle(.borderedProminent)
    }

    /// Une clé neuve et un code neuf : le geste de la personne est la confirmation que la machine exige.
    private var boutonRelierDeNouveau: some View {
        Button(Textes.relierDeNouveau) { Task { await modele.relierDeNouveau() } }.buttonStyle(.borderedProminent)
    }
}

/// Le code court en grand (pas de QR : le code se tape), la minuterie.
struct CodeMontreView: View {
    let code: CodeAffiche
    let modele: ModeleConnexion

    var body: some View {
        VStack(spacing: 6) {
            Text(CodeCourt.afficher(code.code))
                .font(.system(size: 26, weight: .semibold, design: .monospaced))
                .minimumScaleFactor(0.5).lineLimit(1)
                .accessibilityLabel(Textes.codeLu(code.code))
            Text(Textes.entreCeCode).font(.footnote).multilineTextAlignment(.center)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let reste = modele.resteSecondes(code)
                Text(reste > 0 ? Textes.valableEncore(reste) : Textes.codeExpire)
                    .font(.caption2).monospacedDigit().foregroundStyle(reste > 0 ? Color.secondary : Color.red)
            }
        }
    }
}

/// La montre est reliée.
struct RelieMontreView: View {
    let connexion: ModeleConnexion

    var body: some View {
        VStack(spacing: 6) {
            Text(Textes.relie).font(.footnote).multilineTextAlignment(.center)
            // la charte et l'accord sont lus DANS la conversation : si elle est fermée, l'écran dit pourquoi
            // la démo des relecteurs (la conversation du COMPTE) : SEULEMENT avec le droit `demo` de cette montre, comme sur l'iPhone
            if connexion.demoPermise {
                NavigationLink(Textes.parlerAMonIA, value: EcranMontre.conversation).buttonStyle(.borderedProminent)
            }
        }
    }
}
