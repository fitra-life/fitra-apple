import CryptoKit
import Foundation
import Observation

// LE VERROU D'EMPREINTE DU COCKPIT, ouvert en NATIF (décision du propriétaire, essai du Fold, « option A », comme l'appli Android 266196d) : un appareil qui
// passe par le pont est « distant » pour le cockpit (server.js) ; sans la session de son verrou (le cookie `verrou`), une page reçoit verrou.html (une passkey,
// que la WebView ne sait pas proposer) et le reste un 401 X-Verrou. Aucun passe-droit pour un appareil du pont : l'iPhone ouvre ce verrou comme l'appli
// d'origine (« verrou/app »), et le Mac vérifie la signature (passkey.js, associerApp, defiApp, deverrouillerApp) :
//  - UNE fois : POST /api/verrou/app/associer {code, cle, nom, empreinte}, avec le code à 6 chiffres tiré sur le Mac ; la clé est une clé EC P-256 du SECURE
//    ENCLAVE, derrière Face ID / Touch ID (ou le code de l'iPhone), sa clé publique en SubjectPublicKeyInfo DER ;
//  - à chaque session : POST /api/verrou/app/defi, la signature ECDSA (SHA-256, DER) du défi par cette clé, puis POST /api/verrou/app/deverrouiller
//    {id, defi, signature} ;
//  - la réponse pose le cookie de session du verrou (`verrou=…; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age`) : il va dans le magasin de la WebView
//    pour l'origine http://127.0.0.1:<port>, réécrit par `CookieDuVerrou.pourLaPage` (sans Secure pour la seule base du pont, HttpOnly, SameSite=Strict :
//    la WebView d'Android refuse ce Secure sur http, prouvé ; WebKit n'est pas prouvé, on fait pareil), puis l'appli RELIT ce magasin et redemande
//    l'état au Mac avant de dire « ouvert ».
// Les POST du cockpit exigent son X-Jeton (server.js, `jetonValide`) : il est lu dans la page /verrou (le <meta name="cockpit-jeton">), relu à chaque
// opération, jamais gardé ni écrit ni journalisé, et ne part que vers ces trois routes.
// Pur Swift, sans WebKit ni Secure Enclave : testé contre un faux cockpit qui vérifie la signature comme passkey.js (VerrouDuCockpitTests) ; l'appli ne fait
// que brancher la clé du Secure Enclave, le coffre et le magasin de cookies de WebKit.

/// Ce que la clé ne peut pas faire.
public enum ErreurCleDuVerrou: Error, Equatable, Sendable {
    /// La clé ne signe qu'avec la preuve d'ouverture de l'appli (Face ID, Touch ID ou le code) : il faut redemander cette preuve, par un geste.
    case empreinteRequise
    /// La clé n'est plus utilisable (le code de l'iPhone a été retiré, la clé a disparu) : il faut réassocier.
    case cleInvalidee
}

/// La clé du verrou : dans l'appli, une clé du Secure Enclave ; une clé logicielle dans les tests (et dans l'essai du simulateur, qui n'a pas de Secure
/// Enclave : en Debug seulement, voir la fin de ce fichier).
public protocol CleDuVerrou: Sendable {
    /// Crée une clé NEUVE (l'ancienne est effacée) et rend sa clé publique (SubjectPublicKeyInfo, DER).
    func creer() throws -> Data
    /// Signe (ECDSA P-256, SHA-256, DER). Lève `ErreurCleDuVerrou`.
    func signer(_ donnees: Data) throws -> Data
    func oublier()
}

/// L'id de l'association rendu par le Mac (« app-… ») : pas un secret (la clé privée reste dans le Secure Enclave).
public protocol MemoireDuVerrou: Sendable {
    func id() -> String?
    func garder(_ id: String)
    func oublier()
}

/// L'id gardé au coffre du pont (le Trousseau de l'appli) : effacé avec la liaison (`toutEffacer`, « Délier cet ordinateur »).
public struct MemoireDuVerrouDansLeCoffre: MemoireDuVerrou {
    public static let cle = "verrou-cockpit-id"
    private let coffre: any CoffreDeSecrets
    public init(coffre: any CoffreDeSecrets) { self.coffre = coffre }
    public func id() -> String? {
        guard let d = try? coffre.lire(Self.cle), let t = String(data: d, encoding: .utf8), VerrouDuCockpit.motifId(t) else { return nil }
        return t
    }
    public func garder(_ id: String) { try? coffre.ecrire(Self.cle, Data(id.utf8)) }
    public func oublier() { try? coffre.ecrire(Self.cle, nil) }
}

