import Foundation
import Observation

// LA COQUILLE DU COCKPIT sur l'iPhone (spec-coquille-cockpit-mobile.md §2, colonne iPhone du §3) : le cockpit épuré du Mac de la personne, dans un
// WKWebView, à travers le pont (le mandataire local de Fitramobile, sur http://127.0.0.1:<port>). Ici, tout ce qui se DÉCIDE, sans WebKit (FitraCore se
// compile aussi pour la montre, qui n'a pas de WebView) : l'écran (ios/App/iPhone/CoquilleView.swift) ne fait qu'appliquer ces décisions.
// La page et son menu viennent du Mac (GET /api/interface, lu par la page elle-même) : l'appli ne cache aucune page et n'en ajoute aucune.

/// L'UNIQUE origine de la coquille : `http://127.0.0.1:<port du mandataire>`.
public struct OrigineDuMandataire: Equatable, Sendable {
    public let port: Int
    public init(port: Int) { self.port = port }

    /// L'adresse d'un chemin de l'origine (« /parler ») ; `nil` si le port n'est pas un port, ou si le chemin n'est pas un chemin (« //hôte », « page »).
    public func url(_ chemin: String) -> URL? {
        guard (1...65_535).contains(port), chemin.hasPrefix("/"), !chemin.hasPrefix("//") else { return nil }
        var c = URLComponents()
        c.scheme = "http"; c.host = "127.0.0.1"; c.port = port
        guard let base = c.url, let u = URL(string: chemin, relativeTo: base)?.absoluteURL, estLaMeme(u) else { return nil }
        return u
    }

    /// Vrai pour une adresse de CETTE origine, exactement : http, 127.0.0.1, ce port, sans identifiant.
    public func estLaMeme(_ url: URL?) -> Bool {
        guard let url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return c.scheme?.lowercased() == "http" && c.host == "127.0.0.1" && c.port == port && c.user == nil && c.password == nil
    }

    /// Vrai pour `blob:http://127.0.0.1:<port>/…` (une donnée fabriquée par une page de l'origine).
    func estUnBlobDeLOrigine(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "blob" else { return false }
        let interieur = String(url.absoluteString.dropFirst("blob:".count))
        return estLaMeme(URL(string: interieur))
    }
}

public enum DecisionDeNavigation: Equatable, Sendable {
    case autoriser
    case refuser
    /// Une adresse d'ailleurs, ouverte par un geste : elle ne s'ouvre dans le navigateur qu'après la confirmation de la personne.
    case lienExterne(URL)
    /// Une « nouvelle fenêtre » vers l'origine : elle se charge dans LA vue (jamais une deuxième fenêtre).
    case chargerIci
}

/// Règle 1 et règle 13 du §3 : une seule origine ; un lien d'ailleurs, seulement par un geste et après confirmation ; jamais de fenêtre multiple.
public enum PolitiqueDeNavigation {
    public static func decider(_ url: URL?, origine: OrigineDuMandataire, cadrePrincipal: Bool, parLeGeste: Bool, nouvelleFenetre: Bool) -> DecisionDeNavigation {
        guard let url, let schema = url.scheme?.lowercased() else { return .refuser }
        if origine.estLaMeme(url) { return nouvelleFenetre ? .chargerIci : .autoriser }
        if !cadrePrincipal && !nouvelleFenetre {
            if schema == "about", ["blank", "srcdoc"].contains(url.absoluteString.dropFirst("about:".count).lowercased()) { return .autoriser }
            if origine.estUnBlobDeLOrigine(url) { return .autoriser }
            return .refuser
        }
        guard (schema == "https" || schema == "http"), url.host != nil, parLeGeste else { return .refuser }
        return .lienExterne(url)
    }
}

public enum DemandeDeMedia: Sendable { case camera, micro, cameraEtMicro }

/// Règle 5 du §3 : la caméra et le micro, seulement pour l'origine, et seulement si le système les a accordés ; le micro, seulement s'il est DÉCLARÉ dans
/// Info.plist (il ne l'est pas : la voix vient après la coquille). La position n'existe pas (aucune clé de position dans Info.plist).
public enum PolitiqueDesMedias {
    public static func accorder(_ demande: DemandeDeMedia, schema: String, hote: String, port: Int, origine: OrigineDuMandataire,
                                cameraAccordee: Bool, microAccorde: Bool, microDeclare: Bool) -> Bool {
        guard schema.lowercased() == "http", hote == "127.0.0.1", port == origine.port else { return false }
        let micro = microDeclare && microAccorde
        switch demande {
        case .camera: return cameraAccordee
        case .micro: return micro
        case .cameraEtMicro: return cameraAccordee && micro
        }
    }
}

