import Foundation

// Le contrat du jumelage avec la montre (design §3.3). CONTRAT SEULEMENT : aucune connexion, aucun réseau, et pas encore
// de WCSession. Quand l'appli branchera WatchConnectivity (activation au démarrage, avec son délégué), elle écrira un
// `LecteurMontre` qui répond avec `WCSession.isSupported()`, `activationState == .activated`, `isPaired` et
// `isWatchAppInstalled` ; tant que la session n'est pas activée, la bonne réponse est `.inconnu`, JAMAIS `.aucuneMontre`
// (annoncer « pas de montre » à tort serait fausser).

/// Ce que l'iPhone sait de sa montre.
public enum EtatMontre: Sendable, Equatable {
    /// Pas lu : la session n'est pas activée, ou n'a pas encore répondu.
    case inconnu
    /// Le système dit : aucune montre jumelée à cet iPhone.
    case aucuneMontre
    /// Une montre est jumelée ; l'appli montre y est installée ou non (pour « Installer sur ma montre »).
    case jumelee(appInstallee: Bool)

    /// La valeur que `ProfilAppareil.montreJumelee` attend : nil = pas lu (jamais « aucune montre » par défaut).
    public var jumelee: Bool? {
        switch self {
        case .inconnu: nil
        case .aucuneMontre: false
        case .jumelee: true
        }
    }
}

public protocol LecteurMontre: Sendable {
    func etat() async -> EtatMontre
}

/// Un lecteur qui ne touche à rien : pour les tests et l'aperçu.
public struct LecteurMontreSimule: LecteurMontre {
    private let etatDonne: EtatMontre
    public init(_ etat: EtatMontre) { etatDonne = etat }
    public func etat() async -> EtatMontre { etatDonne }
}

extension ProfilAppareil {
    /// Le même profil, avec ce que l'on sait maintenant de la montre.
    public func avecMontre(_ etat: EtatMontre) -> ProfilAppareil {
        var copie = self
        copie.montreJumelee = etat.jumelee
        return copie
    }
}
