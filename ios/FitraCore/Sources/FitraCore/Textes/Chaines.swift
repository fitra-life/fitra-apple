import Foundation

/// Le catalogue des textes de l'appli (demande du propriétaire : l'intérieur de l'iPhone et de la montre en fr, en et ar). AUCUNE phrase visible
/// n'est écrite en dur dans le code (une garde le vérifie : ChainesEnDurTests) : le code demande un texte par sa CLÉ (« compte.non »), le catalogue
/// le donne dans la langue de l'appli. La source est App/Partage/Localizable.xcstrings (le français ; l'anglais et l'arabe y sont ajoutés par
/// outils/textes/generer_ios.py depuis les fichiers de la traductrice). Les variables s'écrivent {nom} et se remplissent par leur nom.
///  - Dans l'iPhone : la racine (RacineView) installe le catalogue du paquet de l'appli dans la langue du réglage « Langue » (ChoixLangue).
///  - Dans la montre : le catalogue du paquet, dans la langue que le système a choisie pour l'appli (elle n'a pas de réglage).
///  - Dans les tests (`swift test`) : le français du dépôt, lu dans le .xcstrings.
public protocol SourceDeChaines: Sendable {
    func texte(_ cle: String) -> String?
}

public enum Chaines {
    private final class Etat: @unchecked Sendable {
        let verrou = NSLock()
        var source: SourceDeChaines?
        var langue = "fr"
    }
    private static let etat = Etat()

    public static func installer(_ s: SourceDeChaines, langue: String = "fr") {
        etat.verrou.lock(); defer { etat.verrou.unlock() }
        etat.source = s; etat.langue = langue
    }

    /// Installe la source si aucune ne l'est encore, ou si la langue change (la racine de l'iPhone l'appelle à chaque dessin).
    public static func installerSiAutre(_ s: @autoclosure () -> SourceDeChaines, langue: String) {
        etat.verrou.lock(); defer { etat.verrou.unlock() }
        guard etat.source == nil || etat.langue != langue else { return }
        etat.source = s(); etat.langue = langue
    }

    /// La langue des textes installés (« fr », « en », « ar »).
    public static var langue: String { etat.verrou.lock(); defer { etat.verrou.unlock() }; return etat.langue }

    private static func source() -> SourceDeChaines {
        etat.verrou.lock()
        if let s = etat.source { etat.verrou.unlock(); return s }
        etat.verrou.unlock()
        // pas encore installé : le paquet de l'appli s'il porte le catalogue (la montre, l'iPhone avant FitraApp), sinon le français du dépôt (les tests)
        let paquet = SourceBundle(bundle: .main, langue: nil)
        let s: SourceDeChaines = paquet.texte("accueil.langue") != nil ? paquet : SourceXcstrings.francaisDuDepot()
        installer(s, langue: (s as? SourceBundle)?.langue ?? "fr")
        return s
    }

    /// Le texte d'une clé. Une clé absente donne la clé elle-même (visible, donc vue à l'essai) ; la garde de test exige qu'elle existe.
    public static subscript(_ cle: String) -> String { source().texte(cle) ?? cle }

    /// Un texte à variables : chaque {nom} reçoit sa valeur (une traduction peut les déplacer).
    public static func format(_ cle: String, _ valeurs: [String: any CustomStringConvertible]) -> String {
        var t = self[cle]
        for (nom, v) in valeurs { t = t.replacingOccurrences(of: "{\(nom)}", with: v.description) }
        return t
    }

    /// Les variables {nom} d'un texte (pour les gardes).
    public static func variables(_ texte: String) -> Set<String> {
        var s = Set<String>()
        var reste = texte[...]
        while let a = reste.firstIndex(of: "{"), let b = reste[a...].firstIndex(of: "}") {
            let nom = String(reste[reste.index(after: a)..<b])
            if !nom.isEmpty, nom.allSatisfy({ $0.isLowercase || $0 == "_" }) { s.insert(nom) }
            reste = reste[reste.index(after: b)...]
        }
        return s
    }
}

/// Un catalogue .xcstrings (du JSON) lu dans une langue : `strings.<clé>.localizations.<langue>.stringUnit.value`.
public struct SourceXcstrings: SourceDeChaines {
    public let textes: [String: String]

    public init(json: Data, langue: String) throws {
        guard let o = try JSONSerialization.jsonObject(with: json) as? [String: Any], let chaines = o["strings"] as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var t: [String: String] = [:]
        for (cle, v) in chaines {
            if let l = (v as? [String: Any])?["localizations"] as? [String: Any], let u = (l[langue] as? [String: Any])?["stringUnit"] as? [String: Any],
               let valeur = u["value"] as? String { t[cle] = valeur }
        }
        textes = t
    }

    public func texte(_ cle: String) -> String? { textes[cle] }

    /// Le français du dépôt : ios/App/Partage/Localizable.xcstrings, retrouvé depuis ce fichier source (les tests seulement).
    /// (#filePath DANS le corps : en argument par défaut, il prendrait le fichier de l'appelant.)
    static func francaisDuDepot() -> SourceXcstrings {
        var u = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { u.deleteLastPathComponent() }   // …/ios/FitraCore/Sources/FitraCore/Textes/Chaines.swift → …/ios
        let catalogue = u.appendingPathComponent("App/Partage/Localizable.xcstrings")
        return (try? Data(contentsOf: catalogue)).flatMap { try? SourceXcstrings(json: $0, langue: "fr") } ?? SourceXcstrings(vide: ())
    }

    private init(vide: Void) { textes = [:] }
}

/// Le catalogue compilé dans le paquet de l'appli (Localizable.xcstrings devient fr.lproj, en.lproj, ar.lproj) : dans la langue DONNÉE (le réglage
/// de l'appli, qui peut différer de celle du téléphone), ou, sans langue, dans celle que le système a choisie pour l'appli.
public struct SourceBundle: SourceDeChaines, @unchecked Sendable {
    private let paquet: Bundle
    public let langue: String

    public init(bundle: Bundle, langue: String?) {
        let choisie = langue ?? bundle.preferredLocalizations.first ?? "fr"
        if let chemin = bundle.path(forResource: choisie, ofType: "lproj"), let p = Bundle(path: chemin) { paquet = p } else { paquet = bundle }
        self.langue = String(choisie.prefix(2))
    }

    public func texte(_ cle: String) -> String? {
        let t = paquet.localizedString(forKey: cle, value: "\u{0}", table: "Localizable")
        return t == "\u{0}" ? nil : t
    }
}
