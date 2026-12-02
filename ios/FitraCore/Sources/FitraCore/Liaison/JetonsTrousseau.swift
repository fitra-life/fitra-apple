import Foundation
import Security

/// Les JETONS du compte (accès et renouvellement) vivent au Trousseau, comme la graine de l'appareil : mot de passe générique, lisible
/// seulement appareil déverrouillé, jamais copié sur un autre appareil ni dans iCloud. Ils tournent à chaque renouvellement : on remplace.
public struct JetonsTrousseau: StockageJetons {
    private let service: String
    private let compte: String
    private let operations: OperationsTrousseau
    private let gardes: GardesTrousseau

    public init(service: String = "life.fitra.app", compte: String = "jetons-du-compte",
                operations: OperationsTrousseau = .systeme, gardes: GardesTrousseau = GardesTrousseau()) {
        self.service = service; self.compte = compte; self.operations = operations; self.gardes = gardes
    }

    private var identite: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: compte,
         kSecAttrSynchronizable: gardes.horsICloud ? kCFBooleanFalse as Any : kCFBooleanTrue as Any]
    }

    public func ecrire(_ jetons: JetonsMachine) throws {
        let donnees = try JSONSerialization.data(
            withJSONObject: ["acces": jetons.acces, "renouvellement": jetons.renouvellement, "appareil_id": jetons.appareilId], options: [.sortedKeys])
        _ = operations.supprimer(identite as CFDictionary)      // les jetons tournent : on remplace l'ancienne paire
        var attributs = identite
        attributs[kSecValueData] = donnees
        attributs[kSecAttrAccessible] = gardes.appareilSeulement ? kSecAttrAccessibleWhenUnlockedThisDeviceOnly : kSecAttrAccessibleAfterFirstUnlock
        let statut = operations.ajouter(attributs as CFDictionary)
        guard statut == errSecSuccess else { throw ErreurTrousseau.statut(statut) }
    }

    public func lire() throws -> JetonsMachine? {
        var requete = identite
        requete[kSecReturnData] = true
        requete[kSecMatchLimit] = kSecMatchLimitOne
        let (statut, donnees) = operations.chercher(requete as CFDictionary)
        if statut == errSecItemNotFound { return nil }
        guard statut == errSecSuccess else { throw ErreurTrousseau.statut(statut) }
        guard let donnees, let o = try? JSONSerialization.jsonObject(with: donnees) as? [String: String],
              let acces = o["acces"], let renouvellement = o["renouvellement"], let appareil = o["appareil_id"]
        else { throw ErreurTrousseau.graineInvalide }
        return JetonsMachine(acces: acces, renouvellement: renouvellement, appareilId: appareil)
    }

    public func effacer() throws {
        let statut = operations.supprimer(identite as CFDictionary)
        guard statut == errSecSuccess || statut == errSecItemNotFound else { throw ErreurTrousseau.statut(statut) }
    }
}
