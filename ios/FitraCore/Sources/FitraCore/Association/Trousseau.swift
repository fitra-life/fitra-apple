import Foundation
import Security

// La graine Ed25519 de l'appareil vit au Trousseau (décision du propriétaire, v1) : mot de passe générique, lisible seulement
// quand l'appareil est déverrouillé, jamais copié sur un autre appareil ni dans iCloud. Ed25519 ne peut pas vivre
// dans la Secure Enclave (qui ne fait que P-256) : c'est la graine de 32 octets qu'on range, sans matériel ;
// une clé matérielle (`es256`) viendra plus tard, le champ `alg` du lien la prévoit.

public enum ErreurTrousseau: Error, Equatable {
    /// La graine n'a pas 32 octets (à l'écriture, ou à la lecture d'un élément abîmé).
    case graineInvalide
    /// Une clé est déjà rangée : on ne la remplace pas en silence (l'identité de l'appareil changerait).
    case dejaPresente
    /// Réponse du système (par exemple -25308 : appareil verrouillé).
    case statut(OSStatus)
}

public protocol StockageGraine: Sendable {
    func lire() throws -> Data?
    func ranger(_ graine: Data) throws
    func effacer() throws
}

/// Les trois appels du Trousseau, remplaçables : les tests n'écrivent pas dans le vrai Trousseau de la machine.
public struct OperationsTrousseau: Sendable {
    public var ajouter: @Sendable (CFDictionary) -> OSStatus
    public var chercher: @Sendable (CFDictionary) -> (OSStatus, Data?)
    public var supprimer: @Sendable (CFDictionary) -> OSStatus

    public init(ajouter: @escaping @Sendable (CFDictionary) -> OSStatus,
                chercher: @escaping @Sendable (CFDictionary) -> (OSStatus, Data?),
                supprimer: @escaping @Sendable (CFDictionary) -> OSStatus) {
        self.ajouter = ajouter; self.chercher = chercher; self.supprimer = supprimer
    }

    /// Le vrai Trousseau du système.
    public static let systeme = OperationsTrousseau(
        ajouter: { SecItemAdd($0, nil) },
        chercher: { requete in
            var resultat: CFTypeRef?
            let statut = SecItemCopyMatching(requete, &resultat)
            return (statut, resultat as? Data)
        },
        supprimer: { SecItemDelete($0) })
}

/// Gardes coupables pour les tests témoins. En production, toutes sont vraies.
public struct GardesTrousseau: Sendable {
    /// Lisible seulement appareil déverrouillé, et seulement sur CET appareil.
    public var appareilSeulement: Bool
    /// Jamais dans le Trousseau iCloud.
    public var horsICloud: Bool
    /// Une clé déjà rangée n'est jamais remplacée en silence.
    public var refuseEcrasement: Bool

    public init(appareilSeulement: Bool = true, horsICloud: Bool = true, refuseEcrasement: Bool = true) {
        self.appareilSeulement = appareilSeulement; self.horsICloud = horsICloud; self.refuseEcrasement = refuseEcrasement
    }
}

public struct TrousseauGraine: StockageGraine {
    private let service: String
    private let compte: String
    private let operations: OperationsTrousseau
    private let gardes: GardesTrousseau

    private static var accessibiliteSure: CFString { kSecAttrAccessibleWhenUnlockedThisDeviceOnly }

    public init(service: String = "life.fitra.app", compte: String = "cle-appareil-ed25519",
                operations: OperationsTrousseau = .systeme, gardes: GardesTrousseau = GardesTrousseau()) {
        self.service = service; self.compte = compte; self.operations = operations; self.gardes = gardes
    }

    /// Ce qui identifie l'élément : toujours non synchronisé avec iCloud.
    private var identite: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: compte,
         kSecAttrSynchronizable: gardes.horsICloud ? kCFBooleanFalse as Any : kCFBooleanTrue as Any]
    }

    public func ranger(_ graine: Data) throws {
        guard graine.count == 32 else { throw ErreurTrousseau.graineInvalide }
        var attributs = identite
        attributs[kSecValueData] = graine
        attributs[kSecAttrAccessible] = gardes.appareilSeulement ? Self.accessibiliteSure : kSecAttrAccessibleAfterFirstUnlock
        var statut = operations.ajouter(attributs as CFDictionary)
        if statut == errSecDuplicateItem {
            guard !gardes.refuseEcrasement else { throw ErreurTrousseau.dejaPresente }
            _ = operations.supprimer(identite as CFDictionary)
            statut = operations.ajouter(attributs as CFDictionary)
        }
        guard statut == errSecSuccess else { throw ErreurTrousseau.statut(statut) }
    }

    public func lire() throws -> Data? {
        var requete = identite
        requete[kSecReturnData] = true
        requete[kSecMatchLimit] = kSecMatchLimitOne
        let (statut, donnees) = operations.chercher(requete as CFDictionary)
        if statut == errSecItemNotFound { return nil }
        guard statut == errSecSuccess else { throw ErreurTrousseau.statut(statut) }
        guard let donnees, donnees.count == 32 else { throw ErreurTrousseau.graineInvalide }
        return donnees
    }

    public func effacer() throws {
        let statut = operations.supprimer(identite as CFDictionary)
        guard statut == errSecSuccess || statut == errSecItemNotFound else { throw ErreurTrousseau.statut(statut) }
    }
}

/// La clé de l'appareil : relue au Trousseau si elle y est, sinon créée UNE fois et rangée.
public enum CleAppareil {
    public static func chargerOuCreer(dans stockage: some StockageGraine) throws -> SignataireCryptoKit {
        if let graine = try stockage.lire() { return try SignataireCryptoKit(graine: graine) }
        let neuve = SignataireCryptoKit()
        try stockage.ranger(neuve.graine())
        return neuve
    }
}
