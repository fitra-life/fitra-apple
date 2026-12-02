import Foundation

// Le client du chemin « personne » : le MÊME client SSE que la démo (même route, même corps, même flux), avec une autre stratégie de transport.
// `POST http://127.0.0.1:<port du pont>/v1/ia/conversation` ; le réseau authentifie, donc ni signature FITRA-SIG ni aucun en-tête `X-Fitra-*`
// (le pont les retirerait de toute façon).

/// L'authentification de la stratégie « personne » : le réseau authentifie, donc ni signature FITRA-SIG ni aucun en-tête `X-Fitra-*` de l'appli. UNE seule
/// exception : `X-Fitra-Pont`, le jeton du pont (127.0.0.1 est partagé par toutes les applis du téléphone) ; le pont le vérifie puis le retire. Elle n'existe
/// QU'AVEC un pont ouvert : sans lui (ou sans son jeton), rien ne part. C'est la seule porte vers `StrategieDeTransport.personne` : le filtre n'est coupé
/// que pour ce qui passe par ici.
public final class AuthentificationPersonne: AuthentificationDeRequete {
    public static let enTeteDuPont = "X-Fitra-Pont"

    public let strategie = StrategieDeTransport.personne
    private let pont: any PontReseau

    public init(pont: any PontReseau) { self.pont = pont }

    public func authentifier(_ requete: RequeteHttp) async throws -> RequeteHttp {
        guard pont.port != nil, let jeton = pont.jeton(), !jeton.isEmpty else { throw ErreurConversation.reseau(.injoignable) }
        var sortie = requete
        sortie.enTetes = requete.enTetes.filter { cle, _ in
            let bas = cle.lowercased()
            return !bas.hasPrefix("x-fitra-") && bas != "authorization"
        }
        sortie.enTetes[Self.enTeteDuPont] = jeton        // lu à la demande, ajouté à CETTE requête seulement : jamais gardé
        return sortie
    }
}

/// Le transport du chemin « personne » : chaque requête part vers le port ACTUEL du pont (il change à chaque redémarrage). Sans pont ouvert : une coupure,
/// jamais une autre adresse.
public final class TransportFluxPersonne: TransportFlux, @unchecked Sendable {
    private let pont: any PontReseau
    private let fabrique: @Sendable (Int) throws -> any TransportFlux
    private let verrou = NSLock()
    private var courant: (port: Int, transport: any TransportFlux)?

    public init(pont: any PontReseau, fabrique: @escaping @Sendable (Int) throws -> any TransportFlux = { try TransportFluxURLSession.boucleLocale(port: $0) }) {
        self.pont = pont; self.fabrique = fabrique
    }

    public func ouvrir(_ requete: RequeteHttp) async throws -> ReponseEnFlux {
        guard let port = pont.port else { throw ErreurReseau.injoignable }
        return try await transport(pour: port).ouvrir(requete)
    }

    private func transport(pour port: Int) throws -> any TransportFlux {
        try verrou.withLock {
            if let c = courant, c.port == port { return c.transport }
            guard let t = try? fabrique(port) else { throw ErreurReseau.injoignable }
            courant = (port, t)
            return t
        }
    }
}

public enum ClientIAPersonne {
    public static let chemin = "/v1/ia/conversation"

    /// Le client du chemin « personne », PRÉCÉDÉ du filtre de sa stratégie (coupé : le cockpit filtre). Pas de signalement : c'est SON ordinateur, pas un
    /// service de Fitra.
    /// Les pièces jointes partent par la route des fichiers du même pont (`ClientFichiersPersonne`).
    public static func creer(pont: any PontReseau,
                             fabrique: @escaping @Sendable (Int) throws -> any TransportFlux = { try TransportFluxURLSession.boucleLocale(port: $0) },
                             fabriqueEnvoi: @escaping @Sendable (Int) throws -> any TransportEnvoiFichier = { try TransportEnvoiURLSession.boucleLocale(port: $0) })
        -> ClientConversationFiltre {
        ClientConversationSSE(transport: TransportFluxPersonne(pont: pont, fabrique: fabrique), chemin: chemin,
                              authentification: AuthentificationPersonne(pont: pont)).filtre()
            .avecFichiers(ClientFichiersPersonne(pont: pont, fabrique: fabriqueEnvoi))
    }
}