/// Règle 15 du §3 : un téléchargement seulement depuis l'origine ; le fichier est rangé par l'appli, puis la personne le sauve où elle veut.
public enum PolitiqueDesTelechargements {
    public static func accepter(_ url: URL?, origine: OrigineDuMandataire) -> Bool {
        guard let url else { return false }
        return origine.estLaMeme(url) || origine.estUnBlobDeLOrigine(url)
    }

    /// Le nom suggéré par la page, sans chemin (jamais hors du dossier de l'appli) ; vide : « fichier ».
    public static func nom(suggere: String) -> String {
        let dernier = suggere.split(whereSeparator: { $0 == "/" || $0 == "\\" || $0 == ":" }).last.map(String.init) ?? ""
        let propre = dernier.filter { !$0.isNewline && $0 != "\u{0}" }.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        return propre.isEmpty ? "fichier" : String(propre.prefix(120))
    }
}

/// Règle 4 du §3 : la dictée native va dans UN seul sens. Le texte dicté devient une DONNÉE (une chaîne JSON) que le script pose dans le champ actif ;
/// il ne lit rien de la page et n'exécute jamais le texte.
public enum ScriptDeDictee {
    public static func remplir(_ texte: String) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: [texte], options: [])).map { String(decoding: $0, as: UTF8.self) } ?? "[\"\"]"
        // le tableau [texte] : on garde sa seule valeur ; « </ » et les séparateurs de ligne Unicode sont échappés (ils casseraient le script)
        let valeur = String(json.dropFirst().dropLast())
            .replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return "(function(t){var e=document.activeElement;if(!e)return;if(e.isContentEditable){e.textContent+=t;}else if('value' in e){e.value+=t;"
            + "e.dispatchEvent(new Event('input',{bubbles:true}));}})(" + valeur + ");"
    }
}

/// Le cookie de l'adresse d'amorçage (session 3) : HttpOnly (aucune page ne le lit), SameSite=Strict, Path=/, sans domaine, et de SESSION (ni Expires ni
/// Max-Age : il ne survit pas au mandataire, qui en fait un neuf à chaque démarrage).
public enum CookieDuMandataire {
    public static func estConforme(_ setCookie: String) -> Bool {
        let parts = setCookie.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let premier = parts.first, let egal = premier.firstIndex(of: "="),
              premier[..<egal] == ContratDuMandataire.nomDuCookie, !premier[premier.index(after: egal)...].isEmpty else { return false }
        var httpOnly = false, strict = false, racine = false
        for a in parts.dropFirst() {
            let bas = a.lowercased()
            if bas == "httponly" { httpOnly = true }
            else if bas == "samesite=strict" { strict = true }
            else if bas == "path=/" { racine = true }
            else if bas.hasPrefix("domain=") || bas.hasPrefix("expires=") || bas.hasPrefix("max-age=") || bas.hasPrefix("samesite=") || bas.hasPrefix("path=") {
                return false
            }
        }
        return httpOnly && strict && racine
    }
}

/// Le contrat du mandataire mobile 1.0.3 (connect-mobile d82fa14, docs/mandataire-mobile.md).
public enum ContratDuMandataire {
    /// `CheminAmorce` : l'adresse d'amorçage, traitée par le mandataire lui-même, jamais transmise au Mac.
    public static let cheminDAmorcage = "/_fitra/amorce"
    /// Le paramètre de l'adresse d'amorçage : le chemin de la page à ouvrir.
    public static let parametre = "vers"
    /// `NomCookie` : le cookie de session que pose l'amorçage.
    public static let nomDuCookie = "fitra_pont"
}

/// L'amorçage de la WebView (le cookie du mandataire, session 3) : la PREMIÈRE requête que la WebView charge elle-même, pour que le Set-Cookie aille dans
/// le magasin de CETTE WebView. Le jeton du pont va dans l'en-tête `X-Fitra-Pont`, jamais dans l'adresse.
public protocol AmorcageDuMandataire: Sendable {
    /// `nil` : rien ne part (pas de jeton, pas d'adresse du pont, une adresse qui n'est pas celle de l'origine ou de l'amorçage).
    func requete(origine: OrigineDuMandataire, pont: any PontReseau, vers: String) -> RequeteHttp?
}

