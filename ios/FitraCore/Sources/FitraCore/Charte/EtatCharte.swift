import Foundation

/// La réponse de `GET /v1/charte` : la version courante, ce que la personne a accepté, et s'il reste à accepter.
public struct EtatCharte: Equatable, Sendable {
    public struct Courante: Equatable, Sendable {
        public var version: String
        public var langues: [String]
        /// SHA-256 hexadécimal du fichier source, par langue.
        public var empreintes: [String: String]
        /// La page humaine du site, par langue (le service peut donner une seule adresse : elle sert alors à toutes les langues).
        public var texteUrl: [String: String]
        public var enVigueurLe: String?
    }

    public struct Acceptee: Equatable, Sendable {
        public var version: String
        public var langue: String
        public var accepteeLe: String
    }

    public var courante: Courante
    public var acceptee: Acceptee?
    public var aAccepter: Bool
    /// L'heure (secondes Unix) avant laquelle une NOUVELLE version, déjà annoncée, ne bloque pas encore.
    public var aAccepterAvant: Int64?

    /// Lit la réponse du service ; nil si elle n'a pas la forme attendue.
    public static func lire(_ donnees: Data) -> EtatCharte? {
        guard let o = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any],
              let c = o["courante"] as? [String: Any], let version = c["version"] as? String,
              let empreintes = c["empreintes"] as? [String: String], let aAccepter = o["a_accepter"] as? Bool
        else { return nil }
        var urls: [String: String] = [:]
        if let parLangue = c["texte_url"] as? [String: String] { urls = parLangue }
        else if let une = c["texte_url"] as? String { for l in (c["langues"] as? [String]) ?? Array(empreintes.keys) { urls[l] = une } }
        let courante = Courante(version: version, langues: (c["langues"] as? [String]) ?? Array(empreintes.keys).sorted(), empreintes: empreintes,
                                texteUrl: urls, enVigueurLe: c["en_vigueur_le"] as? String)
        var acceptee: Acceptee?
        if let a = o["acceptee"] as? [String: Any], let v = a["version"] as? String, let l = a["langue"] as? String, let le = a["acceptee_le"] as? String {
            acceptee = Acceptee(version: v, langue: l, accepteeLe: le)
        }
        var avant: Int64?
        if let texte = o["a_accepter_avant"] as? String, let date = Self.date(texte) { avant = Int64(date.timeIntervalSince1970) }
        return EtatCharte(courante: courante, acceptee: acceptee, aAccepter: aAccepter, aAccepterAvant: avant)
    }

    private static func date(_ texte: String) -> Date? {
        let avecFraction = ISO8601DateFormatter(); avecFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let sansFraction = ISO8601DateFormatter(); sansFraction.formatOptions = [.withInternetDateTime]
        return avecFraction.date(from: texte) ?? sansFraction.date(from: texte)
    }
}

/// Ce que l'appli fait de l'état de la charte (c'est l'APPLI qui décide : le serveur ne bloque rien lui-même).
public enum DecisionCharte: Equatable, Sendable {
    /// Rien à accepter.
    case rien
    /// Une nouvelle version est annoncée : un bandeau, sans blocage jusqu'à cette heure.
    case bandeau(avant: Int64)
    /// Il faut accepter : tout est bloqué sauf lire l'état, se délier et supprimer le compte.
    case bloquer
}

public enum PolitiqueCharte {
    public static func decision(_ etat: EtatCharte, maintenant: Int64) -> DecisionCharte {
        guard etat.aAccepter else { return .rien }
        if etat.acceptee == nil { return .bloquer }
        if let avant = etat.aAccepterAvant, maintenant < avant { return .bandeau(avant: avant) }
        return .bloquer
    }

    public enum Action: Equatable, Sendable { case lireEtat, delier, supprimer, utiliser }

    /// Bloquée, la charte laisse passer l'état, le déliement et la suppression, et RIEN d'autre.
    public static func permet(_ action: Action, _ decision: DecisionCharte) -> Bool {
        decision != .bloquer || action != .utiliser
    }
}
