import Foundation

// Le client des fichiers du chemin « personne » (joindre-camera-plan.md §2, forme de la session 3, FIGÉE) :
// `POST http://127.0.0.1:<port du pont>/v1/ia/fichiers`, le corps est le fichier BRUT, en flux depuis le disque (jamais de multipart), avec son VRAI
// `Content-Type` (l'ordinateur vérifie les premiers octets) et son nom dans `Content-Disposition` (RFC 6266 et 8187) ; `X-Fitra-Pont` comme pour la
// conversation. La réponse `{id, type, taille, sha256}` doit décrire EXACTEMENT le fichier envoyé, sinon rien ne part dans la conversation.
// Un `id` ne vaut que pour CET appareil, pendant 24 h ; une coupure fait renvoyer le fichier entier (pas de reprise en morceaux en v1).

/// Ce que l'ordinateur dit avoir reçu.
public struct PieceRecue: Sendable, Equatable {
    public let id: String
    public let type: TypePiece
    public let taille: Int
    public let sha256: String
}

/// Envoie un fichier comme corps BRUT d'une requête, lu en flux depuis le disque, et rend la réponse (petite, lue en entier).
public protocol TransportEnvoiFichier: Sendable {
    func envoyer(_ requete: RequeteHttp, fichier: URL) async throws -> ReponseHttp
}

/// Le VRAI transport des fichiers : `URLSession.upload(fromFile:)` (le fichier n'entre pas en mémoire, sa longueur est annoncée), vers le port local
/// du pont SEULEMENT, sans cookie, sans cache, sans redirection suivie.
public final class TransportEnvoiURLSession: TransportEnvoiFichier, @unchecked Sendable {
    /// 60 s sans un octet, ou 30 min en tout (50 Mo sur un réseau mobile lent), et on abandonne.
    public static let silenceMax: TimeInterval = 60
    public static let dureeMax: TimeInterval = 1_800
    /// La réponse est un petit JSON : on n'en garde jamais plus.
    public static let reponseMax = 16_384

    private let base: URL
    private let session: URLSession
    let configuration: URLSessionConfiguration

    /// Le transport vers le pont : `http://127.0.0.1:<port>`, la seule adresse permise (comme `TransportFluxURLSession.boucleLocale`).
    public static func boucleLocale(port: Int, configuration: URLSessionConfiguration = .ephemeral) throws -> TransportEnvoiURLSession {
        guard (1_024...65_535).contains(port) else { throw ErreurTransport.boucleLocaleInvalide }
        var adresse = URLComponents()
        adresse.scheme = "http"; adresse.host = "127.0.0.1"; adresse.port = port
        guard let base = adresse.url else { throw ErreurTransport.boucleLocaleInvalide }
        return TransportEnvoiURLSession(valide: base, configuration: configuration)
    }

    init(valide base: URL, configuration: URLSessionConfiguration) {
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

    public func envoyer(_ requete: RequeteHttp, fichier: URL) async throws -> ReponseHttp {
        guard requete.chemin.hasPrefix("/"), !requete.chemin.hasPrefix("//"),
              let url = URL(string: base.absoluteString + requete.chemin), url.scheme == base.scheme, url.host == base.host, url.port == base.port
        else { throw ErreurTransport.cheminInvalide }
        guard fichier.isFileURL, FileManager.default.isReadableFile(atPath: fichier.path) else { throw ErreurPiece.illisible }
        var demande = URLRequest(url: url)
        demande.httpMethod = requete.methode
        demande.httpShouldHandleCookies = false
        for (nom, valeur) in requete.enTetes { demande.setValue(valeur, forHTTPHeaderField: nom) }
        let donnees: Data
        let reponse: URLResponse
        do { (donnees, reponse) = try await session.upload(for: demande, fromFile: fichier) } catch { throw TransportFluxURLSession.traduire(error) }
        guard let http = reponse as? HTTPURLResponse else { throw ErreurReseau.injoignable }
        var enTetes: [String: String] = [:]
        for (cle, valeur) in http.allHeaderFields { if let cle = cle as? String, let valeur = valeur as? String { enTetes[cle] = valeur } }
        return ReponseHttp(statut: http.statusCode, enTetes: enTetes, corps: donnees.prefix(Self.reponseMax))
    }
}

/// Le client des fichiers du chemin « personne ». Il passe par la MÊME authentification que la conversation (`AuthentificationPersonne` : le jeton du pont,
/// aucun autre en-tête `X-Fitra-*`), vers le port ACTUEL du pont.
public final class ClientFichiersPersonne: ExpediteurDePieces, @unchecked Sendable {
    public static let chemin = "/v1/ia/fichiers"

