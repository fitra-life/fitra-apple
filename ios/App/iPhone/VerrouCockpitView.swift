import FitraCore
import SwiftUI

/// L'écran NATIF du verrou du cockpit, dans la coquille, AVANT toute page : « Ouverture de ton IA… » pendant les étapes automatiques (vérifier, signer le
/// défi) ; le code à 6 chiffres tiré sur le Mac quand l'iPhone n'est pas associé ; sinon la phrase de l'échec et SON geste. Il ne fait que des gestes :
/// tout se décide dans FitraCore (VerrouDuCockpit, ModeleCoquille). Aucune page web ici, aucun journal.
struct VerrouCockpitView: View {
    let modele: ModeleCoquille
    let personne: ModelePersonne
    @State private var code = ""
    @State private var enCours = false

    var body: some View {
        Form {
            switch modele.verrouDuCockpit?.etat ?? .aVerifier {
            case .aVerifier, .verrouille, .deverrouille:
                Section { HStack(spacing: 12) { ProgressView(); Text(TextesVerrouDuCockpit.ouverture) } }
            case .nonAssocie:
                Section { Text(TextesVerrouDuCockpit.nonAssocie) }
                saisieDuCode
            case .echec(let erreur, let associer):
                Section {
                    Text(TextesVerrouDuCockpit.pour(erreur)).foregroundStyle(.red)
                    if !associer || erreur == .empreinteRequise {
                        Button(TextesVerrouDuCockpit.bouton(erreur, associer: associer)) { geste(erreur) }.disabled(enCours)
                    }
                }
                if associer && erreur != .empreinteRequise { saisieDuCode }
            }
        }
        .task { await modele.avancerLeVerrou() }
    }

    @ViewBuilder private var saisieDuCode: some View {
        Section(TextesVerrouDuCockpit.associerTitre) {
            Text(TextesVerrouDuCockpit.associerExplication).font(.footnote).foregroundStyle(.secondary)
            TextField(TextesVerrouDuCockpit.associerTitre, text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .autocorrectionDisabled()
            Button(TextesVerrouDuCockpit.associerBouton) {
                let tape = code; code = ""
                Task { enCours = true; await modele.associer(code: tape, nom: VerrouDuCockpit.nomDeLAppli); enCours = false }
            }
            .disabled(enCours || code.filter(\.isNumber).count != 6)
        }
    }

    /// Le geste qui suit l'échec : la preuve redemandée (Face ID, Touch ID ou le code) quand la clé l'attend, sinon « Réessayer ».
    private func geste(_ erreur: VerrouDuCockpit.Erreur) {
        Task {
            enCours = true
            if erreur == .empreinteRequise {
                if await personne.redemanderLaPreuve() { await modele.reessayer() }
            } else {
                await modele.reessayer()
            }
            enCours = false
        }
    }
}
