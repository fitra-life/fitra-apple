import FitraCore
import SwiftUI

/// « Délier cet appareil » (point 23 du contrat des applis) : une confirmation d'abord (rien ne part avant le geste), puis le service répond. Au 204, la clé, les
/// jetons et l'état local sont effacés et l'écran de liaison revient. Sans réponse du service, RIEN n'est effacé : « Réessayer ». Si la personne efface quand
/// même sur l'appareil, l'écran lui dit de le retirer dans Mon espace, sur le site. L'écran ne décide rien : il montre ce que `ModeleDeliaison` rend.
struct DeliaisonView: View {
    @State var modele: ModeleDeliaison
    @Environment(\.dismiss) private var fermer

    var body: some View {
        NavigationStack {
            Form {
                switch modele.ecran {
                case .confirmation:
                    Section { Text(Textes.delierQuestion) }
                    Section {
                        Button(Textes.delierTitre, role: .destructive) { Task { await modele.confirmer() } }
                        Button(Textes.annuler) { modele.annuler(); fermer() }
                    }
                case .enCours:
                    Section { ProgressView() }
                case .reessayer:
                    Section { Text(Textes.delierPanne) }
                    suiteDUnEchec
                case .attendre(let secondes):
                    Section { Text(Textes.reessayerDans(secondes)) }
                    suiteDUnEchec
                case .refuse:
                    Section { Text(Textes.delierRefuse) }
                    suiteDUnEchec
                case .erreurLocale:
                    Section { Text(Textes.delierErreurLocale) }
                    Section { Button(Textes.reessayer) { Task { await modele.confirmer() } } }
                case .delie:
                    Section { Text(Textes.delieOk) }
                    boutonTermine
                case .effaceIci:
                    Section { Text(Textes.delierEffaceIci) }
                    boutonTermine
                case .impossible:
                    Section { Text(Textes.delierImpossible) }
                    boutonTermine
                case .annule:
                    EmptyView()
                }
            }
            .navigationTitle(Textes.delierTitre)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Textes.fermer) { modele.annuler(); fermer() }.disabled(modele.ecran == .enCours)
                }
            }
            .interactiveDismissDisabled(modele.ecran == .enCours)
        }
    }

    /// Après un échec : « Réessayer » (la route est idempotente), ou effacer quand même ici.
    @ViewBuilder private var suiteDUnEchec: some View {
        Section { Button(Textes.reessayer) { Task { await modele.confirmer() } } }
        Section { Button(Textes.delierEffacerQuandMeme, role: .destructive) { Task { await modele.effacerQuandMeme() } } }
    }

    private var boutonTermine: some View {
        Section { Button(Textes.terminer) { fermer() } }
    }
}
