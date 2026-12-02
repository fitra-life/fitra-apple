import Foundation

/// La VARIANTE de l'appli, que le pont 1.0.4 signe pour le Mac (`FitramobilePoserVariante`, fitra-connecteur 36695e3 ; décision de la session 3) : le
/// cockpit d'un appareil « magasin » ne montre ni clé, ni guide, ni nom de fournisseur (règles des magasins). Une appli qui ne la pose pas compte comme
/// magasin (le plus strict).
/// Elle vient de la CONFIGURATION de compilation (la condition DEVELOPPEUR, posée par Developpeur.xcconfig seulement), JAMAIS d'un réglage ou du disque :
/// une appli de l'App Store ne peut pas se dire « développeur ». La décision `#if DEVELOPPEUR` est dans l'appli (App/iPhone/PontFitramobile.swift), car
/// FitraCore se compile comme un paquet, sans les conditions de l'appli ; ici, seulement la règle.
public enum VarianteDuPont {
    /// L'App Store.
    public static let magasinIOS = "magasin-ios"
    /// L'iPhone compilé par la personne (la variante Développeur).
    public static let developpeurIOS = "developpeur-ios"

    public static func pour(developpeur: Bool) -> String { developpeur ? developpeurIOS : magasinIOS }

    /// Pose la variante par `poser` (`FitramobilePoserVariante`), PUIS seulement `demarrer` (un `FitramobileDemarrer…`). À appeler à CHAQUE démarrage du
    /// pont. Une pose refusée lève une `ErreurPont` (`variante_inconnue` le plus souvent, gardée dans `.autre` avec son code) et `demarrer` n'est PAS appelé.
    public static func poserPuisDemarrer<T>(developpeur: Bool, poser: (String) throws -> Void, demarrer: () throws -> T) throws -> T {
        do {
            try poser(pour(developpeur: developpeur))
        } catch let e as ErreurPont {
            throw e
        } catch {
            throw ErreurPont.depuis(message: String(describing: error))
        }
        return try demarrer()
    }
}
