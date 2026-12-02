import Foundation

/// La réponse d'un serveur dont le corps arrive PAR MORCEAUX (un flux SSE) : le statut et les en-têtes d'abord, puis les octets.
public struct ReponseEnFlux: Sendable {
    public var statut: Int
    public var enTetes: [String: String]
    /// Le corps, tel qu'il arrive. Il se termine à la fermeture normale ; si le réseau tombe en route, il LÈVE une `ErreurReseau`. Cesser de le lire
    /// (annuler la tâche qui le lit) abandonne la connexion.
    public var corps: AsyncThrowingStream<Data, any Error>

    public init(statut: Int, enTetes: [String: String], corps: AsyncThrowingStream<Data, any Error>) {
        self.statut = statut; self.enTetes = enTetes; self.corps = corps
    }

    /// Un en-tête, sans tenir compte de la casse.
    public func enTete(_ nom: String) -> String? { enTetes.first { $0.key.lowercased() == nom.lowercased() }?.value }
}

public protocol TransportFlux: Sendable {
    /// Envoie la requête et rend la réponse dès que son statut est connu. Ne réessaie rien.
    func ouvrir(_ requete: RequeteHttp) async throws -> ReponseEnFlux
}

/// Le VRAI transport en flux : `URLSession`, HTTPS seulement, sans cookie, sans cache, sans redirection suivie (comme `TransportURLSession`).
/// Les octets sont rendus au fil de l'eau ; une panne en route devient `ErreurReseau`, abandonner la lecture annule la connexion.
public final class TransportFluxURLSession: TransportFlux, @unchecked Sendable {
    /// Le serveur envoie un ping toutes les 15 s et coupe un flux à 60 s : au bout de 45 s sans un octet, ou de 90 s en tout, on abandonne.
    public static let silenceMax: TimeInterval = 45
    public static let dureeMax: TimeInterval = 90

    private let base: URL
    private let session: URLSession
    let configuration: URLSessionConfiguration

    public convenience init(base: URL, configuration: URLSessionConfiguration = .ephemeral) throws {
        guard base.scheme == "https", base.host != nil else { throw ErreurTransport.baseNonHttps }
        self.init(valide: base, configuration: configuration)
    }

    /// Le transport du chemin « personne » : `http://127.0.0.1:<port>`, le port que le pont a rendu. C'est la SEULE adresse non HTTPS permise (le système
    /// l'autorise par `NSAllowsLocalNetworking`, rien de plus large) : le trafic ne quitte pas le téléphone en clair, le pont le chiffre jusqu'à l'ordinateur.
    public static func boucleLocale(port: Int, configuration: URLSessionConfiguration = .ephemeral) throws -> TransportFluxURLSession {
        guard (1_024...65_535).contains(port) else { throw ErreurTransport.boucleLocaleInvalide }
        var adresse = URLComponents()
        adresse.scheme = "http"; adresse.host = "127.0.0.1"; adresse.port = port
        guard let base = adresse.url else { throw ErreurTransport.boucleLocaleInvalide }
        return TransportFluxURLSession(valide: base, configuration: configuration)
    }

    /// L'adresse de ce transport (pour les essais).
    var baseDuTransport: URL { base }

    private init(valide base: URL, configuration: URLSessionConfiguration) {
        self.base = base
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = Self.silenceMax
        configuration.timeoutIntervalForResource = Self.dureeMax
        configuration.waitsForConnectivity = false
        self.configuration = configuration
        session = URLSession(configuration: configuration, delegate: SansRedirection(), delegateQueue: nil)
    }

    public func ouvrir(_ requete: RequeteHttp) async throws -> ReponseEnFlux {
        guard requete.chemin.hasPrefix("/"), !requete.chemin.hasPrefix("//"),
              let url = URL(string: base.absoluteString + requete.chemin), url.scheme == base.scheme, url.host == base.host, url.port == base.port
        else { throw ErreurTransport.cheminInvalide }
        var demande = URLRequest(url: url)
        demande.httpMethod = requete.methode
        demande.httpShouldHandleCookies = false
        for (nom, valeur) in requete.enTetes { demande.setValue(valeur, forHTTPHeaderField: nom) }
        if !requete.corps.isEmpty { demande.httpBody = requete.corps }
        let octets: URLSession.AsyncBytes
        let reponse: URLResponse
        do { (octets, reponse) = try await session.bytes(for: demande) } catch { throw Self.traduire(error) }
        guard let http = reponse as? HTTPURLResponse else { throw ErreurReseau.injoignable }
        var enTetes: [String: String] = [:]
        for (cle, valeur) in http.allHeaderFields { if let cle = cle as? String, let valeur = valeur as? String { enTetes[cle] = valeur } }
        let corps = AsyncThrowingStream<Data, any Error> { c in
            let lecture = Task {
                var tampon = Data()
                do {
                    for try await o in octets {
                        tampon.append(o)
                        // on rend à chaque fin de ligne (un événement SSE se termine par une ligne vide), ou par paquets bornés
                        if o == 0x0A || tampon.count >= 4_096 { c.yield(tampon); tampon = Data() }
                    }
                    if !tampon.isEmpty { c.yield(tampon) }
                    c.finish()
                } catch {
                    if !tampon.isEmpty { c.yield(tampon) }
                    c.finish(throwing: Self.traduire(error))
                }
            }
            c.onTermination = { _ in lecture.cancel() }
        }
        return ReponseEnFlux(statut: http.statusCode, enTetes: enTetes, corps: corps)
    }

    static func traduire(_ e: any Error) -> any Error {
        if e is CancellationError { return e }
        guard let u = e as? URLError else { return ErreurReseau.injoignable }
        switch u.code {
        case .timedOut: return ErreurReseau.delaiDepasse
        case .cancelled: return CancellationError()
        default: return ErreurReseau.injoignable
        }
    }
}