/// Le magasin de cookies de la WebView (le `WKHTTPCookieStore` de l'appli).
public protocol CookiesDeLaPage: Sendable {
    /// Pose ce `Set-Cookie` TEL QUEL pour `base`.
    func poser(base: String, setCookie: String) async
    /// L'en-tête `Cookie` que la page enverrait à `base`, ou `nil`.
    func lire(base: String) async -> String?
}

extension OrigineDuMandataire {
    /// `http://127.0.0.1:<port>` : la base exacte de l'origine (comparée par égalité, jamais analysée). Bâtie par URLComponents, comme `url(_:)` : aucune
    /// adresse écrite en dur dans les sources (garde LiensTests).
    public var base: String { Self.base(schema: "http", port: port) }
    /// La même base en https (le cookie y garde Secure).
    var baseChiffree: String { Self.base(schema: "https", port: port) }

    static func base(schema: String, port: Int) -> String {
        var c = URLComponents()
        c.scheme = schema; c.host = "127.0.0.1"; c.port = port
        return c.string ?? ""
    }
}

/// Le protocole du verrou de l'appli, par le pont (le seul X-Fitra-Pont d'`AuthentificationPersonne`, plus le X-Jeton de la page pour les trois POST).
/// Ne journalise RIEN.
public struct ProtocoleDuVerrou: Sendable {
    public static let pageDuVerrou = "/verrou"
    public static let etat = "/api/verrou"
    public static let associer = "/api/verrou/app/associer"
    public static let defi = "/api/verrou/app/defi"
    public static let deverrouiller = "/api/verrou/app/deverrouiller"
    public static let posts: Set<String> = [associer, defi, deverrouiller]
    public static let enTeteJeton = "X-Jeton"
    public static let nomCookie = "verrou"
    static let pageMax = 512 * 1_024
    static let jsonMax = 16 * 1_024

    /// La réponse d'un POST : ses champs de texte et de vérité seulement (le reste est ignoré), et son `Set-Cookie`.
    public enum Reponse: Sendable, Equatable {
        case ok(textes: [String: String], setCookie: String?)
        /// Un refus du cockpit : son statut et son message (`{"erreur": …}`, en français, de passkey.js).
        case refus(statut: Int, erreur: String)
        case injoignable
    }

    private let transport: any TransportFlux
    private let authentification: AuthentificationPersonne

    public init(transport: any TransportFlux, authentification: AuthentificationPersonne) {
        self.transport = transport; self.authentification = authentification
    }

    /// Le protocole par CE pont, pour chaque origine : le transport vers le port de l'origine (celui de `fabrique`), le seul X-Fitra-Pont du pont. La seule
    /// porte que l'appli emploie (elle ne construit jamais l'authentification elle-même : garde PersonneTransportTests).
    public static func parLePont(_ pont: any PontReseau,
                                 fabrique: @escaping @Sendable (Int) throws -> any TransportFlux = { try TransportFluxURLSession.boucleLocale(port: $0) })
        -> @Sendable (OrigineDuMandataire) -> ProtocoleDuVerrou {
        let authentification = AuthentificationPersonne(pont: pont)
        return { o in ProtocoleDuVerrou(transport: (try? fabrique(o.port)) ?? TransportSansPont(), authentification: authentification) }
    }

    /// Le X-Jeton de la page /verrou (servie même verrouillée), ou `nil`. Jamais gardé : relu à chaque opération.
    public func jetonDePage() async -> String? {
        guard let (statut, corps, _) = await envoyer(RequeteHttp(methode: "GET", chemin: Self.pageDuVerrou, enTetes: ["Accept": "text/html"]), max: Self.pageMax),
              statut == 200 else { return nil }
        return Self.jetonDans(page: String(decoding: corps, as: UTF8.self))
    }

    /// Le cockpit tient-il cette session pour ouverte ? `nil` : injoignable ou illisible. `valeur` : celle du cookie `verrou` (jamais un autre cookie).
    public func ouvert(valeur: String?) async -> Bool? {
        var enTetes = ["Accept": "application/json"]
        if let valeur, CookieDuVerrou.motifValeur(valeur) { enTetes["Cookie"] = "\(Self.nomCookie)=\(valeur)" }
        guard let (statut, corps, _) = await envoyer(RequeteHttp(methode: "GET", chemin: Self.etat, enTetes: enTetes), max: Self.jsonMax), statut == 200,
              let o = (try? JSONSerialization.jsonObject(with: corps)) as? [String: Any] else { return nil }
        return o["deverrouille"] as? Bool
    }