    // MARK: - le nom du fichier : UN seul endroit (l'en-tête et son encodage)

    /// L'en-tête qui porte le nom (décision de la session 3 : `X-Fitra-Nom` est abandonné, le pont retire tout `X-Fitra-*` de l'appli).
    public static let enTeteDuNom = "Content-Disposition"

    /// `attachment; filename="<repli ASCII>"; filename*=UTF-8''<nom en pourcentage>` (RFC 6266 §4.3 : `filename` d'abord, pour les anciens lecteurs).
    public static func valeurDuNom(_ nom: String) -> String {
        let propre = NomDePiece.nettoyer(nom)
        return "attachment; filename=\"\(repliASCII(propre))\"; filename*=UTF-8''\(rfc8187(propre))"
    }

    /// RFC 8187 §3.2.1 : les `attr-char` restent tels quels, tout le reste devient %XX (UTF-8, hexadécimal en majuscules).
    static func rfc8187(_ s: String) -> String {
        let permis = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!#$&+-.^_`|~".utf8)
        return s.utf8.map { permis.contains($0) ? String(UnicodeScalar($0)) : String(format: "%%%02X", $0) }.joined()
    }

    /// Le repli pour `filename="…"` : les accents retirés, puis tout ce qui n'est pas de l'ASCII imprimable sûr (guillemet, barre oblique inverse, %)
    /// devient « _ », sans deux « _ » de suite.
    static func repliASCII(_ s: String) -> String {
        let sansAccents = s.applyingTransform(.stripDiacritics, reverse: false) ?? s
        var sortie = ""
        for u in sansAccents.unicodeScalars {
            let sur = u.isASCII && u.value >= 0x20 && u.value < 0x7F && u != "\"" && u != "\\" && u != "%"
            let c: Character = sur ? Character(u) : "_"
            if c == "_" && sortie.last == "_" { continue }
            sortie.append(c)
        }
        return sortie.isEmpty ? NomDePiece.parDefaut : sortie
    }

    // MARK: -

    private let pont: any PontReseau
    private let authentification: AuthentificationPersonne
    private let fabrique: @Sendable (Int) throws -> any TransportEnvoiFichier
    private let verrou = NSLock()
    private var courant: (port: Int, transport: any TransportEnvoiFichier)?

    public init(pont: any PontReseau,
                fabrique: @escaping @Sendable (Int) throws -> any TransportEnvoiFichier = { try TransportEnvoiURLSession.boucleLocale(port: $0) }) {
        self.pont = pont; self.authentification = AuthentificationPersonne(pont: pont); self.fabrique = fabrique
    }

    public func expedier(_ piece: PieceJointe) async throws -> PieceDeMessage { .reference(try await envoyer(piece).id) }

