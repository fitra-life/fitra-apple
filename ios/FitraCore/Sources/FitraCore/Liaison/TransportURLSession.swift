import Foundation

/// Ce qui empêche d'envoyer une requête : un défaut de l'appli (jamais une panne du réseau).
public enum ErreurTransport: Error, Equatable {
    /// L'adresse du service n'est pas en HTTPS : on refuse de la prendre.
    case baseNonHttps
    /// Le port du pont n'est pas un port utilisateur (1024 à 65535) : on ne bâtit pas d'adresse locale avec.
    case boucleLocaleInvalide
    /// Le chemin demandé n'est pas un chemin du service (il doit commencer par « / », une seule fois, et rester sur l'hôte).
    case cheminInvalide
}

/// Le VRAI transport : `URLSession`, HTTPS seulement, sans cookie, sans cache, sans redirection suivie. Il envoie ce qu'on lui donne
/// (méthode, chemin, en-têtes, corps) ; les nonces, l'horodatage et la signature viennent de la machine et du pilote, jamais d'ici.
/// Il ne réessaie rien : une panne devient `ErreurReseau`, une annulation devient `CancellationError`.
public final class TransportURLSession: Transport, @unchecked Sendable {
    private let base: URL
    private let session: URLSession
    /// La configuration réellement utilisée (lue par les tests).
    let configuration: URLSessionConfiguration

    /// `configuration` : remplaçable par les tests (un faux serveur y met son `protocolClasses`) ; les réglages de sûreté sont posés ICI,
    /// quoi qu'on passe.
    public init(base: URL, configuration: URLSessionConfiguration = .ephemeral) throws {
        guard base.scheme == "https", base.host != nil else { throw ErreurTransport.baseNonHttps }
        self.base = base
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        configuration.waitsForConnectivity = false
        self.configuration = configuration
        session = URLSession(configuration: configuration, delegate: SansRedirection(), delegateQueue: nil)
    }

    public func envoyer(_ requete: RequeteHttp) async throws -> ReponseHttp {
        guard requete.chemin.hasPrefix("/"), !requete.chemin.hasPrefix("//"),
              let url = URL(string: base.absoluteString + requete.chemin), url.scheme == "https", url.host == base.host
        else { throw ErreurTransport.cheminInvalide }
        var demande = URLRequest(url: url)
        demande.httpMethod = requete.methode
        demande.httpShouldHandleCookies = false
        for (nom, valeur) in requete.enTetes { demande.setValue(valeur, forHTTPHeaderField: nom) }
        if !requete.corps.isEmpty { demande.httpBody = requete.corps }
        do {
            let (donnees, reponse) = try await session.data(for: demande)
            guard let http = reponse as? HTTPURLResponse else { throw ErreurReseau.injoignable }
            var enTetes: [String: String] = [:]
            for (cle, valeur) in http.allHeaderFields {
                if let cle = cle as? String, let valeur = valeur as? String { enTetes[cle] = valeur }
            }
            return ReponseHttp(statut: http.statusCode, enTetes: enTetes, corps: donnees)
        } catch let e as URLError {
            switch e.code {
            case .timedOut: throw ErreurReseau.delaiDepasse
            case .cancelled: throw CancellationError()
            default: throw ErreurReseau.injoignable
            }
        }
    }
}

/// Une redirection n'est JAMAIS suivie : une requête signée ne doit aller qu'où elle a été signée. La réponse 3xx remonte telle quelle
/// (la machine la prend pour une réponse inattendue).
final class SansRedirection: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
