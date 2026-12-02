import FitraCore
import Foundation

/// Les deux fichiers de licences de l'appli, lus tels quels (octets exacts) : le LICENSE de la racine (copié par la construction) et les licences tierces
/// du pont.
enum SourcesLicencesBundle {
    static func octets(_ nom: String) -> Data? {
        guard let f = LicencesDeLAppli.fichiers.first(where: { ($0.extension.isEmpty ? $0.nom : "\($0.nom).\($0.extension)") == nom }) else { return nil }
        return octets(f)
    }

    private static func octets(_ nom: (nom: String, extension: String)) -> Data? {
        guard let url = Bundle.main.url(forResource: nom.nom, withExtension: nom.extension.isEmpty ? nil : nom.extension) else { return nil }
        return try? Data(contentsOf: url)
    }

    static func texte() -> String? { LicencesDeLAppli.texte(lire: octets) }
}