    /// Un des trois POST, avec le X-Jeton de la page. Toute autre route est une faute de programmation : rien ne part.
    public func poster(_ chemin: String, jetonDePage: String, corps: [String: ValeurJSON]) async -> Reponse {
        guard Self.posts.contains(chemin) else { return .refus(statut: 0, erreur: "route") }
        guard Self.motifJeton(jetonDePage) else { return .refus(statut: 403, erreur: "jeton") }
        let json = Self.ecrire(corps)
        let enTetes = ["Content-Type": "application/json", "Accept": "application/json", Self.enTeteJeton: jetonDePage]
        guard let (statut, octets, setCookie) = await envoyer(RequeteHttp(methode: "POST", chemin: chemin, enTetes: enTetes, corps: Data(json.utf8)), max: Self.jsonMax)
        else { return .injoignable }
        let o = (try? JSONSerialization.jsonObject(with: octets)) as? [String: Any]
        if statut == 200, let o {
            var textes: [String: String] = [:]
            for (k, v) in o { if let t = v as? String { textes[k] = t } }
            return .ok(textes: textes, setCookie: setCookie)
        }
        return .refus(statut: statut, erreur: o?["erreur"] as? String ?? "")
    }

    private func envoyer(_ requete: RequeteHttp, max: Int) async -> (Int, Data, String?)? {
        guard let prete = try? await authentification.authentifier(requete), let r = try? await transport.ouvrir(prete) else { return nil }
        var corps = Data()
        do {
            for try await morceau in r.corps {
                guard corps.count + morceau.count <= max else { return nil }
                corps.append(morceau)
            }
        } catch { return nil }
        return (r.statut, corps, r.enTete("Set-Cookie"))
    }

    // MARK: - les formes (pures)

    /// Le jeton du cockpit : `crypto.randomBytes(24).toString('hex')` aujourd'hui (48 hexadécimaux) ; on accepte 16 à 128 caractères sûrs.
    public static func motifJeton(_ t: String) -> Bool { (16...128).contains(t.count) && t.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") } }

    /// Le `<meta name="cockpit-jeton" content="…">` de la page, au caractère près.
    public static func jetonDans(page: String) -> String? {
        let debut = "<meta name=\"cockpit-jeton\" content=\""
        guard let r = page.range(of: debut), let fin = page[r.upperBound...].range(of: "\">") else { return nil }
        let t = String(page[r.upperBound..<fin.lowerBound])
        return motifJeton(t) ? t : nil
    }

    /// Un petit JSON : des chaînes et des booléens seulement (le code, la clé, le nom, le défi, la signature, `empreinte`), clés triées.
    public static func ecrire(_ m: [String: ValeurJSON]) -> String {
        "{" + m.keys.sorted().map { k in
            let v: String
            switch m[k]! {
            case .texte(let t): v = chaine(t)
            case .vrai(let b): v = b ? "true" : "false"
            }
            return chaine(k) + ":" + v
        }.joined(separator: ",") + "}"
    }

    private static func chaine(_ s: String) -> String {
        var b = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": b += "\\\""
            case "\\": b += "\\\\"
            default: b += u.value < 0x20 ? String(format: "\\u%04x", u.value) : String(u)
            }
        }
        return b + "\""
    }
}

/// Une valeur du petit JSON du verrou.
public enum ValeurJSON: Sendable, Equatable {
    case texte(String)
    case vrai(Bool)
}

