import Foundation
import Security

// Où le pont réseau garde ses secrets : la clé du nœud WireGuard (état tsnet) et la clé de l'appareil. Dans le Trousseau, jamais dans un fichier :
// mot de passe générique, lisible seulement appareil déverrouillé, jamais copié sur un autre appareil ni dans iCloud (une copie restaurée ailleurs
// serait le MÊME nœud). C'est le `Coffre` que le Fitramobile.xcframework appelle (clés : `_machinekey`, `_profiles`, `_current-profile`, `profile-<id>`,
// `fitra-identite`). La même place garde le texte du code scanné, que le pont demande à chaque ouverture.

public protocol CoffreDeSecrets: Sendable {
    /// `nil` quand la clé n'existe pas. Lève quand le Trousseau refuse de répondre (appareil verrouillé…) : « absent » et « illisible » ne se confondent pas.
    func lire(_ cle: String) throws -> Data?
    /// `nil` ou vide : efface la clé.
    func ecrire(_ cle: String, _ valeur: Data?) throws
    /// Efface TOUTES les clés du pont (« J'ai perdu cet appareil », « Délier cet ordinateur »).
    func toutEffacer() throws
}

public struct CoffreTrousseau: CoffreDeSecrets {
    public static let service = "life.fitra.app.pont"

    private let operations: OperationsTrousseau
    private let gardes: GardesTrousseau

    public init(operations: OperationsTrousseau = .systeme, gardes: GardesTrousseau = GardesTrousseau()) { self.operations = operations; self.gardes = gardes }

    /// Ce qui identifie un élément (ou, sans clé, TOUS ceux du pont) : toujours non synchronisé avec iCloud.
    private func identite(_ cle: String?) -> [CFString: Any] {
        var d: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service,
                                  kSecAttrSynchronizable: gardes.horsICloud ? kCFBooleanFalse as Any : kCFBooleanTrue as Any]
        if let cle { d[kSecAttrAccount] = cle }
        return d
    }

    public func lire(_ cle: String) throws -> Data? {
        var requete = identite(cle)
        requete[kSecReturnData] = true
        requete[kSecMatchLimit] = kSecMatchLimitOne
        let (statut, donnees) = operations.chercher(requete as CFDictionary)
        if statut == errSecItemNotFound { return nil }
        guard statut == errSecSuccess else { throw ErreurTrousseau.statut(statut) }
        guard let donnees, !donnees.isEmpty else { return nil }
        return donnees
    }

    public func ecrire(_ cle: String, _ valeur: Data?) throws {
        let supprime = operations.supprimer(identite(cle) as CFDictionary)      // la valeur change : on remplace
        guard supprime == errSecSuccess || supprime == errSecItemNotFound else { throw ErreurTrousseau.statut(supprime) }
        guard let valeur, !valeur.isEmpty else { return }
        var attributs = identite(cle)
        attributs[kSecValueData] = valeur
        attributs[kSecAttrAccessible] = gardes.appareilSeulement ? kSecAttrAccessibleWhenUnlockedThisDeviceOnly : kSecAttrAccessibleAfterFirstUnlock
        let statut = operations.ajouter(attributs as CFDictionary)
        guard statut == errSecSuccess else { throw ErreurTrousseau.statut(statut) }
    }

    public func toutEffacer() throws {
        let statut = operations.supprimer(identite(nil) as CFDictionary)
        guard statut == errSecSuccess || statut == errSecItemNotFound else { throw ErreurTrousseau.statut(statut) }
    }
}

/// Le texte du code scanné (ou collé) : le pont le demande à CHAQUE ouverture de l'appli (la clé d'association y est déjà usée, il ne s'en sert que pour
/// retrouver le Mac). Il vit dans le coffre, jamais en clair sur le disque.
public protocol StockageQR: Sendable {
    func lire() -> String?
    func ranger(_ qr: String) throws
    func effacer() throws
}

/// Le port préféré du pont (contrat du mandataire 1.0.3) : celui que le pont a RENDU au dernier démarrage, gardé au coffre. Il garde l'origine des pages
/// (http://127.0.0.1:<port>) d'un lancement à l'autre, et avec elle leur localStorage.
public struct PortGardeDansLeCoffre: Sendable {
    public static let cle = "fitra-pont-port"
    private let coffre: any CoffreDeSecrets
    public init(coffre: any CoffreDeSecrets) { self.coffre = coffre }

    public func lire() -> Int? {
        guard let d = try? coffre.lire(Self.cle), let n = Int(String(decoding: d, as: UTF8.self)), (1...65_535).contains(n) else { return nil }
        return n
    }
    public func ranger(_ port: Int) throws { try coffre.ecrire(Self.cle, Data(String(port).utf8)) }
}

public struct QRGardeDansLeCoffre: StockageQR {
    public static let cle = "fitra-qr"
    private let coffre: any CoffreDeSecrets

    public init(coffre: any CoffreDeSecrets) { self.coffre = coffre }

    public func lire() -> String? {
        guard let d = try? coffre.lire(Self.cle), let texte = String(data: d, encoding: .utf8), !texte.isEmpty else { return nil }
        return texte
    }
    public func ranger(_ qr: String) throws { try coffre.ecrire(Self.cle, Data(qr.utf8)) }
    public func effacer() throws { try coffre.ecrire(Self.cle, nil) }
}

/// Le dossier de travail du pont : Application Support, protection de fichier « complete » (le pont ne tourne qu'appli ouverte, appareil déverrouillé),
/// exclu de la sauvegarde. Avec le coffre, aucun secret n'y est écrit ; le pont n'y garde que son dossier de travail.
public enum DossierDuPont {
    /// `Application Support/Fitra/pont`.
    public static func parDefaut() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appendingPathComponent("Fitra", isDirectory: true).appendingPathComponent("pont", isDirectory: true)
    }

    /// Crée le dossier (0700), pose la protection « complete » (sur l'iPhone) et l'exclut de la sauvegarde. Rappelable.
    public static func preparer(_ dossier: URL) throws {
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #if os(iOS) || os(watchOS) || os(tvOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: dossier.path)
        #endif
        var valeurs = URLResourceValues()
        valeurs.isExcludedFromBackup = true
        var url = dossier
        try url.setResourceValues(valeurs)
    }

    /// « J'ai perdu cet appareil » : tout le contenu part, le dossier reste (neuf, protégé, hors sauvegarde).
    public static func vider(_ dossier: URL) throws {
        if FileManager.default.fileExists(atPath: dossier.path) { try FileManager.default.removeItem(at: dossier) }
        try preparer(dossier)
    }
}
