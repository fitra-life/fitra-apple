#if DEBUG
import Foundation

/// EN ESSAI SEULEMENT (Debug, absent de l'App Store : garde `PreuveCoquilleSourcesTests`) : ce que le crochet `-preuve-coquille` de l'iPhone écrit du
/// cookie du mandataire (`fitra_pont`), lu dans le magasin de la WebView. Le NOM et les RÉGLAGES (HttpOnly, SameSite, domaine, chemin, Secure, session),
/// JAMAIS la valeur : elle n'est pas lue ici.
public enum PreuveDuCookie {
    public static let marque = "FITRA_PREUVE"
    public static let fin = "FITRA_PREUVE fin"
    /// Le drapeau du crochet, et ses deux variables d'environnement (simctl les passe par `SIMCTL_CHILD_FITRA_PREUVE_QR`, `SIMCTL_CHILD_FITRA_PREUVE_CODE`).
    public static let drapeau = "-preuve-coquille"
    public static let variableQR = "FITRA_PREUVE_QR"
    public static let variableCode = "FITRA_PREUVE_CODE"

    /// Le QR d'essai : SEULEMENT par l'environnement, avec `-preuve-coquille env` dans les arguments. Le QR en argument de lancement faisait refuser le
    /// lancement par le simulateur (« No such process », rapport C §35) : il n'est JAMAIS lu dans les arguments.
    public static func qr(arguments: [String], environnement: [String: String]) -> String? {
        guard let i = arguments.firstIndex(of: drapeau), i + 1 < arguments.count, arguments[i + 1] == "env" else { return nil }
        let t = (environnement[variableQR] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// Le code à 6 chiffres tiré sur le Mac d'essai (« Associer un téléphone »), par l'environnement : pour ouvrir le verrou du cockpit au simulateur.
    public static func code(environnement: [String: String]) -> String? {
        let t = (environnement[variableCode] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count == 6 && t.allSatisfy({ ("0"..."9").contains($0) }) ? t : nil
    }

    /// Une ligne par cookie au nom voulu ; aucun : « absent », suivi des NOMS des autres cookies du magasin (s'il y en a).
    public static func lignes(_ cookies: [HTTPCookie], nom: String = ContratDuMandataire.nomDuCookie) -> [String] {
        let voulus = cookies.filter { $0.name == nom }
        let autres = cookies.filter { $0.name != nom }.map(\.name).sorted()
        guard !voulus.isEmpty else {
            return ["\(marque) cookie \(nom) absent"] + (autres.isEmpty ? [] : ["\(marque) autres_cookies \(autres.count) : \(autres.joined(separator: " "))"])
        }
        return voulus.map { c in
            let memeSite = c.sameSitePolicy.map { $0.rawValue.lowercased() } ?? "absent"
            return "\(marque) cookie \(c.name) httponly=\(c.isHTTPOnly) samesite=\(memeSite) domaine=\(c.domain) chemin=\(c.path) secure=\(c.isSecure) session=\(c.isSessionOnly)"
        }
    }
}
#endif