/// Le `Set-Cookie` du verrou, vérifié avant d'aller dans la WebView : `verrou=<session>`, HttpOnly, sans `Domain` ; tout autre cookie est refusé.
public enum CookieDuVerrou {
    /// La valeur d'une session (`b64u(randomBytes(32))`, passkey.js).
    public static func motifValeur(_ v: String) -> Bool { (16...256).contains(v.count) && v.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") } }

    /// La valeur de la session si ce `Set-Cookie` est bien celui du verrou ; sinon `nil`.
    public static func valeur(_ setCookie: String?) -> String? {
        guard let setCookie, setCookie.count <= 1_024, !setCookie.unicodeScalars.contains(where: { $0.value < 0x20 && $0 != "\t" }) else { return nil }
        let parties = setCookie.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let premier = parties.first, premier.hasPrefix(ProtocoleDuVerrou.nomCookie + "=") else { return nil }
        let v = String(premier.dropFirst(ProtocoleDuVerrou.nomCookie.count + 1))
        guard motifValeur(v) else { return nil }
        let attributs = parties.dropFirst().map { $0.split(separator: "=", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? "" }
        guard attributs.contains("httponly"), !attributs.contains("domain") else { return nil }
        return v
    }

    /// Le cookie tel qu'il entre dans la WebView, pour `base`, ou `nil` (refusé). Comme Android (44c2dea, relu) :
    /// - la SEULE base `http://127.0.0.1:<port du pont>` (égalité EXACTE avec `origine.base`, aucune analyse d'adresse) le reçoit SANS Secure : le trafic de
    ///   la page ne sort pas du téléphone en clair (le mandataire local du pont chiffre jusqu'au Mac) ;
    /// - `https://127.0.0.1:<port du pont>` le reçoit AVEC Secure ; toute autre base : `nil`.
    /// Gardés : le nom et la valeur, le Path du cockpit tel quel (jamais ajouté ; le premier s'il y en a deux), Max-Age et Expires ; toujours HttpOnly et
    /// SameSite=Strict (même si le cockpit dit Lax). Tout autre attribut est retiré ; Domain et l'absence de HttpOnly sont refusés par `valeur`.
    public static func pourLaPage(origine: OrigineDuMandataire, base: String, setCookie: String?) -> String? {
        guard valeur(setCookie) != nil, let setCookie else { return nil }
        let secure: Bool
        switch base {
        case origine.base: secure = false
        case origine.baseChiffree: secure = true
        default: return nil
        }
        let parties = setCookie.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        var gardes = [parties[0]]
        for nom in ["path", "max-age", "expires"] {
            if let p = parties.dropFirst().first(where: { ($0.split(separator: "=", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }) == nom }) {
                gardes.append(p)
            }
        }
        gardes.append("HttpOnly")
        if secure { gardes.append("Secure") }
        gardes.append("SameSite=Strict")
        return gardes.joined(separator: "; ")
    }

    /// La valeur du cookie `verrou` dans un en-tête `Cookie` (« a=b; verrou=…; c=d »), ou `nil`.
    public static func dans(_ enTeteCookie: String?) -> String? {
        guard let enTeteCookie else { return nil }
        for p in enTeteCookie.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) where p.hasPrefix(ProtocoleDuVerrou.nomCookie + "=") {
            let v = String(p.dropFirst(ProtocoleDuVerrou.nomCookie.count + 1))
            return motifValeur(v) ? v : nil
        }
        return nil
    }
}

/// L'état du verrou du cockpit, pour UNE origine (un autre port : on revérifie, les cookies ne séparent pas les ports). Les règles de sécurité, chacune avec
/// son test et son témoin :
/// - PAS DE SIGNATURE SANS LE VERROU DE L'APPLI : rien ne se signe ni ne s'associe si le verrou de l'appli n'est pas ouvert (`appliOuverte`) ; et la clé
///   elle-même (Secure Enclave) refuse de signer sans la preuve d'ouverture (`empreinteRequise` : l'écran la redemande par un geste, puis `reessayer`) ;
/// - PAS DE COOKIE SANS SIGNATURE : un cookie n'est posé qu'après un 200 du Mac à `associer` (le code du Mac) ou à `deverrouiller` (la signature vérifiée) ;
/// - le cookie n'est « ouvert » que relu dans la WebView ET reconnu par le Mac ; sinon `cookieNonGarde` (pas de boucle : on attend un geste).
@MainActor @Observable
public final class VerrouDuCockpit {
    public enum Etat: Equatable, Sendable {
        /// On ne sait pas encore : demander au Mac (GET /api/verrou, avec le cookie de la page).
        case aVerifier
        /// L'iPhone n'est pas associé au verrou de ce Mac : le code à 6 chiffres.
        case nonAssocie
        /// Associé, la session est fermée : signer un défi.
        case verrouille
        /// La session est ouverte, la page peut se charger.
        case deverrouille
        /// Un échec : sa phrase, et un geste pour réessayer. `associer` : le prochain essai redemande le code.
        case echec(Erreur, associer: Bool)
    }

