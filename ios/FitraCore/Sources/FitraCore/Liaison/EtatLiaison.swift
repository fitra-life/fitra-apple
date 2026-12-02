import Foundation

// Ce que le PILOTE (`LiaisonAppareil`) range et rend. Toutes les règles vivent dans `MachineLiaison` ; ici, seulement des
// stockages, des erreurs à dire à l'écran et le résultat d'un renouvellement.

/// L'état de la machine entre deux ouvertures : `MachineLiaison.enregistrer` (JAMAIS un jeton, jamais une requête en vol).
public protocol StockageLiaison: Sendable {
    func lire() throws -> [String: String]
    func ecrire(_ etat: [String: String]) throws
}

/// Les JETONS (des secrets) : le vrai stockage est le Trousseau, jamais un fichier ou des préférences en clair.
public protocol StockageJetons: Sendable {
    func lire() throws -> JetonsMachine?
    func ecrire(_ jetons: JetonsMachine) throws
    func effacer() throws
}

public struct CodeAffiche: Sendable, Equatable {
    public let code: String
    public let expireA: Int64
}

/// Pourquoi une opération n'a pas abouti. Ce sont des FAITS rapportés à l'écran, jamais des décisions : la machine a déjà décidé.
public enum ErreurLiaison: Error, Equatable {
    /// La machine a refusé la route : rien n'est parti (avant le « oui »).
    case nonConfirmee
    /// La machine a refusé la route : l'appareil est révoqué, rien n'est parti.
    case revoque
    /// 400 : le défaut est celui de l'appli ; la machine ne réessaie pas, le journal l'a noté.
    case requeteInvalide
    /// 429 : attendre (secondes) sans insister.
    case attendre(secondes: Int)
    /// 401 après le réessai que la machine a permis.
    case refuse
    /// Panne du réseau ou réponse inattendue : jamais une erreur de la personne.
    case indisponible
    /// La machine n'a rien envoyé (l'état ne s'y prête pas).
    case etatIncompatible
}

/// Ce que dit le service au code de revue (`POST /v1/liens/{lien_id}/revue`) : des FAITS pour l'écran, jamais des décisions (la machine a déjà décidé).
/// Le succès (200) ne lève rien : le sondage habituel reçoit alors `approuve` et conclut.
public enum ErreurRevue: Error, Equatable, Sendable {
    /// 400 `requete_refusee` : le code n'a pas la bonne forme (ou un défaut de l'appli) ; aucun réessai tout seul.
    case requeteRefusee
    /// 403 `code_revue_refuse` : faux, révoqué, ou la revue est coupée.
    case codeRefuse
    /// 409 `deja_approuve` : le lien est déjà approuvé ; le sondage le lit tout de suite.
    case dejaApprouve
    /// 410 `lien_expire` : le code affiché est fini (la machine passe à « expiré »).
    case lienExpire
    /// 429 `trop_d_essais` : pas avant ce délai (lu dans l'état de la machine, d'après `Retry-After`).
    case attendre(secondes: Int)
    /// Panne du réseau ou réponse inattendue : jamais une erreur de la personne.
    case indisponible
    /// La machine n'a rien envoyé (aucun code affiché : l'état ne s'y prête pas).
    case etatIncompatible
}

public enum ResultatRenouvellement: Sendable, Equatable {
    case renouvele
    /// Après les essais permis, ou un 401 : « Liaison à vérifier », rien d'effacé.
    case aVerifier
    case revoque
    /// 403 `liaison_non_confirmee` : la question revient, ce n'est pas une révocation.
    case confirmationRequise
}
