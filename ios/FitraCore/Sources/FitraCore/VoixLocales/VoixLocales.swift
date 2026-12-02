import Foundation

// Les voix de l'APPAREIL, hors ligne : la seule lecture à voix haute de la variante App Store (consigne du propriétaire : Apple refuse une
// clé d'API à saisir ; l'App Store n'a donc AUCUNE voix en ligne à clé). Les voix en ligne vivent dans FitraVoixEnLigne, compilé seulement sous DEVELOPPEUR.
// Les mêmes règles qu'Android (MenuDesVoix de la v1), rejouées par les vecteurs partagés à travers FitraVoixEnLigne.

/// Une voix telle que l'appareil la déclare (lue à l'exécution : `AVSpeechSynthesisVoice.speechVoices()`). Sur l'iPhone, toutes les voix sont sur l'appareil :
/// `reseauRequis` et `nonInstallee` restent faux ; ils existent pour rejouer les mêmes vecteurs qu'Android.
public struct VoixLocaleDecrite: Sendable, Equatable {
    public let nom: String
    public let langue: String
    public let reseauRequis: Bool
    public let nonInstallee: Bool
    public let qualite: Int
    public init(nom: String, langue: String, reseauRequis: Bool = false, nonInstallee: Bool = false, qualite: Int) {
        self.nom = nom; self.langue = langue; self.reseauRequis = reseauRequis; self.nonInstallee = nonInstallee; self.qualite = qualite
    }
}

/// Une ligne du menu des voix de l'appareil : `nom` (ce qu'on garde) et son libellé.
public struct EntreeVoixLocale: Sendable, Equatable {
    public let nom: String
    public let libelle: String
}

public enum MenuDesVoixLocales {
    /// Le préfixe gardé dans le choix (« locale:<nom> »), le même que le menu mixte de la variante Développeur.
    public static let prefixe = "locale:"

    /// Les voix de la langue : jamais une voix qui demande le réseau ou pas installée, jamais une autre langue. La langue exacte d'abord, puis la meilleure qualité,
    /// puis le nom (comparé en UTF-16, comme Kotlin).
    public static func construire(_ voix: [VoixLocaleDecrite], langue: String, libelle: (VoixLocaleDecrite) -> String) -> [EntreeVoixLocale] {
        let voulue = norm(rogner(langue))
        let premiere = premierePartie(voulue)
        guard !premiere.isEmpty else { return [] }
        return voix.filter { !$0.reseauRequis && !$0.nonInstallee && premierePartie(norm(rogner($0.langue))) == premiere }
            .sorted { a, b in
                let ea = norm(a.langue) == voulue ? 0 : 1, eb = norm(b.langue) == voulue ? 0 : 1
                if ea != eb { return ea < eb }
                if a.qualite != b.qualite { return a.qualite > b.qualite }
                return Array(a.nom.utf16).lexicographicallyPrecedes(Array(b.nom.utf16))
            }
            .map { EntreeVoixLocale(nom: $0.nom, libelle: libelle($0)) }
    }

    /// L'index de la voix gardée (« locale:<nom> » ou le nom seul), sinon la première ; -1 si le menu est vide.
    public static func indexDuChoix(_ menu: [EntreeVoixLocale], garde: String?) -> Int {
        guard !menu.isEmpty else { return -1 }
        guard let garde else { return 0 }
        let nom = garde.hasPrefix(prefixe) ? String(garde.dropFirst(prefixe.count)) : garde
        return menu.firstIndex { $0.nom == nom } ?? 0
    }

    static func norm(_ l: String) -> String { l.replacingOccurrences(of: "_", with: "-").lowercased() }
    static func premierePartie(_ l: String) -> String { l.split(separator: "-", omittingEmptySubsequences: false).first.map(String.init) ?? "" }
    /// Les blancs (espace, tabulation, retours à la ligne), sur les unités UTF-16, comme Kotlin.
    static func rogner(_ s: String) -> String {
        let u = Array(s.utf16); var a = 0; var b = u.count
        func blanc(_ x: UInt16) -> Bool { x == 0x20 || x == 0x09 || x == 0x0A || x == 0x0D }
        while a < b && blanc(u[a]) { a += 1 }
        while b > a && blanc(u[b - 1]) { b -= 1 }
        return String(decoding: u[a..<b], as: UTF16.self)
    }
}

/// Les phrases de la lecture par l'appareil (les mêmes qu'Android : « Lire la réponse »), au catalogue (voix.lire_reponse, voix.voix).
public enum TextesVoixLocales {
    public static var lireReponse: String { Chaines["voix.lire_reponse"] }
    public static var voix: String { Chaines["voix.voix"] }
}
