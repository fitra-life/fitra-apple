// Compilé SEULEMENT dans la variante Développeur (condition DEVELOPPEUR de l'appli) et dans les tests du paquet (SWIFT_PACKAGE) : jamais dans l'App Store
// (consigne du propriétaire : aucune voix en ligne à clé, aucun champ de clé, aucun guide vers une page de clés).
#if DEVELOPPEUR || SWIFT_PACKAGE
import Foundation
import FitraCore

/// Une ligne du menu déroulant. `fournisseur` nil : une voix de l'appareil (`id` est alors son identifiant). `cle` : ce qu'on garde comme choix.
public struct LigneDeVoix: Sendable, Equatable {
    public let cle: String
    public let libelle: String
    public let fournisseur: Fournisseur?
    public let id: String
}

/// Le MENU DÉROULANT des voix (voix-design.md §4), construit À L'EXÉCUTION : d'abord les voix de l'APPAREIL (hors ligne), puis celles de chaque fournisseur PRÊT,
/// lues par son API. Les mêmes règles qu'Android (les vecteurs le figent).
public enum MenuMixte {
    public static let locale = "locale"
    public static func cleLocale(_ nom: String) -> String { "\(locale):\(nom)" }
    public static func cleEnLigne(_ f: Fournisseur, _ id: String) -> String { "\(f.id):\(id)" }

    /// Les voix de l'appareil, de la langue : jamais une voix qui demande le réseau ou pas installée, jamais une autre langue. La langue exacte d'abord, puis la
    /// meilleure qualité, puis le nom (comparé en UTF-16, comme Kotlin).
    public static func locales(_ voix: [VoixLocaleDecrite], langue: String, libelle: (VoixLocaleDecrite) -> String) -> [LigneDeVoix] {
        // la règle de l'appareil vit dans FitraCore (MenuDesVoixLocales), la seule de l'App Store ; ici, ses lignes rejoignent le menu mixte
        MenuDesVoixLocales.construire(voix, langue: langue, libelle: libelle).map { LigneDeVoix(cle: cleLocale($0.nom), libelle: $0.libelle, fournisseur: nil, id: $0.nom) }
    }

    public static func construire(locales voixLocales: [VoixLocaleDecrite], enLigne: [Fournisseur: [VoixEnLigne]], langue: String, maintenantMs: Int64,
                                  libelleLocal: (VoixLocaleDecrite) -> String) -> [LigneDeVoix] {
        locales(voixLocales, langue: langue, libelle: libelleLocal) + lignesEnLigne(enLigne, langue: langue, maintenantMs: maintenantMs)
    }

    /// Les lignes EN LIGNE seules (ce qui s'ajoute, à la suite, aux voix de l'appareil).
    public static func lignesEnLigne(_ enLigne: [Fournisseur: [VoixEnLigne]], langue: String, maintenantMs: Int64) -> [LigneDeVoix] {
        var lignes: [LigneDeVoix] = []
        let p = Langues.premiere(langue)
        guard !p.isEmpty else { return lignes }
        for f in Fournisseur.allCases where f.actif(maintenantMs) && f.parle(langue) {
            var vus = Set<String>()
            let voix = (enLigne[f] ?? []).filter { $0.fournisseur == f && vus.insert($0.id).inserted }
            for v in voix.filter({ $0.langues.contains(p) }) + (f.voixMultilingues ? voix.filter({ !$0.langues.contains(p) }) : []) {
                lignes.append(LigneDeVoix(cle: cleEnLigne(f, v.id), libelle: libelle(v), fournisseur: f, id: v.id))
            }
        }
        return lignes
    }

    public static func libelle(_ v: VoixEnLigne) -> String { "\(v.nom) · \(v.fournisseur.nom) (en ligne)" }

    /// L'index de la voix gardée, sinon la première ; -1 si le menu est vide.
    public static func indexDuChoix(_ menu: [LigneDeVoix], garde: String?) -> Int {
        guard !menu.isEmpty else { return -1 }
        guard let garde else { return 0 }
        let cle = normaliser(garde)
        return menu.firstIndex { $0.cle == cle } ?? 0
    }

    public static func normaliser(_ garde: String) -> String {
        guard let deux = garde.firstIndex(of: ":") else { return cleLocale(garde) }
        let avant = String(garde[..<deux])
        return avant == locale || Fournisseur.parId(avant) != nil ? garde : cleLocale(garde)
    }
}

/// Ce qui peut empêcher une voix en ligne. La valeur brute : la clé de sa phrase et son nom dans les vecteurs.
public enum ErreurVoix: String, CaseIterable, Sendable, Error {
    case cleRefusee = "cle_refusee", creditEpuise = "credit_epuise", tropDeDemandes = "trop_de_demandes", regionRefusee = "region_refusee"
    case voixInconnue = "voix_inconnue", requeteRefusee = "requete_refusee", fournisseurIndisponible = "fournisseur_indisponible", reseau
    case reponseIllisible = "reponse_illisible", serviceArrete = "service_arrete", accordManquant = "accord_manquant", cleAbsente = "cle_absente"
    case voixRefusee = "voix_refusee", regionAbsente = "region_absente"
    public var code: String { rawValue }
}

