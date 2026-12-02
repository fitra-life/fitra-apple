import Foundation

/// L'état de la machine de liaison, rangé dans un fichier JSON écrit d'un seul coup. JAMAIS un jeton (ils sont au Trousseau) :
/// seulement la phase, l'identifiant du lien, le code court, l'heure de fin, etc. (`MachineLiaison.enregistrer`).
public struct StockageLiaisonFichier: StockageLiaison {
    private let fichier: URL

    public init(fichier: URL) { self.fichier = fichier }

    /// `Application Support/Fitra/liaison.json`.
    public static func parDefaut() throws -> StockageLiaisonFichier {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return StockageLiaisonFichier(fichier: support.appendingPathComponent("Fitra", isDirectory: true).appendingPathComponent("liaison.json"))
    }

    public func lire() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: fichier.path) else { return [:] }
        let donnees = try Data(contentsOf: fichier)
        // Un fichier abîmé ne contient aucun secret : on repart de « sans lien » plutôt que de bloquer la personne.
        return (try? JSONDecoder().decode([String: String].self, from: donnees)) ?? [:]
    }

    public func ecrire(_ etat: [String: String]) throws {
        try FileManager.default.createDirectory(at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encodeur = JSONEncoder()
        encodeur.outputFormatting = [.sortedKeys]
        try encodeur.encode(etat).write(to: fichier, options: .atomic)
        // Un lien ne se restaure pas sur un autre appareil : hors des sauvegardes.
        var url = fichier
        var valeurs = URLResourceValues()
        valeurs.isExcludedFromBackup = true
        try? url.setResourceValues(valeurs)
    }
}
