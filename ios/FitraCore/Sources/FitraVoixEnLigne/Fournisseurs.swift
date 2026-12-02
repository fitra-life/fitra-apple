// Compilé SEULEMENT dans la variante Développeur (condition DEVELOPPEUR de l'appli) et dans les tests du paquet (SWIFT_PACKAGE) : jamais dans l'App Store
// (consigne du propriétaire : aucune voix en ligne à clé, aucun champ de clé, aucun guide vers une page de clés).
#if DEVELOPPEUR || SWIFT_PACKAGE
import Foundation
import FitraCore

// Les VOIX EN LIGNE avec la clé de la personne (voix-design.md §2 voie (a), §4 et §5) : la même logique que life.fitra.voix sur Android, rejouée par les mêmes
// vecteurs (vecteurs-voix.json, à la racine du dépôt). Le téléphone appelle DIRECTEMENT le fournisseur choisi, avec la clé de la personne : rien ne passe par Fitra.
// Les faits des fournisseurs (adresses, en-têtes, modèles, formats, langues, voix, arrêt) ont été RELUS sur leurs pages (sources dans les vecteurs) :
// jamais de mémoire ; à chaque mise à jour, on les relit, on change les vecteurs, et les deux plateformes suivent.

/// Une région d'un fournisseur (Azure) : son identifiant, son nom, et l'adresse EXACTE de son API (écrite en entier : jamais fabriquée).
public struct RegionVoix: Sendable, Equatable, Hashable {
    public let id: String
    public let nom: String
    public let base: String
}

/// Un fournisseur de voix en ligne. L'ordre des cas est l'ordre du menu et du guide.
public enum Fournisseur: String, CaseIterable, Sendable {
    case elevenlabs
    /// Azure (Speech) : la page REST (relue) n'annonce aucun arrêt. 33 régions ; les 2 régions US Gov (azure.us) sont écartées.
    case azure
    /// « Google » : la synthèse vocale de l'API Gemini, avec une clé d'AI Studio. API « v1beta » (aistudio.google.com/docs/speech-generation, page sans date de mise à jour).
    /// Le format des événements de son flux n'est pas montré : une demande UNAIRE par morceau de texte, le son en base64 (audio/l16).
    case google
    // OpenAI (/v1/audio/speech) est RETIRÉ (choix du propriétaire) : OpenAI a annoncé l'arrêt de tts-1, tts-1-hd et gpt-4o-mini-tts (page des dépréciations relue).
    // OpenAI Realtime viendra plus tard. Google Cloud TTS n'est pas dans la v1.1 (aucune page ne dit qu'une clé suffit).

    public var id: String { rawValue }
    public var nom: String { switch self { case .elevenlabs: "ElevenLabs"; case .azure: "Azure"; case .google: "Google" } }
    /// Les adresses de son API (HTTPS, l'hôte seul) : les SEULS endroits où part la clé. Sans région : une seule ; avec régions : celle de chaque région.
    public var bases: [String] { switch self { case .elevenlabs: ["https://api.elevenlabs.io"]; case .azure: Self.regionsAzure.map(\.base); case .google: ["https://generativelanguage.googleapis.com"] } }
    public var regions: [RegionVoix] { switch self { case .elevenlabs, .google: []; case .azure: Self.regionsAzure } }
    /// La page où la personne crée sa clé (ou sa ressource), ouverte dans le navigateur du système (après « Ouvrir ce lien dans le navigateur ? »).
    public var pageDesCles: String {
        switch self {
        case .elevenlabs: "https://elevenlabs.io/app/api/api-keys"
        case .azure: "https://portal.azure.com/#create/Microsoft.CognitiveServicesAIFoundry"
        case .google: "https://aistudio.google.com/apikey"
        }
    }
    /// L'ancre de sa section sur la page d'aide /aide/voix/ du site (session 1 : minuscules, sans accent, jamais changée).
    public var ancreAide: String { rawValue }
    /// Le modèle demandé (vide : le fournisseur n'en a pas, la voix suffit).
    public var modele: String { switch self { case .elevenlabs: "eleven_flash_v2_5"; case .azure: ""; case .google: "gemini-3.8-flash-tts" } }
    /// Du PCM brut, 16 bits signés petit-boutiste, mono, à `frequence` Hz : il se joue pendant qu'il arrive, sans décodeur.
    public var format: String { switch self { case .elevenlabs: "pcm_24000"; case .azure: "raw-24khz-16bit-mono-pcm"; case .google: "audio/l16" } }
    public var frequence: Int { 24_000 }
    public var maxCaracteres: Int { switch self { case .elevenlabs: 40_000; case .azure, .google: 1_000 } }
    public var langues: [String] { ["fr", "en", "ar"] }
    /// L'instant (ms Unix, UTC) où le fournisseur ARRÊTE ce service ; nil : aucun arrêt annoncé.
    public var finDuServiceMs: Int64? { nil }
    /// Vrai : la liste des voix se lit par son API, avec la clé ; faux : sa liste fixe documentée.
    public var listeParLApi: Bool { self != .google }
    public var voixDocumentees: [String] {
        guard self == .google else { return [] }
        return ["Zephyr", "Puck", "Charon", "Kore", "Fenrir", "Leda", "Orus", "Aoede", "Callirrhoe", "Autonoe", "Enceladus", "Iapetus", "Umbriel", "Algieba", "Despina",
                "Erinome", "Algenib", "Rasalgethi", "Laomedeia", "Achernar", "Alnilam", "Schedar", "Gacrux", "Pulcherrima", "Achird", "Zubenelgenubi", "Vindemiatrix",
                "Sadachbia", "Sadaltager", "Sulafat"]
    }
    /// Vrai : la clé va avec une RÉGION (Azure), sans laquelle rien ne part.
    public var demandeRegion: Bool { self == .azure }
    /// Vrai : ses voix disent toutes les langues de ses modèles (celles qui déclarent la langue d'abord) ; faux : seules celles qui la déclarent.
    public var voixMultilingues: Bool { self != .azure }
    /// Vrai : le son arrive EN ENTIER dans une réponse JSON (base64), une demande par morceau de texte (Google) ; faux : en flux, au fil de l'eau.
    public var sonEnJson: Bool { self == .google }