    public enum Erreur: String, Sendable, CaseIterable {
        case codeFaux, pasDeCode, tropDEssais, defiExpire, signatureRefusee, empreinteRequise, cleInvalidee, cookieNonGarde, injoignable, refus, appliFermee
    }

    /// Ce que l'écran doit faire de cet état (pur).
    public enum Etape: Sendable { case verifier, deverrouiller, demanderLeCode, attendreUnGeste, rien }

    public private(set) var etat: Etat = .aVerifier
    /// Le nom que le Mac montre dans sa liste des téléphones associés.
    nonisolated public static let nomDeLAppli = "appli Fitra iPhone"
    @ObservationIgnored private var port: Int?
    @ObservationIgnored private let protocole: @Sendable (OrigineDuMandataire) -> ProtocoleDuVerrou
    @ObservationIgnored private let cle: any CleDuVerrou
    @ObservationIgnored private let memoire: any MemoireDuVerrou
    @ObservationIgnored private let cookies: any CookiesDeLaPage

    public init(protocole: @escaping @Sendable (OrigineDuMandataire) -> ProtocoleDuVerrou, cle: any CleDuVerrou, memoire: any MemoireDuVerrou,
                cookies: any CookiesDeLaPage) {
        self.protocole = protocole; self.cle = cle; self.memoire = memoire; self.cookies = cookies
    }

    /// L'état pour cette origine (une autre origine repart à « à vérifier »).
    public func etatPour(_ o: OrigineDuMandataire) -> Etat {
        if port != o.port { port = o.port; etat = .aVerifier }
        return etat
    }

    /// Fait l'étape AUTOMATIQUE de l'état (vérifier, ou signer un défi) et rend le nouvel état ; rien si le verrou de l'appli n'est pas ouvert.
    @discardableResult
    public func avancer(_ o: OrigineDuMandataire, appliOuverte: Bool) async -> Etat {
        guard appliOuverte else { return etatPour(o) }
        switch Self.etape(etatPour(o)) {
        case .verifier: return poser(o, await verifier(o))
        case .deverrouiller: return poser(o, await deverrouiller(o, appliOuverte: appliOuverte))
        case .demanderLeCode, .attendreUnGeste, .rien: return etat
        }
    }

    /// L'association, avec le code tapé par la personne (une fois). Rien sans le verrou de l'appli ouvert.
    @discardableResult
    public func associer(_ o: OrigineDuMandataire, code: String, appliOuverte: Bool, nom: String) async -> Etat {
        _ = etatPour(o)
        guard appliOuverte else { return poser(o, .echec(.appliFermee, associer: true)) }
        let chiffres = code.filter { ("0"..."9").contains($0) }
        guard chiffres.count == 6, code.allSatisfy({ ("0"..."9").contains($0) || $0 == " " }) else { return poser(o, .echec(.codeFaux, associer: true)) }
        let p = protocole(o)
        guard let jeton = await p.jetonDePage() else { return poser(o, .echec(.injoignable, associer: true)) }
        memoire.oublier()
        let spki: Data
        do { spki = try cle.creer() } catch { return poser(o, .echec(.cleInvalidee, associer: true)) }
        let corps: [String: ValeurJSON] = ["code": .texte(chiffres), "cle": .texte(spki.base64EncodedString()), "nom": .texte(String(nom.prefix(60))),
                                           "empreinte": .vrai(true)]
        switch await p.poster(ProtocoleDuVerrou.associer, jetonDePage: jeton, corps: corps) {
        case .ok(let textes, let setCookie):
            guard let id = textes["id"], Self.motifId(id) else { cle.oublier(); return poser(o, .echec(.refus, associer: true)) }
            memoire.garder(id)
            return poser(o, await ouvrirLaPage(o, p, setCookie))
        case .refus(_, let erreur):
            cle.oublier()
            return poser(o, .echec(Self.erreurDeCode(erreur), associer: true))
        case .injoignable:
            cle.oublier()
            return poser(o, .echec(.injoignable, associer: true))
        }
    }

    /// Un geste « Réessayer » (ou la preuve d'ouverture redemandée et réussie) : on repart de la vérification ; après un échec d'association, le code est
    /// redemandé.
    public func reessayer() {
        if case .echec(_, let associer) = etat, associer { etat = .nonAssocie } else { etat = .aVerifier }
    }

    /// Le cockpit a refusé une requête de la page (401 X-Verrou : la session a expiré), ou l'appli revient : on revérifie.
    public func expire() { etat = .aVerifier }

