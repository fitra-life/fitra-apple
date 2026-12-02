import FitraCore
import Foundation

/// Ce que chaque appli construit une fois : le vrai transport, le Trousseau, le fichier d'état. Rien d'autre ne les crée.
/// L'iPhone ET la montre l'emploient, chacun pour LUI-MÊME : une montre est un appareil à part, avec SA clé (son Trousseau), SON fichier d'état,
/// SON code, et elle est reliée à part (jamais par l'iPhone : aucune clé ne passe d'un appareil à l'autre).
@MainActor
enum Services {
    static func modeleConnexion(plateforme: String, nom: String) -> ModeleConnexion {
        let horloge = HorlogeSysteme()
        return ModeleConnexion(horloge: horloge) {
            try LiaisonAppareil(
                transport: try TransportURLSession(base: LiensFitra.baseApi), horloge: horloge, etat: try StockageLiaisonFichier.parDefaut(),
                jetons: JetonsTrousseau(), cle: TrousseauGraine(), plateforme: plateforme, nom: nom)
        }
    }

    /// Ce que l'appli garde ailleurs que dans la liaison : l'accord donné à l'IA tierce. Il est effacé quand la liaison l'est (« Délier cet appareil »),
    /// pour que la prochaine personne reliée à cet appareil le redonne elle-même.
    nonisolated static func oublierLAccord() {
        (try? AccordDansUnFichier.parDefaut())?.oublier()
    }
}
