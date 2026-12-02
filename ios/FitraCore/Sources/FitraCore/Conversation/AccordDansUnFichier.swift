import Foundation

/// L'accord donné à l'IA tierce, retenu dans un petit fichier JSON `{"ia": "<nom>"}` : le NOM de l'IA acceptée, jamais un texte de conversation.
/// Il est hors des sauvegardes. Si le fichier manque ou est abîmé, l'accord est simplement redemandé ; si l'écriture échoue, il est redemandé la fois suivante.
public struct AccordDansUnFichier: StockageAccord {
    private let fichier: URL

    public init(fichier: URL) { self.fichier = fichier }

    /// `Application Support/Fitra/accord-ia.json`.
    public static func parDefaut() throws -> AccordDansUnFichier {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return AccordDansUnFichier(fichier: support.appendingPathComponent("Fitra", isDirectory: true).appendingPathComponent("accord-ia.json"))
    }

    public func nomAccepte() -> String? {
        guard let donnees = try? Data(contentsOf: fichier), let o = (try? JSONDecoder().decode([String: String].self, from: donnees)) else { return nil }
        return o["ia"]
    }

    public func memoriser(nom: String) {
        guard (try? FileManager.default.createDirectory(at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil,
              (try? JSONEncoder().encode(["ia": nom]).write(to: fichier, options: .atomic)) != nil else { return }
        var url = fichier
        var valeurs = URLResourceValues()
        valeurs.isExcludedFromBackup = true
        try? url.setResourceValues(valeurs)
    }

    public func oublier() { try? FileManager.default.removeItem(at: fichier) }
}

/// Un accord qui n'est retenu NULLE PART : quand le fichier ne peut pas être ouvert, l'accord est redemandé à chaque ouverture de la conversation.
public final class AccordEnMemoireVolatile: StockageAccord, @unchecked Sendable {
    private let verrou = NSLock()
    private var nom: String?
    public init() {}
    public func nomAccepte() -> String? { verrou.withLock { nom } }
    public func memoriser(nom: String) { verrou.withLock { self.nom = nom } }
    public func oublier() { verrou.withLock { nom = nil } }
}
