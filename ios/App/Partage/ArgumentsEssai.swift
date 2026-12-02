import Foundation

/// En essai (configuration Debug) seulement : des arguments de lancement (`-etape ...`, `-essai trousseau`) pilotent l'appli pour les
/// captures et les preuves, sans piloter la fenêtre. Dans l'appli livrée (Release) : toujours `nil`, aucun réglage caché.
enum ArgumentsEssai {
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
