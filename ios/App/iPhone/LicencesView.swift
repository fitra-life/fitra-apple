import FitraCore
import SwiftUI

/// L'écran « Licences » : la Licence Fitra (1.3), puis les licences tierces du pont, en TEXTE BRUT. Rien ne s'ouvre en touchant le texte (aucune adresse
/// n'est cliquable, rien n'est interprété) : c'est la règle de l'écran, gardée par LicencesEmbarqueesTests. Le texte est lu hors de l'écran, puis montré par
/// morceaux dans une liste paresseuse (près de 2 200 lignes).
struct LicencesView: View {
    @State private var morceaux: [String]?
    @State private var illisibles = false

    var body: some View {
        VStack(spacing: 12) {
            Text(Textes.licences).font(.title3.bold())
            if let morceaux {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(morceaux.enumerated()), id: \.offset) { _, m in
                            Text(verbatim: m).font(.footnote.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else if illisibles {
                Text(Textes.licencesIllisibles).font(.footnote)
            } else {
                ProgressView()
            }
        }
        .padding(24)
        .task {
            let t = await Task.detached { SourcesLicencesBundle.texte() }.value
            if let t { morceaux = LicencesDeLAppli.morceaux(t) } else { illisibles = true }
        }
    }
}

/// Le bouton qui ouvre l'écran des licences, partout au même endroit : près de la politique de confidentialité et de la charte.
struct LicencesBouton: View {
    @State private var ouvert = false
    var body: some View {
        Button(Textes.licences) { ouvert = true }
            .font(.footnote)
            .sheet(isPresented: $ouvert) { LicencesView() }
    }
}