    /// Envoie le fichier ENTIER et vérifie ce que l'ordinateur dit avoir reçu. Lève `ErreurConversation`.
    public func envoyer(_ piece: PieceJointe) async throws -> PieceRecue {
        let plafond = piece.type.estUneVideo ? CapacitesPieces.personne.octetsMaxVideo : CapacitesPieces.personne.octetsMaxPhoto
        guard piece.taille <= plafond else { throw ErreurConversation.piece(.tropGrande) }
        let modele = RequeteHttp(methode: "POST", chemin: Self.chemin,
                                 enTetes: ["Content-Type": piece.type.rawValue, "Accept": "application/json", Self.enTeteDuNom: Self.valeurDuNom(piece.nom)])
        let prete = try await authentification.authentifier(modele)
        guard let port = pont.port else { throw ErreurConversation.reseau(.injoignable) }
        let reponse: ReponseHttp
        do { reponse = try await transport(pour: port).envoyer(prete, fichier: piece.fichier) }
        catch let e as ErreurReseau { throw ErreurConversation.reseau(e) }
        catch let e as ErreurPiece { throw ErreurConversation.piece(e) }
        catch is CancellationError { throw CancellationError() }
        catch { throw ErreurConversation.reseau(.injoignable) }
        guard reponse.statut == 200 || reponse.statut == 201 else { throw Self.erreur(reponse) }
        guard let recue = Self.lire(reponse.corps) else { throw ErreurConversation.reponseInattendue(statut: reponse.statut) }
        // l'ordinateur doit avoir reçu CE fichier, octet pour octet
        guard recue.sha256 == piece.sha256, recue.taille == piece.taille, recue.type == piece.type else { throw ErreurConversation.piece(.alteree) }
        return recue
    }

    private func transport(pour port: Int) throws -> any TransportEnvoiFichier {
        try verrou.withLock {
            if let c = courant, c.port == port { return c.transport }
            guard let t = try? fabrique(port) else { throw ErreurConversation.reseau(.injoignable) }
            courant = (port, t)
            return t
        }
    }

    /// `{id, type, taille, sha256}` ; l'identifiant a la forme de `DemandeConversation.identifiantDePieceValide`, l'empreinte 64 hexadécimaux.
    static func lire(_ corps: Data) -> PieceRecue? {
        guard let o = (try? JSONSerialization.jsonObject(with: corps)) as? [String: Any],
              let id = o["id"] as? String, DemandeConversation.identifiantDePieceValide(id),
              let type = (o["type"] as? String).flatMap({ TypePiece(rawValue: $0.lowercased()) }),
              let taille = o["taille"] as? Int, taille >= 0,
              let sha = (o["sha256"] as? String)?.lowercased(), sha.utf8.count == 64, sha.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) })
        else { return nil }
        return PieceRecue(id: id, type: type, taille: taille, sha256: sha)
    }

    /// Les refus de la route des fichiers ; ceux du pont et de l'ordinateur ont la même lecture que pour la conversation.
    static func erreur(_ r: ReponseHttp) -> ErreurConversation {
        let code = ((try? JSONSerialization.jsonObject(with: r.corps)) as? [String: Any])?["code"] as? String
        let attente = r.enTetes.first { $0.key.lowercased() == "retry-after" }.flatMap { Int($0.value.trimmingCharacters(in: .whitespaces)) }.flatMap { $0 >= 0 ? $0 : nil }
        switch r.statut {
        case 400: return .piece(.refusee(code: code))
        case 401: return code == "jeton_pont" ? .refuse(code: code) : .nonAutorise
        case 403:
            switch code {
            case "appareil_revoque": return .appareilRevoque
            default: return .refuse(code: code)
            }
        case 404: return .piece(.routeAbsente)
        case 413: return .piece(.tropGrande)
        case 415: return .piece(.typeRefuse)
        // 100 fichiers ou 1 Go par jour et par appareil (session 3) : une phrase, sans réessai
        case 429: return .piece(.limiteDuJour)
        case 502: return code == "pair_injoignable" ? .indisponible(attendreSecondes: nil) : .refuse(code: code)
        case 503: return .indisponible(attendreSecondes: attente)
        default: return .reponseInattendue(statut: r.statut)
        }
    }
}
