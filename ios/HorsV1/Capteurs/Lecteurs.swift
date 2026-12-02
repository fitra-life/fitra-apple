import FitraCore
import Foundation

/// Le lecteur de l'appli : le vrai système. En essai seulement (configuration Debug), des arguments de lancement
/// permettent de montrer un profil simulé (`-profil telephone_avec_montre`) ou d'ouvrir un écran (`-etape capteurs`),
/// pour faire des captures sans piloter la fenêtre.
enum Lecteurs {
    static func choisi() -> any LecteurSysteme {
        if let nom = argument("-profil"), let p = Profils.tous.first(where: { $0.nom == nom }) { return LecteurSimule(p) }
        return LecteurApple()
    }

    static func argument(_ cle: String) -> String? {
        #if DEBUG
        let tous = ProcessInfo.processInfo.arguments
        guard let i = tous.firstIndex(of: cle), i + 1 < tous.count else { return nil }
        return tous[i + 1]
        #else
        return nil
        #endif
    }
}
