import Foundation
import Observation

/// Ce que la charte permet, VU DE LA MONTRE. La montre ne montre pas la charte (15 à 22 Ko de texte légal ne se lisent pas sur un poignet) : elle lit
/// seulement si la charte BLOQUE, et dit alors « accepte la charte sur ton iPhone ». La charte est celle du compte : une seule acceptation, sur l'iPhone.
/// Tant qu'on ne sait pas (chargement, hors ligne, erreur), l'usage reste FERMÉ.
@MainActor @Observable
public final class ModeleUsageCharte {
    public enum Etat: Equatable, Sendable {
        case chargement
        /// Rien ne bloque : pas de charte, déjà acceptée, ou rien à accepter.
        case ouvert
        /// Une nouvelle version est annoncée : l'usage reste ouvert jusqu'à cette heure (secondes Unix).
        case annoncee(avant: Int64)
        /// La charte est à accepter : l'usage est FERMÉ jusqu'à ce que la personne l'accepte sur son iPhone.
        case aAccepterSurLiPhone
        case horsLigne
        case erreur
    }

    public private(set) var etat: Etat = .chargement
    public var usagePermis: Bool {
        switch etat {
        case .ouvert, .annoncee: true
        case .chargement, .aAccepterSurLiPhone, .horsLigne, .erreur: false
        }
    }

    @ObservationIgnored private let liaison: LiaisonAppareil
    @ObservationIgnored private let horloge: any Horloge

    public init(liaison: LiaisonAppareil, horloge: any Horloge = HorlogeSysteme()) { self.liaison = liaison; self.horloge = horloge }

    /// Lit `GET /v1/charte` et décide (c'est la montre qui décide : le serveur ne bloque rien lui-même).
    public func charger() async {
        etat = .chargement
        let reponse: ReponseHttp
        do { reponse = try await liaison.envoyerAuCompte(methode: "GET", chemin: "/v1/charte", corps: Data()) }
        catch ErreurLiaison.indisponible { etat = .horsLigne; return }
        catch { etat = .erreur; return }
        switch reponse.statut {
        case 200:
            guard let lue = EtatCharte.lire(reponse.corps) else { etat = .erreur; return }
            switch PolitiqueCharte.decision(lue, maintenant: horloge.maintenant()) {
            case .rien: etat = .ouvert
            case .bandeau(let avant): etat = .annoncee(avant: avant)
            case .bloquer: etat = .aAccepterSurLiPhone
            }
        case 404: etat = .ouvert
        default: etat = .erreur
        }
    }
}
