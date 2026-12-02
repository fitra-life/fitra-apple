import FitraCore
import SwiftUI

/// « Supprimer mon compte » : deux gestes (le verrou de l'appareil, puis le nom de l'IA tapé), puis la demande ; le service envoie un lien de
/// confirmation par e-mail (rien n'est encore supprimé), et l'écran offre AUSSI le lien direct vers la page du site où la suppression se termine.
struct SuppressionView: View {
    @State var modele: ModeleSuppression
    @Environment(\.dismiss) private var fermer

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(Textes.suppressionExplication)
                }
                switch modele.ecran {
                case .saisie, .verrouRefuse, .enCours:
                    Section(Textes.suppressionTape(modele.nomAttendu)) {
                        TextField(modele.nomAttendu, text: Bindable(modele).nomSaisi)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                        Button(Textes.supprimerMonCompte, role: .destructive) { Task { await modele.demander() } }
                            .disabled(!modele.peutDemander || modele.ecran == .enCours)
                    }
                    if modele.ecran == .verrouRefuse { Section { Text(Textes.verrouRefuse).foregroundStyle(.red) } }
                    if modele.ecran == .enCours { ProgressView() }
                case .confirmationEnvoyee:
                    Section { Text(Textes.suppressionEmailEnvoye) }
                    sectionSite
                case .attendre(let secondes):
                    Section { Text(Textes.reessayerDans(secondes)) }
                case .horsLigne:
                    Section { Text(Textes.pasDeReseau) }
                    sectionSite
                case .refusee, .echec:
                    Section { Text(Textes.suppressionRefusee) }
                    sectionSite
                case .nonRelie:
                    Section { Text(Textes.suppressionNonRelie) }
                    sectionSite
                }
            }
            .navigationTitle(Textes.supprimerMonCompte)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Textes.fermer) { fermer() } } }
        }
        // la suppression est demandée : la WebView du cockpit est effacée (cookies, cache, stockage), comme au déliement
        .onChange(of: modele.ecran) { _, nouvel in if nouvel == .confirmationEnvoyee { NettoyeurWebKit.effacerEnFond(); OubliDesVoix.toutOublier() } }
    }

    /// Le lien direct vers la page où la suppression se termine (règle 5.1.1(v) : « a link directly to the page on your website »).
    private var sectionSite: some View {
        Section {
            Link(Textes.terminerSurLeSite, destination: LiensFitra.suppressionDuCompte(preferees: Locale.preferredLanguages))
        }
    }
}
