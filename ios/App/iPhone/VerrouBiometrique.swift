import FitraCore
import Foundation
import LocalAuthentication

/// Le verrou de l'appareil (visage, empreinte, sinon code) : à l'ouverture du chemin « personne », et avant la suppression du compte. Sans aucun verrou sur
/// l'appareil, le nom de l'IA à taper reste le seul garde-fou de la suppression : on ne bloque pas la personne.
/// La PREUVE de l'ouverture (le `LAContext` évalué) est GARDÉE pour la clé du verrou du cockpit (CleDuVerrouSecureEnclave) : le Secure Enclave signe avec
/// elle, sans deuxième fenêtre (« une empreinte à l'ouverture », règle du propriétaire). Elle est invalidée après plus de 5 minutes d'absence, ou quand un geste la
/// redemande (ModelePersonne, `oublierLaPreuve`).
final class VerrouBiometrique: VerrouLocal, @unchecked Sendable {
    private let verrou = NSLock()
    private var contexte: LAContext?

    /// Visage ou empreinte, et le code de l'appareil en repli (`deviceOwnerAuthentication`). Faux seulement si l'appareil n'a AUCUN code.
    func possedeUnVerrou() -> Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    func verifier(raison: String) async -> Bool {
        let nouveau = LAContext()
        var erreur: NSError?
        guard nouveau.canEvaluatePolicy(.deviceOwnerAuthentication, error: &erreur) else { return true }
        do {
            let ok = try await nouveau.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: raison)
            if ok { garder(nouveau) }
            return ok
        } catch {
            return false
        }
    }

    /// La preuve de l'ouverture, tant qu'elle vaut (sinon `nil` : la clé dira « preuve requise », et l'écran proposera le geste).
    func contexteOuvert() -> LAContext? { verrou.withLock { contexte } }

    func oublierLaPreuve() {
        let ancien = verrou.withLock { () -> LAContext? in let c = contexte; contexte = nil; return c }
        ancien?.invalidate()
    }

    private func garder(_ c: LAContext) {
        let ancien = verrou.withLock { () -> LAContext? in let a = contexte; contexte = c; return a }
        if ancien !== c { ancien?.invalidate() }
    }
}
