import Foundation

// La liaison d'un appareil au compte (contrat du compte v1.3 §4 et §9) en Swift pur : AUCUN réseau ici. Le réseau est un
// `Transport` que l'appli fournira plus tard ; les tests lui substituent un serveur simulé qui vérifie les signatures.

public struct RequeteHttp: Sendable, Equatable {
    public var methode: String
    /// Le chemin avec sa requête, SANS l'hôte (c'est ce qui est signé).
    public var chemin: String
    public var enTetes: [String: String]
    public var corps: Data

    public init(methode: String, chemin: String, enTetes: [String: String] = [:], corps: Data = Data()) {
        self.methode = methode; self.chemin = chemin; self.enTetes = enTetes; self.corps = corps
    }
}

public struct ReponseHttp: Sendable, Equatable {
    public var statut: Int
    public var enTetes: [String: String]
    public var corps: Data

    public init(statut: Int, enTetes: [String: String] = [:], corps: Data = Data()) {
        self.statut = statut; self.enTetes = enTetes; self.corps = corps
    }

    /// Un en-tête, sans tenir compte de la casse.
    public func enTete(_ nom: String) -> String? {
        enTetes.first { $0.key.lowercased() == nom.lowercased() }?.value
    }
}

/// Une panne du réseau (pas de réponse du serveur) : jamais une erreur de la personne.
public enum ErreurReseau: Error, Equatable { case injoignable, delaiDepasse }

public protocol Transport: Sendable {
    func envoyer(_ requete: RequeteHttp) async throws -> ReponseHttp
}

/// L'heure et l'attente, remplaçables : les tests font passer le temps sans attendre.
public protocol Horloge: Sendable {
    /// Secondes Unix.
    func maintenant() -> Int64
    func dormir(secondes: Double) async
}

/// L'horloge de l'appli : l'heure murale lue UNE fois au démarrage, plus le temps MONOTONE écoulé depuis (il continue de compter pendant le
/// sommeil de l'appareil et ne bouge pas si la personne change l'heure du téléphone). La durée d'un lien, calculée sur les heures du serveur,
/// est ainsi comptée sur une horloge qui ne saute pas ; un 401 corrige l'écart de l'horodatage signé (la machine apprend le décalage).
public struct HorlogeSysteme: Horloge {
    private let murale0: Int64
    private let depart: ContinuousClock.Instant
    /// `murale` : la source de l'heure murale (lue une seule fois) ; remplaçable par les tests.
    public init(murale: @Sendable () -> Date = { Date() }) {
        murale0 = Int64(murale().timeIntervalSince1970)
        depart = ContinuousClock.now
    }
    public func maintenant() -> Int64 { murale0 + depart.duration(to: ContinuousClock.now).components.seconds }
    public func dormir(secondes: Double) async {
        guard secondes > 0 else { return }
        try? await Task.sleep(for: .seconds(secondes))
    }
}

/// L'en-tête `Date` d'une réponse (« jour, jj mmm aaaa hh:mm:ss GMT ») en secondes Unix. Nil si le texte n'est pas une date HTTP.
public func parserDateHttp(_ texte: String) -> Int64? {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "GMT")
    f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
    return f.date(from: texte).map { Int64($0.timeIntervalSince1970) }
}
