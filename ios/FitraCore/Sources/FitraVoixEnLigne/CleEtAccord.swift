// Compilé SEULEMENT dans la variante Développeur (condition DEVELOPPEUR de l'appli) et dans les tests du paquet (SWIFT_PACKAGE) : jamais dans l'App Store
// (consigne du propriétaire : aucune voix en ligne à clé, aucun champ de clé, aucun guide vers une page de clés).
#if DEVELOPPEUR || SWIFT_PACKAGE
import Foundation
import FitraCore
import Security

/// La clé de la personne, une fois validée. Elle ne s'affiche JAMAIS : ni par `description`, ni par `debugDescription`, ni par réflexion (`dump`, `Mirror`).
public struct CleApi: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let valeur: String
    init(_ valeur: String) { self.valeur = valeur }
    public var description: String { "CleApi(****)" }
    public var debugDescription: String { "CleApi(****)" }
    public var customMirror: Mirror { Mirror(self, children: [Mirror.Child](), displayStyle: .struct) }
}

/// Ce que donne la saisie d'une clé collée. `refusee` : vide, caracteres, courte, longue, coffre (la phrase est `TextesVoix.texte("cle_" + raison)`).
public enum SaisieCle: Sendable, Equatable {
    case valide(CleApi)
    case refusee(String)
}

public enum Cles {
    /// Les blancs autour sont retirés ; ensuite, seulement des caractères ASCII visibles, de 8 à 512 (unités UTF-16, comme Kotlin).
    public static func normaliser(_ saisie: String) -> SaisieCle {
        let c = Blancs.rogner(saisie)
        if c.isEmpty { return .refusee("vide") }
        if c.utf16.contains(where: { $0 < 0x21 || $0 > 0x7E }) { return .refusee("caracteres") }
        if c.utf16.count < ReglagesVoix.cleMin { return .refusee("courte") }
        if c.utf16.count > ReglagesVoix.cleMax { return .refusee("longue") }
        return .valide(CleApi(c))
    }
}

/// Où vit la clé : le Trousseau. Jamais en clair, jamais dans un journal, jamais chez Fitra.
public protocol CoffreDeClesVoix: Sendable {
    func cle(_ f: Fournisseur) -> String?
    func garderCle(_ f: Fournisseur, _ cle: String) throws
    func oublierCle(_ f: Fournisseur) throws
    /// La région de la ressource (Azure) ; nil : pas de région.
    func region(_ f: Fournisseur) -> String?
    func garderRegion(_ f: Fournisseur, _ region: String?) throws
}

/// L'accord donné à UN fournisseur (sa valeur : « elevenlabs:v1 »).
public protocol StockageAccordsVoix: Sendable {
    func accord(_ f: Fournisseur) -> String?
    func garderAccord(_ f: Fournisseur, _ valeur: String?) throws
}

/// La dernière liste bien lue de chaque fournisseur.
public protocol StockageListesVoix: Sendable {
    func liste(_ f: Fournisseur) -> ListeGardee?
    func garderListe(_ f: Fournisseur, _ l: ListeGardee?) throws
}

/// L'accord avant le premier envoi (règle 5.1.2(i) d'Apple) : il NOMME le fournisseur ; si son texte change, la version monte et il est redemandé.
public enum AccordVoix {
    public static func valeur(_ f: Fournisseur) -> String { "\(f.id):v\(ReglagesVoix.accordVersion)" }
}

/// Le rangement des voix en ligne au TROUSSEAU, sous un service À PART (`life.fitra.app.voix`) : la clé, l'accord et la liste gardée. Mot de passe générique, lisible
/// seulement appareil déverrouillé, seulement sur CET appareil, jamais dans iCloud. Oublier les voix n'efface ni le pont, ni le compte, et l'inverse.
public struct RangementVoixTrousseau: CoffreDeClesVoix, StockageAccordsVoix, StockageListesVoix {
    public static let service = "life.fitra.app.voix"
    private let operations: OperationsTrousseau
    private let gardes: GardesTrousseau

    public init(operations: OperationsTrousseau = .systeme, gardes: GardesTrousseau = GardesTrousseau()) { self.operations = operations; self.gardes = gardes }

    private func identite(_ compte: String?) -> [CFString: Any] {
        var d: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service,
                                  kSecAttrSynchronizable: gardes.horsICloud ? kCFBooleanFalse as Any : kCFBooleanTrue as Any]
        if let compte { d[kSecAttrAccount] = compte }
        return d
    }

    func lire(_ compte: String) -> Data? {
        var q = identite(compte)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        let (statut, donnees) = operations.chercher(q as CFDictionary)
        guard statut == errSecSuccess, let donnees, !donnees.isEmpty else { return nil }
        return donnees
    }

    func ecrire(_ compte: String, _ valeur: Data?) throws {
        let s = operations.supprimer(identite(compte) as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw ErreurTrousseau.statut(s) }
        guard let valeur, !valeur.isEmpty else { return }
        var a = identite(compte)
        a[kSecValueData] = valeur
        a[kSecAttrAccessible] = gardes.appareilSeulement ? kSecAttrAccessibleWhenUnlockedThisDeviceOnly : kSecAttrAccessibleAfterFirstUnlock
        let statut = operations.ajouter(a as CFDictionary)
        guard statut == errSecSuccess else { throw ErreurTrousseau.statut(statut) }
    }

    /// Efface TOUT ce que les voix ont rangé (la suppression du compte peut l'appeler).
    public func toutEffacer() throws {
        let s = operations.supprimer(identite(nil) as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw ErreurTrousseau.statut(s) }
    }

    private func texte(_ compte: String) -> String? { lire(compte).map { String(decoding: $0, as: UTF8.self) }.flatMap { $0.isEmpty ? nil : $0 } }

    public func cle(_ f: Fournisseur) -> String? { texte("voix-cle-\(f.id)") }
    public func garderCle(_ f: Fournisseur, _ cle: String) throws { try ecrire("voix-cle-\(f.id)", Data(cle.utf8)) }
    public func oublierCle(_ f: Fournisseur) throws { try ecrire("voix-cle-\(f.id)", nil) }
    public func region(_ f: Fournisseur) -> String? { texte("voix-region-\(f.id)") }
    public func garderRegion(_ f: Fournisseur, _ region: String?) throws { try ecrire("voix-region-\(f.id)", region.map { Data($0.utf8) }) }
    public func accord(_ f: Fournisseur) -> String? { texte("voix-accord-\(f.id)") }
    public func garderAccord(_ f: Fournisseur, _ valeur: String?) throws { try ecrire("voix-accord-\(f.id)", valeur.map { Data($0.utf8) }) }
    public func liste(_ f: Fournisseur) -> ListeGardee? { texte("voix-liste-\(f.id)").flatMap { ListeGardee.lire(f, $0) } }
    public func garderListe(_ f: Fournisseur, _ l: ListeGardee?) throws { try ecrire("voix-liste-\(f.id)", l.map { Data($0.enJson().utf8) }) }
}
#endif