    public func actif(_ maintenantMs: Int64) -> Bool { finDuServiceMs.map { maintenantMs < $0 } ?? true }
    public func parle(_ langue: String) -> Bool { let p = Langues.premiere(langue); return !p.isEmpty && langues.contains(p) }
    /// L'adresse de son API pour cette région (nil : région absente ou inconnue ; la région doit être EXACTEMENT l'une des siennes).
    public func base(region: String?) -> String? { demandeRegion ? regions.first { $0.id == region }?.base : bases.first }

    public static func parId(_ id: String) -> Fournisseur? { Fournisseur(rawValue: id) }
    /// Les seules adresses où une clé peut partir.
    public static let toutesLesBases: Set<String> = Set(allCases.flatMap(\.bases))
    /// Les SEULES adresses de fournisseurs écrites dans l'appli : les API et la page des clés (ou du portail) de chacun (voix-design.md §5, validé par le propriétaire).
    /// Elles s'ajoutent à la liste blanche de `LiensTests` (décisions de la coordination : ElevenLabs, puis les 33 régions d'Azure et son portail) ; une garde les fige.
    public static let adressesPubliques: Set<String> = Set(allCases.flatMap { $0.bases + [$0.pageDesCles] })
    /// Les fournisseurs PROPOSÉS dans le guide (le propriétaire et la coordination) : ElevenLabs, Azure, Google.
    public static let proposes: [Fournisseur] = [.elevenlabs, .azure, .google]