    /// Le déliement (un autre Mac, la liaison effacée) : l'association est oubliée, la clé effacée.
    public func oublier() {
        memoire.oublier()
        cle.oublier()
        etat = .aVerifier
    }

    // MARK: - le détail

    private func poser(_ o: OrigineDuMandataire, _ e: Etat) -> Etat {
        if port == o.port { etat = e }
        return e
    }

    private func verifier(_ o: OrigineDuMandataire) async -> Etat {
        let valeur = CookieDuVerrou.dans(await cookies.lire(base: o.base))
        guard let ouvert = await protocole(o).ouvert(valeur: valeur) else { return .echec(.injoignable, associer: false) }
        if ouvert { return .deverrouille }
        return memoire.id() == nil ? .nonAssocie : .verrouille
    }

    private func deverrouiller(_ o: OrigineDuMandataire, appliOuverte: Bool) async -> Etat {
        guard appliOuverte else { return .echec(.appliFermee, associer: false) }
        guard let id = memoire.id() else { return .nonAssocie }
        let p = protocole(o)
        guard let jeton = await p.jetonDePage() else { return .echec(.injoignable, associer: false) }
        let defi: String
        switch await p.poster(ProtocoleDuVerrou.defi, jetonDePage: jeton, corps: [:]) {
        case .ok(let textes, _):
            guard let d = textes["defi"], Self.motifDefi(d) else { return .echec(.refus, associer: false) }
            defi = d
        case .refus(_, let erreur):
            return Self.oubliee(erreur) ? oublierEt(.nonAssocie) : .echec(.refus, associer: false)
        case .injoignable:
            return .echec(.injoignable, associer: false)
        }
        let signature: Data
        do { signature = try cle.signer(Data(defi.utf8)) }
        catch ErreurCleDuVerrou.empreinteRequise { return .echec(.empreinteRequise, associer: false) }
        catch ErreurCleDuVerrou.cleInvalidee { return oublierEt(.echec(.cleInvalidee, associer: true)) }
        catch { return .echec(.refus, associer: false) }
        let corps: [String: ValeurJSON] = ["id": .texte(id), "defi": .texte(defi), "signature": .texte(signature.base64EncodedString())]
        switch await p.poster(ProtocoleDuVerrou.deverrouiller, jetonDePage: jeton, corps: corps) {
        case .ok(_, let setCookie):
            return await ouvrirLaPage(o, p, setCookie)
        case .refus(_, let erreur):
            if Self.oubliee(erreur) { return oublierEt(.nonAssocie) }
            if erreur.contains("périmé") || erreur.contains("inconnu") { return .echec(.defiExpire, associer: false) }
            if erreur.contains("signature") { return .echec(.signatureRefusee, associer: false) }
            return .echec(.refus, associer: false)
        case .injoignable:
            return .echec(.injoignable, associer: false)
        }
    }

    /// Le cookie rendu par le Mac (après un 200 seulement) : posé dans la WebView, RELU, puis reconnu par le Mac ; sinon il n'est pas ouvert.
    private func ouvrirLaPage(_ o: OrigineDuMandataire, _ p: ProtocoleDuVerrou, _ setCookie: String?) async -> Etat {
        guard let v = CookieDuVerrou.valeur(setCookie), let pose = CookieDuVerrou.pourLaPage(origine: o, base: o.base, setCookie: setCookie)
        else { return .echec(.refus, associer: false) }
        await cookies.poser(base: o.base, setCookie: pose)
        let relu = CookieDuVerrou.dans(await cookies.lire(base: o.base))
        guard relu == v else { return .echec(.cookieNonGarde, associer: false) }
        switch await p.ouvert(valeur: relu) {
        case true?: return .deverrouille
        case false?: return .echec(.cookieNonGarde, associer: false)
        case nil: return .echec(.injoignable, associer: false)
        }
    }

    /// Le Mac ne connaît plus cette appli (« aucune appli associée », « appli inconnue : réassocie-la… ») : on oublie l'association.
    private static func oubliee(_ erreur: String) -> Bool { erreur.contains("aucune appli") || erreur.contains("appli inconnue") }
    private func oublierEt(_ e: Etat) -> Etat { memoire.oublier(); cle.oublier(); return e }

    // MARK: - les formes (pures)

