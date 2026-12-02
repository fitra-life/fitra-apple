import FitraCore
import SwiftUI

/// Les lignes du rapport, partagées par l'iPhone et la montre. Un capteur caché n'apparaît pas ; un capteur indisponible
/// est montré, grisé, avec sa raison : annoncé, jamais faussé. Rien n'est allumé par défaut.
struct ListeCapteursView: View {
    let rapport: Rapport

    var body: some View {
        ForEach(rapport.lignes.filter { $0.action != .cacher }, id: \.capteur) { ligne in
            LigneCapteurView(ligne: ligne)
        }
    }
}

struct LigneCapteurView: View {
    let ligne: Ligne

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(Textes.nom(ligne.capteur)).font(.headline)
                Spacer()
                Text(etat).font(.caption).foregroundStyle(couleur)
            }
            Text(phrase).font(.footnote).foregroundStyle(.secondary)
            if ligne.action == .proposer, let incertitude = ligne.raison {
                Text(incertitude).font(.caption2).foregroundStyle(.orange)
            }
        }
        .opacity(ligne.action == .griser ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }

    private var etat: String {
        switch ligne.action {
        case .proposer: "Disponible, éteint"
        case .demander: "À autoriser"
        case .griser: "Indisponible"
        case .cacher: ""
        }
    }

    private var couleur: Color { ligne.action == .griser ? .secondary : .accentColor }

    /// Grisé : la raison dite par FitraCore. Sinon : ce que l'IA en fait.
    private var phrase: String {
        ligne.action == .griser ? (ligne.raison ?? "") : Textes.usage(ligne.capteur)
    }
}