    /// Les 33 régions d'Azure qui ont la synthèse par REST (page relue), dans l'ordre de sa page.
    static let regionsAzure: [RegionVoix] = [
        RegionVoix(id: "australiaeast", nom: "Australia East", base: "https://australiaeast.tts.speech.microsoft.com"),
        RegionVoix(id: "brazilsouth", nom: "Brazil South", base: "https://brazilsouth.tts.speech.microsoft.com"),
        RegionVoix(id: "canadacentral", nom: "Canada Central", base: "https://canadacentral.tts.speech.microsoft.com"),
        RegionVoix(id: "canadaeast", nom: "Canada East", base: "https://canadaeast.tts.speech.microsoft.com"),
        RegionVoix(id: "centralus", nom: "Central US", base: "https://centralus.tts.speech.microsoft.com"),
        RegionVoix(id: "eastasia", nom: "East Asia", base: "https://eastasia.tts.speech.microsoft.com"),
        RegionVoix(id: "eastus", nom: "East US", base: "https://eastus.tts.speech.microsoft.com"),
        RegionVoix(id: "eastus2", nom: "East US 2", base: "https://eastus2.tts.speech.microsoft.com"),
        RegionVoix(id: "francecentral", nom: "France Central", base: "https://francecentral.tts.speech.microsoft.com"),
        RegionVoix(id: "germanywestcentral", nom: "Germany West Central", base: "https://germanywestcentral.tts.speech.microsoft.com"),
        RegionVoix(id: "centralindia", nom: "India Central", base: "https://centralindia.tts.speech.microsoft.com"),
        RegionVoix(id: "italynorth", nom: "Italy North", base: "https://italynorth.tts.speech.microsoft.com"),
        RegionVoix(id: "japaneast", nom: "Japan East", base: "https://japaneast.tts.speech.microsoft.com"),
        RegionVoix(id: "japanwest", nom: "Japan West", base: "https://japanwest.tts.speech.microsoft.com"),
        RegionVoix(id: "koreacentral", nom: "Korea Central", base: "https://koreacentral.tts.speech.microsoft.com"),
        RegionVoix(id: "northcentralus", nom: "North Central US", base: "https://northcentralus.tts.speech.microsoft.com"),
        RegionVoix(id: "northeurope", nom: "North Europe", base: "https://northeurope.tts.speech.microsoft.com"),
        RegionVoix(id: "norwayeast", nom: "Norway East", base: "https://norwayeast.tts.speech.microsoft.com"),
        RegionVoix(id: "qatarcentral", nom: "Qatar Central", base: "https://qatarcentral.tts.speech.microsoft.com"),
        RegionVoix(id: "southafricanorth", nom: "South Africa North", base: "https://southafricanorth.tts.speech.microsoft.com"),
        RegionVoix(id: "southcentralus", nom: "South Central US", base: "https://southcentralus.tts.speech.microsoft.com"),
        RegionVoix(id: "southeastasia", nom: "Southeast Asia", base: "https://southeastasia.tts.speech.microsoft.com"),
        RegionVoix(id: "swedencentral", nom: "Sweden Central", base: "https://swedencentral.tts.speech.microsoft.com"),
        RegionVoix(id: "switzerlandnorth", nom: "Switzerland North", base: "https://switzerlandnorth.tts.speech.microsoft.com"),
        RegionVoix(id: "switzerlandwest", nom: "Switzerland West", base: "https://switzerlandwest.tts.speech.microsoft.com"),
        RegionVoix(id: "uaenorth", nom: "UAE North", base: "https://uaenorth.tts.speech.microsoft.com"),
        RegionVoix(id: "uksouth", nom: "UK South", base: "https://uksouth.tts.speech.microsoft.com"),
        RegionVoix(id: "ukwest", nom: "UK West", base: "https://ukwest.tts.speech.microsoft.com"),
        RegionVoix(id: "westcentralus", nom: "West Central US", base: "https://westcentralus.tts.speech.microsoft.com"),
        RegionVoix(id: "westeurope", nom: "West Europe", base: "https://westeurope.tts.speech.microsoft.com"),
        RegionVoix(id: "westus", nom: "West US", base: "https://westus.tts.speech.microsoft.com"),
        RegionVoix(id: "westus2", nom: "West US 2", base: "https://westus2.tts.speech.microsoft.com"),
        RegionVoix(id: "westus3", nom: "West US 3", base: "https://westus3.tts.speech.microsoft.com")
    ]
}

/// Les réglages communs (les mêmes que les vecteurs).
public enum ReglagesVoix {
    public static let segmentMax = 1000
    public static let pagesMax = 5
    public static let fraisMs: Int64 = 300_000
    public static let secoursMs: Int64 = 86_400_000
    public static let cleMin = 8
    public static let cleMax = 512
    public static let nomMax = 60
    public static let accordVersion = 1
}

/// Les blancs, définis pareil sur les deux plateformes (espace, tabulation, retours à la ligne), sur les unités UTF-16 (comme Kotlin).
enum Blancs {
    static func est(_ u: UInt16) -> Bool { u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D }
    static func rogner(_ s: String) -> String {
        let u = Array(s.utf16); var a = 0; var b = u.count
        while a < b && est(u[a]) { a += 1 }
        while b > a && est(u[b - 1]) { b -= 1 }
        return String(decoding: u[a..<b], as: UTF16.self)
    }
    static func rognerDebut(_ u: ArraySlice<UInt16>) -> [UInt16] { Array(u.drop { est($0) }) }
    static func rognerFin(_ s: String) -> String {
        let u = Array(s.utf16); var b = u.count
        while b > 0 && est(u[b - 1]) { b -= 1 }
        return String(decoding: u[0..<b], as: UTF16.self)
    }
}

enum Langues {
    /// « fr-CH » → « fr », « ar_EG » → « ar », « » → « ».
    static func premiere(_ tag: String) -> String {
        let s = Blancs.rogner(tag).replacingOccurrences(of: "_", with: "-").lowercased()
        return s.split(separator: "-", omittingEmptySubsequences: false).first.map(String.init) ?? ""
    }
}

/// Une date en français, en UTC (« jour mois année »).
public enum DateFr {
    static let mois = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"]
    public static func jour(_ ms: Int64) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        let d = c.dateComponents([.day, .month, .year], from: Date(timeIntervalSince1970: Double(ms) / 1000))
        return "\(d.day!) \(mois[d.month! - 1]) \(d.year!)"
    }
}
#endif