    /// L'id rendu par associerApp : « app- » + b64u(12 octets).
    nonisolated public static func motifId(_ t: String) -> Bool {
        guard t.hasPrefix("app-") else { return false }
        let r = t.dropFirst(4)
        return (8...64).contains(r.count) && r.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }
    /// Le défi de defiApp : b64u(32 octets).
    nonisolated public static func motifDefi(_ t: String) -> Bool { (16...128).contains(t.count) && t.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") } }

    nonisolated public static func etape(_ e: Etat) -> Etape {
        switch e {
        case .aVerifier: .verifier
        case .verrouille: .deverrouiller
        case .nonAssocie: .demanderLeCode
        case .deverrouille: .rien
        case .echec: .attendreUnGeste
        }
    }

    /// Les messages de passkey.js (verifierCode) : code faux, pas de code en cours, trop d'essais.
    nonisolated public static func erreurDeCode(_ erreur: String) -> Erreur {
        if erreur.contains("trop") { return .tropDEssais }
        if erreur.contains("pas de code") { return .pasDeCode }
        if erreur.contains("code faux") { return .codeFaux }
        return .refus
    }
}

/// Les phrases du verrou du cockpit (les mêmes clés que l'appli Android : verrou_cockpit.*), au catalogue en français, anglais et arabe.
public enum TextesVerrouDuCockpit {
    public static var ouverture: String { Chaines["verrou_cockpit.ouverture"] }
    public static var associerTitre: String { Chaines["verrou_cockpit.associer_titre"] }
    /// Le chemin du code sur le Mac (parler.html : réglages, « Verrou du téléphone », « Associer un téléphone »).
    public static var associerExplication: String { Chaines["verrou_cockpit.associer_explication"] }
    public static var associerBouton: String { Chaines["verrou_cockpit.associer_bouton"] }
    public static var nonAssocie: String { Chaines["verrou_cockpit.non_associe"] }
    public static var boutonCode: String { Chaines["verrou_cockpit.bouton_code"] }
    public static var boutonReessayer: String { Chaines["verrou_cockpit.bouton_reessayer"] }
    public static var boutonEmpreinte: String { Chaines["verrou_cockpit.bouton_empreinte"] }

    public static func pour(_ e: VerrouDuCockpit.Erreur) -> String {
        switch e {
        case .codeFaux: Chaines["verrou_cockpit.code_faux"]
        case .pasDeCode: Chaines["verrou_cockpit.pas_de_code"]
        case .tropDEssais: Chaines["verrou_cockpit.trop_d_essais"]
        case .defiExpire: Chaines["verrou_cockpit.defi_expire"]
        case .signatureRefusee: Chaines["verrou_cockpit.signature_refusee"]
        case .empreinteRequise: Chaines["verrou_cockpit.empreinte_requise"]
        case .cleInvalidee: Chaines["verrou_cockpit.cle_invalidee"]
        case .cookieNonGarde: Chaines["verrou_cockpit.cookie_non_garde"]
        case .injoignable: Chaines["verrou_cockpit.injoignable"]
        case .refus: Chaines["verrou_cockpit.refus"]
        case .appliFermee: Chaines["verrou_cockpit.appli_fermee"]
        }
    }

    /// Le bouton du geste qui suit l'échec.
    public static func bouton(_ erreur: VerrouDuCockpit.Erreur, associer: Bool) -> String {
        if erreur == .empreinteRequise { return boutonEmpreinte }
        return associer ? boutonCode : boutonReessayer
    }
}

#if DEBUG
/// Une clé LOGICIELLE (CryptoKit, en mémoire) : pour les tests et pour l'essai du simulateur, qui n'a PAS de Secure Enclave. N'existe qu'en Debug (garde :
/// PreuveCoquilleSourcesTests, avec les mots du crochet) : l'App Store ne la contient pas.
public final class CleLogicielleDuVerrou: CleDuVerrou, @unchecked Sendable {
    private let verrou = NSLock()
    private var cle: P256.Signing.PrivateKey?
    public init() {}
    public func creer() throws -> Data {
        let k = P256.Signing.PrivateKey()
        verrou.withLock { cle = k }
        return k.publicKey.derRepresentation
    }
    public func signer(_ donnees: Data) throws -> Data {
        guard let k = verrou.withLock({ cle }) else { throw ErreurCleDuVerrou.cleInvalidee }
        return try k.signature(for: donnees).derRepresentation
    }
    public func oublier() { verrou.withLock { cle = nil } }
}
#endif