/// Le classement d'une réponse en échec. Le CORPS sert seulement à distinguer les cas : il n'est JAMAIS montré (un fournisseur peut y recopier une partie de la clé).
/// « quota_exceeded » d'ElevenLabs est PLAUSIBLE (non documenté publiquement).
public enum ClasserErreur {
    public static func classer(_ f: Fournisseur, statut: Int, corps: String?) -> ErreurVoix {
        let json = corps.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        switch f {
        case .elevenlabs:
            let d = json?["detail"] as? [String: Any]
            let s = (d?["status"] as? String) ?? (d?["code"] as? String)
            if (400...499).contains(statut) && s == "quota_exceeded" { return .creditEpuise }
            switch statut {
            case 401, 403: return .cleRefusee
            case 404: return .voixInconnue
            case 429: return .tropDeDemandes
            case 400...499: return .requeteRefusee
            default: return .fournisseurIndisponible
            }
        // Google (Gemini, page api-errors) : 401 clé absente, fausse ou expirée (code « authentication »), 402 crédit épuisé, 403 permission, 429 rythme
        case .google:
            let code = (json?["error"] as? [String: Any])?["code"] as? String
            if statut == 401 || statut == 403 || code == "authentication" || code == "permission_denied" { return .cleRefusee }
            if statut == 402 || code == "payment_required" { return .creditEpuise }
            switch statut {
            case 429: return .tropDeDemandes
            case 400...499: return .requeteRefusee
            default: return .fournisseurIndisponible
            }
        // Azure (page REST) : 401 clé ou région fausse, 429 quota ou rythme dépassé (la page ne les distingue pas), 400 et 415 demande refusée, 502 et 503 service
        case .azure:
            switch statut {
            case 401, 403: return .cleRefusee
            case 429: return .tropDeDemandes
            case 400...499: return .requeteRefusee
            default: return .fournisseurIndisponible
            }
        }
    }
}

public enum DecisionListe: String, Sendable { case frais, relire }
public enum ApresEchec: String, Sendable { case secours, erreur, purger }

/// Le menu TOUJOURS À JOUR : relu à chaque ouverture, sauf liste de moins de 5 min ; sans réseau, la dernière liste de moins de 24 h sert ; une clé REFUSÉE efface
/// la liste ; une horloge qui a reculé compte comme une liste trop vieille.
public enum PolitiqueCache {
    public static func decider(lueLeMs: Int64?, maintenantMs: Int64) -> DecisionListe {
        guard let lueLeMs else { return .relire }
        let age = maintenantMs - lueLeMs
        return age >= 0 && age < ReglagesVoix.fraisMs ? .frais : .relire
    }

    public static func apresEchec(_ e: ErreurVoix, lueLeMs: Int64?, maintenantMs: Int64) -> ApresEchec {
        switch e {
        case .cleRefusee: return .purger
        case .regionRefusee, .serviceArrete, .accordManquant, .cleAbsente, .voixRefusee, .voixInconnue, .regionAbsente: return .erreur
        default:
            guard let lueLeMs else { return .erreur }
            let age = maintenantMs - lueLeMs
            return age >= 0 && age < ReglagesVoix.secoursMs ? .secours : .erreur
        }
    }
}

/// Le son arrive PAR MORCEAUX de tailles quelconques ; un échantillon PCM 16 bits fait deux octets : l'assembleur rend toujours un nombre PAIR d'octets.
public struct AssembleurPcm: Sendable {
    private var reste: UInt8?
    public init() {}

    public mutating func ajouter(_ o: Data) -> Data {
        guard !o.isEmpty else { return Data() }
        var tout = Data()
        if let r = reste { tout.append(r) }
        tout.append(o)
        if tout.count % 2 == 1 { reste = tout.last; tout.removeLast() } else { reste = nil }
        return tout
    }

    /// La fin du son : le nombre d'octets perdus (0 ou 1), et l'on repart de zéro.
    public mutating func finir() -> Int { let p = reste == nil ? 0 : 1; reste = nil; return p }
}

/// Un long texte part en plusieurs demandes (le même algorithme qu'en Kotlin, sur les unités UTF-16).
public enum DecoupeTexte {
    static let fins: Set<UInt16> = [0x2E, 0x21, 0x3F, 0x061F, 0x2026]

    public static func decouper(_ texte: String, max: Int) -> [String] {
        precondition(max >= 2)
        var t = Array(Blancs.rogner(texte).utf16)
        var segments: [String] = []
        while t.count > max {
            var p = -1
            for i in stride(from: max, through: 1, by: -1) where (fins.contains(t[i - 1]) && Blancs.est(t[i])) || t[i] == 0x0A { p = i; break }
            if p < 0 { for i in stride(from: max, through: 1, by: -1) where Blancs.est(t[i]) { p = i; break } }
            if p < 0 { p = max; if UTF16.isLeadSurrogate(t[p - 1]) { p -= 1 } }
            let s = Blancs.rogner(String(decoding: t[0..<p], as: UTF16.self))
            if !s.isEmpty { segments.append(s) }
            t = Blancs.rognerDebut(t[p...])
        }
        if !t.isEmpty { segments.append(String(decoding: t, as: UTF16.self)) }
        return segments
    }
}
#endif
