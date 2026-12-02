import FitraCore
import SwiftUI

/// L'écran Capteurs, construit par FitraCore : le lecteur du système, puis `Evaluateur`. Rien n'est demandé ici.
struct CapteursView: View {
    @State private var modele = ModeleCapteurs(lecteur: Lecteurs.choisi())

    var body: some View {
        NavigationStack {
            List {
                if let rapport = modele.rapport {
                    Section {
                        ListeCapteursView(rapport: rapport)
                    } footer: {
                        Text("Rien n'est allumé tant que tu ne le décides pas. Rien n'est envoyé dans cette version.")
                    }
                    if !rapport.avertissements.isEmpty {
                        Section("À savoir") {
                            ForEach(rapport.avertissements, id: \.self) { Text($0).font(.footnote) }
                        }
                    }
                    Section {
                        Link(Textes.confidentialite, destination: LiensFitra.confidentialite(preferees: Locale.preferredLanguages))
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Capteurs")
        }
        .task { await modele.charger() }
    }
}
