import Foundation

/// Les trois langues de l'appli : l'intro et l'accueil d'abord (décision du propriétaire), puis tout l'intérieur (le catalogue
/// Localizable.xcstrings, lu par Chaines). L'arabe s'écrit de droite à gauche.
public enum LangueAppli: String, CaseIterable, Sendable {
    case fr, en, ar

    public var code: String { rawValue }
    public var droiteAGauche: Bool { self == .ar }

    public static func depuisCode(_ code: String?) -> LangueAppli? { code.flatMap { LangueAppli(rawValue: $0) } }
}

/// Les textes de l'intro, recopiés À L'OCTET PRÈS du site (commit fe300d9) : content/commun.ts (ouverture, ouverturePasser,
/// ouvertureSon, ouvertureCouper), content/en/commun.ts et content/ar/commun.ts. Déjà validés : un test fige leurs octets UTF-8.
public struct TextesIntro: Equatable, Sendable {
    public let phrase: String
    public let passer: String
    public let activerSon: String
    public let couperSon: String

    public static func de(_ langue: LangueAppli) -> TextesIntro {
        switch langue {
        case .fr: TextesIntro(phrase: "Libère ton IA, laisse-la vivre.", passer: "Passer", activerSon: "Activer le son", couperSon: "Couper le son")
        case .en: TextesIntro(phrase: "Free your AI, and let it live.", passer: "Skip", activerSon: "Turn on sound", couperSon: "Turn off sound")
        case .ar: TextesIntro(phrase: "حرّر ذكاءك الاصطناعي، ودعه يعيش.", passer: "تخطي", activerSon: "تشغيل الصوت", couperSon: "إيقاف الصوت")
        }
    }
}

/// Les textes de l'écran d'accueil de l'iPhone (Bienvenue) et du réglage « Langue ».
/// DÉJÀ VALIDÉS sur le site (octets figés) : « Confidentialité » / « Privacy » / « الخصوصية », « Langue » / « Language » / « اللغة »,
/// et les noms des langues « Français », « English », « العربية ».
/// NOUVEAUX, À FAIRE VALIDER PAR LE PROPRIÉTAIRE (l'arabe surtout) : badge, attente, phraseIA, relier, automatique. La phrase « le reste de l'appli est en
/// français » est retirée (l'appli est traduite). Une garde (CatalogueTests) exige que cette table dise ce que dit le catalogue.
public struct TextesAccueil: Equatable, Sendable {
    public let badgeIA: String
    public let attente: String
    /// « Tu parles à une IA, pas à un humain. » : dite dès la première ouverture.
    public let phraseIA: String
    public let relier: String
    public let confidentialite: String
    public let langue: String
    public let automatique: String

    /// Le nom de chaque langue, dans sa propre langue (comme le sélecteur du site).
    public static func nom(_ l: LangueAppli) -> String {
        switch l {
        case .fr: "Français"
        case .en: "English"
        case .ar: "العربية"
        }
    }

    public static func de(_ langue: LangueAppli) -> TextesAccueil {
        switch langue {
        case .fr: TextesAccueil(badgeIA: "IA", attente: "Ton IA t'attend.", phraseIA: "Tu parles à une IA, pas à un humain.", relier: "Relier mon IA",
                                confidentialite: "Confidentialité", langue: "Langue", automatique: "Automatique")
        case .en: TextesAccueil(badgeIA: "AI", attente: "Your AI is waiting.", phraseIA: "You are talking to an AI, not a human.", relier: "Connect my AI",
                                confidentialite: "Privacy", langue: "Language", automatique: "Automatic")
        case .ar: TextesAccueil(badgeIA: "ذكاء اصطناعي", attente: "ذكاؤك الاصطناعي ينتظرك.", phraseIA: "أنت تتحدث إلى ذكاء اصطناعي، لا إلى إنسان.", relier: "ربط ذكائي الاصطناعي",
                                confidentialite: "الخصوصية", langue: "اللغة", automatique: "تلقائي")
        }
    }
}
