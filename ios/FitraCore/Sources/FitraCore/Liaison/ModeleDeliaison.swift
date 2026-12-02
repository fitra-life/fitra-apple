import Foundation
import Observation

/// L'écran « Délier cet appareil » (point 23 du contrat des applis). Il ne décide RIEN : il demande une confirmation, n'envoie qu'après le geste, et dit
/// ce que le pilote a rendu. Rien n'est effacé tant que le service n'a pas répondu 204 ; sans réponse, « Réessayer » (la route est idempotente) ; et si la
/// personne efface quand même sur l'appareil, l'écran lui dit de retirer l'appareil dans « Mon espace », sur le site.
@MainActor @Observable
public final class ModeleDeliaison: Identifiable {
    public enum Ecran: Equatable, Sendable {
        /// « Délier cet appareil ? Il faudra le relier de nouveau. » : rien n'est parti.
        case confirmation
        case enCours
        /// 204 : tout est effacé ici, l'écran de liaison est revenu.
        case delie
        /// La personne a renoncé : rien n'est parti.
        case annule
        /// Pas de réseau, ou une panne du service : rien n'est effacé.
        case reessayer
        /// 429 : pas avant ce délai.
        case attendre(secondes: Int)
        /// Le service a refusé (401, 404…) : rien n'est effacé.
        case refuse
        /// La personne a effacé sur l'appareil SANS que le service le sache : elle doit le retirer sur le site.
        case effaceIci
        /// Le Trousseau ou le fichier refusent d'effacer.
        case erreurLocale
        /// La machine n'a rien envoyé : il n'y a plus de liaison à défaire.
        case impossible
    }

    public private(set) var ecran: Ecran = .confirmation

    @ObservationIgnored private let liaison: LiaisonAppareil
    @ObservationIgnored private let effacerAussi: @Sendable () -> Void
    @ObservationIgnored private let apres: @MainActor @Sendable () async -> Void

    /// `effacerAussi` : ce que l'appli garde ailleurs que dans la liaison (l'accord donné à l'IA tierce), effacé SEULEMENT quand la liaison l'est.
    /// `apres` : l'écran de liaison relit l'état (après chaque geste qui a pu le changer, jamais après « Annuler »).
    public init(liaison: LiaisonAppareil, effacerAussi: @escaping @Sendable () -> Void = {}, apres: @escaping @MainActor @Sendable () async -> Void) {
        self.liaison = liaison
        self.effacerAussi = effacerAussi
        self.apres = apres
    }

    /// « Réessayer » est offert après un échec (la route est idempotente).
    public var peutReessayer: Bool {
        switch ecran {
        case .reessayer, .attendre, .refuse, .erreurLocale: true
        default: false
        }
    }

    /// « Effacer quand même sur cet appareil » : seulement après un déliement qui n'a pas abouti, jamais avant.
    public var peutEffacerQuandMeme: Bool {
        switch ecran {
        case .reessayer, .attendre, .refuse: true
        default: false
        }
    }

    /// Plus rien à demander : l'écran n'offre que « Terminé ».
    public var estTermine: Bool {
        switch ecran {
        case .delie, .annule, .effaceIci, .impossible: true
        default: false
        }
    }

    /// Le geste « Délier cet appareil » (ou « Réessayer »).
    public func confirmer() async {
        guard ecran == .confirmation || peutReessayer else { return }
        ecran = .enCours
        switch await liaison.delierCetAppareil() {
        case .delie:
            effacerAussi()
            ecran = .delie
        case .horsLigne, .panneDuService: ecran = .reessayer
        case .attendre(let secondes): ecran = .attendre(secondes: secondes)
        case .refuse: ecran = .refuse
        case .nonPermis: ecran = .impossible
        case .echecLocal: ecran = .erreurLocale
        }
        await apres()
    }

    /// « Annuler » : rien n'est parti, rien n'est effacé.
    public func annuler() {
        guard ecran == .confirmation || peutReessayer else { return }
        ecran = .annule
    }

    /// « Effacer quand même sur cet appareil » : sans réponse du service, la clé, les jetons et l'état local partent d'ici ; le service, lui, n'est pas prévenu.
    public func effacerQuandMeme() async {
        guard peutEffacerQuandMeme else { return }
        ecran = .enCours
        do {
            try await liaison.effacerLocalement()
            effacerAussi()
            ecran = .effaceIci
        } catch {
            ecran = .erreurLocale
        }
        await apres()
    }
}
