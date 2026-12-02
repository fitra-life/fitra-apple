import FitraCore
import Observation

/// L'écran Capteurs ne décide rien : il affiche le `Rapport` que FitraCore a construit.
@MainActor @Observable
final class ModeleCapteurs {
    private(set) var rapport: Rapport?
    private let lecteur: any LecteurSysteme

    init(lecteur: any LecteurSysteme) { self.lecteur = lecteur }

    func charger() async {
        rapport = await Capacites.rapport(lecteur: lecteur)
    }
}
