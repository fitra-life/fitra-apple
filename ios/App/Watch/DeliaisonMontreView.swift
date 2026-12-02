import FitraCore
import SwiftUI

/// « Délier cet appareil » sur la montre : les mêmes gestes que sur l'iPhone, en plus petit. Rien ne part avant le geste ; au 204, la clé, les jetons et l'état
/// de la montre sont effacés et l'écran de liaison revient ; sans réponse du service, rien n'est effacé (« Réessayer »). Si la personne efface quand même
/// sur la montre, l'écran lui dit de la retirer dans Mon espace, sur le site. L'écran ne décide rien : il montre ce que `ModeleDeliaison` rend.
struct DeliaisonMontreView: View {
    @State var modele: ModeleDeliaison
    @Environment(\.dismiss) private var fermer

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                contenu
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(Textes.delierTitre)
        .interactiveDismissDisabled(modele.ecran == .enCours)
    }

    @ViewBuilder private var contenu: some View {
        switch modele.ecran {
        case .confirmation:
            texte(Textes.delierQuestion)
            Button(Textes.delierTitre, role: .destructive) { Task { await modele.confirmer() } }
            Button(Textes.annuler) { modele.annuler(); fermer() }
        case .enCours:
            ProgressView()
        case .reessayer:
            texte(Textes.delierPanne)
            suiteDUnEchec
        case .attendre(let secondes):
            texte(Textes.reessayerDans(secondes))
            suiteDUnEchec
        case .refuse:
            texte(Textes.delierRefuse)
            suiteDUnEchec
        case .erreurLocale:
            texte(Textes.delierErreurLocale)
            Button(Textes.reessayer) { Task { await modele.confirmer() } }
        case .delie:
            texte(Textes.delieOk)
            Button(Textes.terminer) { fermer() }
        case .effaceIci:
            texte(Textes.delierEffaceIci)
            Button(Textes.terminer) { fermer() }
        case .impossible:
            texte(Textes.delierImpossible)
            Button(Textes.terminer) { fermer() }
        case .annule:
            EmptyView()
        }
    }

    /// Après un échec : « Réessayer » (la route est idempotente), ou effacer quand même ici.
    @ViewBuilder private var suiteDUnEchec: some View {
        Button(Textes.reessayer) { Task { await modele.confirmer() } }.buttonStyle(.borderedProminent)
        Button(Textes.delierEffacerQuandMeme, role: .destructive) { Task { await modele.effacerQuandMeme() } }
    }

    private func texte(_ t: String) -> some View {
        Text(t).font(.footnote).multilineTextAlignment(.center)
    }
}