/// L'amorçage par le pont : l'adresse vient de `AdresseAmorce(vers)` (le pont la BÂTIT, « Ne bâtis jamais l'adresse toi-même »), le jeton va dans
/// `X-Fitra-Pont`. L'adresse est vérifiée avant de partir : l'origine (le port RENDU par le pont), le chemin d'amorçage, « vers » = la page demandée, et
/// jamais le jeton dedans.
public struct AmorcageParLePont: AmorcageDuMandataire {
    public init() {}
    public func requete(origine: OrigineDuMandataire, pont: any PontReseau, vers: String) -> RequeteHttp? {
        guard let jeton = pont.jeton(), !jeton.isEmpty, origine.url(vers) != nil,
              let texte = pont.adresseAmorce(vers: vers), !texte.contains(jeton), let url = URL(string: texte), origine.estLaMeme(url),
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.path == ContratDuMandataire.cheminDAmorcage,
              let items = c.queryItems, items.count == 1, items[0].name == ContratDuMandataire.parametre, items[0].value == vers,
              let requete = c.percentEncodedQuery
        else { return nil }
        return RequeteHttp(methode: "GET", chemin: "\(c.percentEncodedPath)?\(requete)", enTetes: [AuthentificationPersonne.enTeteDuPont: jeton])
    }
}

/// Efface les cookies, le cache et le stockage de la WebView (délier, supprimer le compte).
public protocol NettoyeurDuWeb: Sendable {
    func effacer() async
}

/// La vie de la coquille : le VERROU DU COCKPIT d'abord (natif, VerrouDuCockpit : aucune page avant), puis l'amorçage du pont, en pause à l'arrière-plan,
/// rouverte (reconnexion, revérification du verrou, PUIS rechargement), rendue à l'écran NATIF de liaison sur un 401 du mandataire ou sans pont. Un 401
/// X-Verrou vient du COCKPIT (sa session a expiré) : il rouvre le verrou, jamais la liaison (leçon de l'essai du Fold).
@MainActor @Observable
public final class ModeleCoquille {
    public enum Ecran: Equatable, Sendable {
        case fermee
        /// La WebView charge `requete` (l'amorçage) ; `chargement` augmente à chaque rechargement voulu.
        case ouverte(OrigineDuMandataire, RequeteHttp, Int)
        case enPause
        case retourALaLiaison
        /// L'écran NATIF du verrou du cockpit, pour cette origine : aucune page tant que le Mac n'a pas ouvert la session.
        case verrouDuCockpit(OrigineDuMandataire)
    }

    public private(set) var ecran: Ecran = .fermee
    @ObservationIgnored private let pont: any PontReseau
    @ObservationIgnored private let amorcage: any AmorcageDuMandataire
    @ObservationIgnored private let nettoyeur: any NettoyeurDuWeb
    @ObservationIgnored private let vers: String
    @ObservationIgnored private let verrou: VerrouDuCockpit?
    @ObservationIgnored private let appliOuverte: @MainActor () -> Bool
    @ObservationIgnored private var chargements = 0

    /// `vers` : la page que la coquille ouvre (Parler) ; le Mac décide du reste (son menu, ses pages).
    /// `verrou` : le verrou du cockpit (le chemin « personne » le donne TOUJOURS ; seul l'essai du cookie du mandataire, en Debug, s'en passe).
    /// `appliOuverte` : le verrou de l'appli (Face ID, Touch ID ou le code) est-il ouvert ? Fermé, rien ne se signe ni ne s'associe.
    public init(pont: any PontReseau, amorcage: any AmorcageDuMandataire, nettoyeur: any NettoyeurDuWeb, vers: String = "/parler",
                verrou: VerrouDuCockpit? = nil, appliOuverte: @escaping @MainActor () -> Bool = { true }) {
        self.pont = pont; self.amorcage = amorcage; self.nettoyeur = nettoyeur; self.vers = vers; self.verrou = verrou; self.appliOuverte = appliOuverte
    }

    /// Le verrou du cockpit de cette coquille (l'écran natif du verrou le lit).
    public var verrouDuCockpit: VerrouDuCockpit? { verrou }

