import Foundation

/// Là où le système est interrogé. Un seul point d'entrée, remplaçable : les tests et les aperçus
/// donnent un `LecteurSimule`, l'appli donne `LecteurApple` (iOS et watchOS seulement).
public protocol LecteurSysteme: Sendable {
    func profil() async -> ProfilAppareil
}

/// Un lecteur qui ne touche à rien : il rend le profil qu'on lui donne.
public struct LecteurSimule: LecteurSysteme {
    private let profilDonne: ProfilAppareil
    public init(_ profil: ProfilAppareil) { profilDonne = profil }
    public func profil() async -> ProfilAppareil { profilDonne }
}

/// Ce que l'écran « Capteurs » appelle : lire le système, décider, et (si on veut) écrire `capacites.json`.
public enum Capacites {
    public static func rapport(lecteur: some LecteurSysteme, politique: Politique = Politique(), gardes: Gardes = Gardes()) async -> Rapport {
        Evaluateur.evaluer(await lecteur.profil(), politique: politique, gardes: gardes)
    }

    /// `capacites.json` : local, jamais envoyé tel quel.
    public static func ecrire(_ rapport: Rapport, dans fichier: URL) throws {
        try Data(RapportJson.ecrire(rapport).utf8).write(to: fichier, options: .atomic)
    }
}
