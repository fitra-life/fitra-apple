import FitraCore

/// HORS V1 : les mots de l'écran des capteurs (la v1 est sans Santé ni micro).
extension Textes {
    static func nom(_ c: Capteur) -> String {
        switch c {
        case .micro: "Micro"
        case .pas: "Pas"
        case .frequenceCardiaque: "Fréquence cardiaque"
        case .coeurRepos: "Cœur au repos"
        case .oxygene: "Oxygène"
        case .sommeil: "Sommeil"
        case .accelerometre: "Mouvement"
        case .poignetPorte: "Montre portée"
        case .lumiere: "Lumière"
        case .pression: "Pression de l'air"
        case .position: "Position"
        case .camera: "Caméra"
        }
    }

    /// Une phrase : ce que l'IA en fait. Les mesures restent sur l'appareil ; rien n'est envoyé dans cette version.
    static func usage(_ c: Capteur) -> String {
        switch c {
        case .micro: "Pour t'entendre quand tu parles, seulement pendant la conversation."
        case .pas: "Pour savoir si tu as bougé aujourd'hui."
        case .frequenceCardiaque: "Pour sentir ton repos ou ton effort, par moyennes, jamais la courbe."
        case .coeurRepos: "Pour suivre ta tendance sur plusieurs jours."
        case .oxygene: "Seulement si ton appareil le mesure. Jamais de conseil médical."
        case .sommeil: "Pour dire « nuit courte »."
        case .accelerometre: "Pour savoir si tu marches."
        case .poignetPorte: "Pour savoir si ta montre est portée."
        case .lumiere: "Pour sentir l'ambiance."
        case .pression: "Pour sentir les changements de hauteur."
        case .position: "Un lieu approximatif, seulement si tu l'actives."
        case .camera: "Pour voir, seulement si tu l'actives."
        }
    }
}
