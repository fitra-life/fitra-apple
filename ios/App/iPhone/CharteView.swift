import FitraCore
import SwiftUI

/// La charte : le fichier embarqué (rendu, les titres en gras sans leurs dièses), le lien vers le texte entier, une case JAMAIS précochée, puis « Accepter ». Bloquante, elle prend
/// tout l'écran : seule la suppression du compte reste possible (elle est offerte à côté, par l'écran qui l'affiche).
struct CharteView: View {
    let presentation: ModeleCharte.Presentation
    @State var modele: ModeleCharte

    var body: some View {
        VStack(spacing: 12) {
            Text(Textes.charteTitre).font(.title3.bold())
            ScrollView {
                Text(rendu(TexteDeLaCharte.pourLEcran(presentation.texte))).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let url = presentation.texteUrl { Link(Textes.charteTexteEntier, destination: url) }
            Toggle(Textes.charteJAccepte, isOn: Bindable(modele).caseCochee)
            Button(Textes.charteAccepter) { Task { await modele.accepter() } }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!modele.caseCochee)
            switch modele.ecran {
            case .horsLigne: Text(Textes.pasDeReseau).foregroundStyle(.red)
            case .erreur: Text(Textes.charteErreur).foregroundStyle(.red)
            case .miseAJourNecessaire: Text(Textes.charteMiseAJour).foregroundStyle(.red)
            default: EmptyView()
            }
        }
    }

    private func rendu(_ texte: String) -> AttributedString {
        (try? AttributedString(markdown: texte, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(texte)
    }
}
