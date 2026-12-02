import Foundation
import Observation

/// Les textes de la charte (`<version>/<langue>`) : en vrai, ceux du SITE (SourcesCharteEnLigne : plus aucune copie dans l'appli).
public protocol SourcesDeCharte: Sendable {
    func octets(version: String, langue: String) async -> Data?
}

/// L'écran de la charte : il s'affiche si `a_accepter`, avec une case JAMAIS précochée ; l'empreinte envoyée est celle du texte LU (et vérifié).
@MainActor @Observable
public final class ModeleCharte {
    public struct Presentation: Equatable, Sendable {
        public var version: String
        public var langue: String
        /// Le fichier embarqué, lu tel quel (l'écran en montre un rendu).
        public var texte: String
        public var texteUrl: URL?
        /// Vrai : tout est bloqué (sauf l'état, le déliement et la suppression). Faux : une nouvelle version annoncée, jusqu'à `avant`.
        public var bloquante: Bool
        public var avant: Int64?

        public init(version: String, langue: String, texte: String, texteUrl: URL? = nil, bloquante: Bool, avant: Int64? = nil) {
            self.version = version; self.langue = langue; self.texte = texte; self.texteUrl = texteUrl; self.bloquante = bloquante; self.avant = avant
        }
    }

    public enum Ecran: Equatable, Sendable {
        case chargement
        /// Le service n'a pas de charte (404) : rien à montrer, rien à bloquer.
        case aucune
        case rien
        case aAccepter(Presentation)
        /// Le fichier embarqué n'est pas celui du service (version absente, forme non canonique, empreinte différente, 400) : il faut mettre l'appli à jour.
        case miseAJourNecessaire
        case horsLigne
        case erreur
    }

    public private(set) var ecran: Ecran = .chargement
    /// La case de la personne : JAMAIS précochée.
    public var caseCochee = false

    @ObservationIgnored private let liaison: LiaisonAppareil
    @ObservationIgnored private let sources: any SourcesDeCharte
    @ObservationIgnored private let horloge: any Horloge
    @ObservationIgnored private let langues: [String]
    @ObservationIgnored private let maintenantDate: @Sendable () -> Date

    /// `langues` : les langues préférées de la personne (celles du système).
    public init(liaison: LiaisonAppareil, sources: any SourcesDeCharte, horloge: any Horloge = HorlogeSysteme(), langues: [String],
                maintenant: @escaping @Sendable () -> Date = { Date() }) {
        self.liaison = liaison; self.sources = sources; self.horloge = horloge; self.langues = langues; self.maintenantDate = maintenant
    }

    /// Lit `GET /v1/charte` et décide.
    public func charger() async {
        ecran = .chargement
        let reponse: ReponseHttp
        do { reponse = try await liaison.envoyerAuCompte(methode: "GET", chemin: "/v1/charte", corps: Data()) }
        catch ErreurLiaison.indisponible { ecran = .horsLigne; return }
        catch { ecran = .erreur; return }
        switch reponse.statut {
        case 200:
            guard let etat = EtatCharte.lire(reponse.corps) else { ecran = .erreur; return }
            ecran = await presenter(etat)
        case 404: ecran = .aucune
        default: ecran = .erreur
        }
    }

    /// « J'accepte » : seulement si la case a été cochée par la personne.
    public func accepter() async {
        guard caseCochee, case .aAccepter(let p) = ecran else { return }
        guard let octets = await sources.octets(version: p.version, langue: p.langue) else { ecran = .miseAJourNecessaire; return }
        let corps = (try? JSONSerialization.data(
            withJSONObject: ["version": p.version, "langue": p.langue, "empreinte": FormeCanonique.empreinte(octets), "accepte_le": Self.iso(maintenantDate())],
            options: [.sortedKeys])) ?? Data()
        let reponse: ReponseHttp
        do { reponse = try await liaison.envoyerAuCompte(methode: "POST", chemin: "/v1/compte/charte", corps: corps) }
        catch ErreurLiaison.indisponible { ecran = .horsLigne; return }
        catch { ecran = .erreur; return }
        let code = ((try? JSONSerialization.jsonObject(with: reponse.corps)) as? [String: Any])?["code"] as? String
        switch (reponse.statut, code) {
        case (200, _): ecran = .rien
        case (409, "charte_version_perimee"?): await charger()      // une version plus récente : on relit et on remontre
        case (400, "charte_invalide"?): ecran = .miseAJourNecessaire
        default: ecran = .erreur
        }
    }

    // MARK: - le détail

    private func presenter(_ etat: EtatCharte) async -> Ecran {
        let decision = PolitiqueCharte.decision(etat, maintenant: horloge.maintenant())
        guard decision != .rien else { return .rien }
        let langue = Self.choisirLaLangue(preferees: langues, disponibles: etat.courante.langues)
        guard let octets = await sources.octets(version: etat.courante.version, langue: langue), FormeCanonique.estCanonique(octets),
              FormeCanonique.empreinte(octets) == etat.courante.empreintes[langue], let texte = String(data: octets, encoding: .utf8)
        else { return .miseAJourNecessaire }
        var avant: Int64?
        if case .bandeau(let a) = decision { avant = a }
        return .aAccepter(Presentation(version: etat.courante.version, langue: langue, texte: texte, texteUrl: etat.courante.texteUrl[langue].flatMap(Self.adresseDuSite),
                                       bloquante: decision == .bloquer, avant: avant))
    }

    /// Le texte entier ne mène que sur le site, en HTTPS : une adresse donnée par le service ne renvoie jamais ailleurs.
    static func adresseDuSite(_ texte: String) -> URL? {
        guard let url = URL(string: texte), url.scheme == "https", url.host == "fitra.life" else { return nil }
        return url
    }

    /// La première langue préférée que le service propose ; sinon l'anglais, sinon la première du service.
    public static func choisirLaLangue(preferees: [String], disponibles: [String]) -> String {
        for p in preferees {
            let principale = String(p.lowercased().prefix { $0 != "-" && $0 != "_" })
            if disponibles.contains(principale) { return principale }
        }
        return disponibles.contains("en") ? "en" : (disponibles.first ?? "en")
    }

    private static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }
}

extension ModeleCharte.Ecran {
    /// Vrai quand rien ne bloque l'usage de l'appli (la conversation comprise) : rien à accepter, pas de charte, ou une nouvelle version seulement annoncée.
    /// Tant qu'on ne sait pas (chargement, hors ligne, erreur, mise à jour nécessaire), l'usage reste FERMÉ.
    public var permetLUsage: Bool {
        switch self {
        case .rien, .aucune: true
        case .aAccepter(let p): !p.bloquante
        case .chargement, .miseAJourNecessaire, .horsLigne, .erreur: false
        }
    }
}

extension ModeleCharte {
    public var usagePermis: Bool { ecran.permetLUsage }
}