    /// Vrai si le pont est ouvert ET que son mandataire sait amorcer la page (sans rien ouvrir : la vue ouvre, le jeton lu au dernier moment).
    public var peutOuvrir: Bool {
        guard let port = pont.port else { return false }
        return amorcage.requete(origine: OrigineDuMandataire(port: port), pont: pont, vers: vers) != nil
    }

    /// Ouvre : sans pont, l'écran natif de liaison ; avec un verrou du cockpit pas encore ouvert pour cette origine, son écran natif (aucune page) ;
    /// sinon l'amorçage, le jeton LU MAINTENANT.
    public func ouvrir() {
        guard let port = pont.port else { ecran = .retourALaLiaison; return }
        let origine = OrigineDuMandataire(port: port)
        if let verrou, verrou.etatPour(origine) != .deverrouille { ecran = .verrouDuCockpit(origine); return }
        amorcer(origine)
    }

    /// Les étapes AUTOMATIQUES du verrou (vérifier, puis signer un défi s'il le faut : deux au plus, jamais en boucle) ; ouvert : l'amorçage. Appelée par
    /// l'écran natif du verrou à chaque apparition, et après un geste.
    public func avancerLeVerrou() async {
        guard case .verrouDuCockpit(let o) = ecran, let verrou else { return }
        for _ in 0..<2 {
            let etape = VerrouDuCockpit.etape(verrou.etatPour(o))
            guard etape == .verifier || etape == .deverrouiller else { return }
            let e = await verrou.avancer(o, appliOuverte: appliOuverte())
            guard ecran == .verrouDuCockpit(o) else { return }
            if e == .deverrouille { amorcer(o); return }
            if e == .echec(.appliFermee, associer: false) || e == .echec(.appliFermee, associer: true) { return }
        }
    }

    /// Le code à 6 chiffres tiré sur le Mac, tapé par la personne.
    public func associer(code: String, nom: String) async {
        guard case .verrouDuCockpit(let o) = ecran, let verrou else { return }
        if await verrou.associer(o, code: code, appliOuverte: appliOuverte(), nom: nom) == .deverrouille, ecran == .verrouDuCockpit(o) { amorcer(o) }
    }

    /// Le geste « Réessayer » (ou la preuve d'ouverture redemandée) : le verrou repart, puis son étape automatique.
    public func reessayer() async {
        guard case .verrouDuCockpit = ecran, let verrou else { return }
        verrou.reessayer()
        await avancerLeVerrou()
    }

    private func amorcer(_ origine: OrigineDuMandataire) {
        guard let r = amorcage.requete(origine: origine, pont: pont, vers: vers) else { ecran = .retourALaLiaison; return }
        chargements += 1
        ecran = .ouverte(origine, r, chargements)
    }

    /// La réponse du cadre principal, depuis l'origine : un 401 X-Verrou (le COCKPIT : sa session a expiré) rouvre le verrou natif ; tout autre 401 (le
    /// mandataire, `jeton_pont`) ramène à l'écran natif de liaison.
    public func reponseDuCadrePrincipal(url: URL?, statut: Int, xVerrou: Bool = false) {
        guard case .ouverte(let origine, _, _) = ecran, statut == 401, origine.estLaMeme(url) else { return }
        if xVerrou, let verrou {
            verrou.expire()
            ecran = .verrouDuCockpit(origine)
            return
        }
        ecran = .retourALaLiaison
    }

    public func passerEnArrierePlan() {
        if case .ouverte = ecran { ecran = .enPause }
    }

    /// Au retour : la reconnexion du pont d'abord (`reconnecter` : vrai si le pont est rouvert), PUIS la revérification du verrou du cockpit (la session a
    /// pu se fermer), puis un nouvel amorçage et le rechargement.
    public func revenirAuPremierPlan(_ reconnecter: () async -> Bool) async {
        guard ecran == .enPause else { return }
        guard await reconnecter() else { ecran = .retourALaLiaison; return }
        verrou?.expire()
        ouvrir()
    }

    /// Délier ou supprimer le compte : la WebView est effacée, l'association du verrou oubliée, et l'écran natif revient.
    public func oublier() async {
        verrou?.oublier()
        await nettoyeur.effacer()
        ecran = .retourALaLiaison
    }
}
