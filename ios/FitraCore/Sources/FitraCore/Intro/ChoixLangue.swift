import Foundation

/// Le réglage « Langue » de l'appli : Automatique (par défaut), ou une langue choisie. La clé est ce qui est gardé sur le téléphone.
public enum ReglageLangue: String, CaseIterable, Sendable {
    case automatique = "auto", francais = "fr", anglais = "en", arabe = "ar"

    public var cle: String { rawValue }
    public var langue: LangueAppli? { self == .automatique ? nil : LangueAppli(rawValue: rawValue) }

    /// Une clé inconnue, absente ou abîmée vaut « Automatique » (jamais une erreur au démarrage).
    public static func depuisCle(_ cle: String?) -> ReglageLangue { cle.flatMap { ReglageLangue(rawValue: $0) } ?? .automatique }
}

/// La langue de l'intro et de l'accueil : la MÊME règle pure que sur Android (capacites/…/intro/ChoixLangue.kt).
///  (a) les langues préférées de l'appareil, dans leur ordre : la PREMIÈRE qui est le français, l'anglais ou l'arabe ;
///  (b) sinon, la RÉGION : l'arabe pour les pays arabophones (Maghreb, Machrek, Golfe), le français pour les pays francophones
///      (France et ses régions d'outre-mer, Belgique, Suisse, Luxembourg, Monaco, Afrique francophone), l'anglais partout ailleurs ;
///  (c) le réglage « Langue » de l'appli l'emporte s'il n'est pas sur « Automatique ».
/// Une balise se lit par sa langue principale seulement : « arn », « frr » ou « fil » ne sont ni de l'arabe, ni du français, ni de l'anglais.
public enum ChoixLangue {
    public static let regionsArabophones: Set<String> = [
        "MA", "DZ", "TN", "LY", "MR",
        "EG", "SD", "LB", "SY", "JO", "PS", "IQ",
        "SA", "AE", "QA", "BH", "KW", "OM", "YE",
    ]

    public static let regionsFrancophones: Set<String> = [
        "FR", "RE", "GP", "MQ", "GF", "YT", "PM", "NC", "PF", "WF", "BL", "MF",
        "BE", "CH", "LU", "MC",
        "SN", "CI", "ML", "BF", "NE", "GN", "BJ", "TG", "CM", "GA", "CG", "CD", "CF", "TD", "MG", "DJ", "KM", "BI", "RW", "SC", "GQ",
    ]

    private static func morceaux(_ balise: String) -> [String] {
        balise.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
    }

    public static func langueDeLaBalise(_ balise: String) -> LangueAppli? {
        guard let principale = morceaux(balise).first?.lowercased() else { return nil }
        return LangueAppli.depuisCode(principale)
    }

    public static func regionDeLaBalise(_ balise: String) -> String? {
        morceaux(balise).dropFirst().first { m in
            (m.count == 2 && m.allSatisfy { $0.isLetter }) || (m.count == 3 && m.allSatisfy { $0.isNumber })
        }?.uppercased()
    }

    public static func langueDeLaRegion(_ region: String?) -> LangueAppli {
        let r = region?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        if regionsArabophones.contains(r) { return .ar }
        if regionsFrancophones.contains(r) { return .fr }
        return .en
    }

    /// (a) puis (b). `region` : la région de l'appareil (iPhone : Locale.current.region), sinon on la lit dans les balises.
    public static func detecter(preferees: [String], region: String?) -> LangueAppli {
        for balise in preferees { if let l = langueDeLaBalise(balise) { return l } }
        let donnee = region.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        let r = donnee ?? preferees.lazy.compactMap { regionDeLaBalise($0) }.first
        return langueDeLaRegion(r)
    }

    /// (c) : le réglage de l'appli, puis la détection.
    public static func effective(_ reglage: ReglageLangue, preferees: [String], region: String?) -> LangueAppli {
        reglage.langue ?? detecter(preferees: preferees, region: region)
    }
}
