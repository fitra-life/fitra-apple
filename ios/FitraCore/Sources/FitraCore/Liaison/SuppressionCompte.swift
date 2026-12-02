import Foundation
import Observation

/// Ce que le service a répondu à la demande de suppression du compte. Rien n'est supprimé par cette demande : elle envoie un lien de
/// confirmation par e-mail (valable une heure) ; la personne termine par ce lien ou sur la page « Mon espace ».
public enum ResultatSuppression: Equatable, Sendable {
    /// 202 `confirmation_envoyee` : « regarde ton e-mail pour confirmer » (jamais « compte supprimé »).
    case confirmationEnvoyee
    /// 429 : pas avant ce délai.
    case attendre(secondes: Int)
    /// Panne du réseau : rien n'est parti ou aucune réponse n'est venue ; aucun réessai tout seul.
    case horsLigne
    /// 401 ou 403 : refusé (le code du service, s'il est donné).
    case refusee(code: String?)
    /// La machine a refusé de l'envoyer : l'appareil n'est pas relié et confirmé (ou il est révoqué).
    case nonRelie
    /// Toute autre réponse.
    case echec(statut: Int)
}

public extension LiaisonAppareil {
    /// `POST /v1/compte/suppression` `{"confirme":true}`, signée, une seule fois (jamais de réessai tout seul).
    func supprimerLeCompte() async -> ResultatSuppression {
        let reponse: ReponseHttp
        do {
            reponse = try await envoyerAuCompte(methode: "POST", chemin: "/v1/compte/suppression", corps: Data("{\"confirme\":true}".utf8))
        } catch ErreurLiaison.indisponible {
            return .horsLigne
        } catch is CancellationError {
            return .horsLigne
        } catch {
            return .nonRelie
        }
        let objet = (try? JSONSerialization.jsonObject(with: reponse.corps)) as? [String: Any]
        switch reponse.statut {
        case 202 where (objet?["etat"] as? String) == "confirmation_envoyee":
            return .confirmationEnvoyee
        case 429:
            return .attendre(secondes: Int(reponse.enTete("retry-after")?.trimmingCharacters(in: .whitespaces) ?? "") ?? 5)
        case 401, 403:
            return .refusee(code: objet?["code"] as? String)
        default:
            return .echec(statut: reponse.statut)
        }
    }
}

/// Le verrou de l'appareil (visage, empreinte ou code) : en vrai, `LocalAuthentication` ; en essai, une réponse donnée.
public protocol VerrouLocal: Sendable {
    func verifier(raison: String) async -> Bool
    /// L'appareil a-t-il un verrou (visage, empreinte ou code) ? Sans aucun, le chemin « personne » reste FERMÉ ; la suppression du compte, elle, ne bloque pas.
    func possedeUnVerrou() -> Bool
    /// Oublie la preuve d'ouverture gardée pour la clé du verrou du cockpit (plus de 5 minutes d'absence, ou une preuve redemandée par un geste).
    func oublierLaPreuve()
}

extension VerrouLocal {
    public func possedeUnVerrou() -> Bool { true }
    public func oublierLaPreuve() {}
}

/// L'écran « Supprimer mon compte » : il ne demande au service qu'APRÈS DEUX gestes : le verrou de l'appareil, et le nom de l'IA tapé.
@MainActor @Observable
public final class ModeleSuppression: Identifiable {
    public enum Ecran: Equatable, Sendable {
        case saisie
        case enCours
        /// Le service a envoyé le lien de confirmation par e-mail.
        case confirmationEnvoyee
        case attendre(secondes: Int)
        case horsLigne
        case refusee
        case nonRelie
        case verrouRefuse
        case echec
    }

    public var nomSaisi = ""
    public private(set) var ecran: Ecran = .saisie
    /// Le nom à taper : celui de l'IA ; sans nom (cas rare), le mot « supprimer ».
    public let nomAttendu: String

    @ObservationIgnored private let liaison: LiaisonAppareil
    @ObservationIgnored private let verrou: any VerrouLocal
    @ObservationIgnored private let raison: String

    public init(liaison: LiaisonAppareil, nomIA: String?, verrou: any VerrouLocal, raison: String = Chaines["compte.confirme_suppression_compte"]) {
        self.liaison = liaison
        self.verrou = verrou
        self.raison = raison
        let nom = nomIA?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        nomAttendu = nom.isEmpty ? "supprimer" : nom
    }

    public var peutDemander: Bool { Self.correspond(nomSaisi, nomAttendu) }

    /// Sans tenir compte des majuscules, des accents ni des espaces autour.
    public static func correspond(_ saisi: String, _ attendu: String) -> Bool {
        let a = normaliser(attendu)
        return !a.isEmpty && normaliser(saisi) == a
    }

    private static func normaliser(_ texte: String) -> String {
        texte.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    public func demander() async {
        guard peutDemander, ecran != .enCours else { return }
        ecran = .enCours
        guard await verrou.verifier(raison: raison) else { ecran = .verrouRefuse; return }
        switch await liaison.supprimerLeCompte() {
        case .confirmationEnvoyee: ecran = .confirmationEnvoyee
        case .attendre(let secondes): ecran = .attendre(secondes: secondes)
        case .horsLigne: ecran = .horsLigne
        case .refusee: ecran = .refusee
        case .nonRelie: ecran = .nonRelie
        case .echec: ecran = .echec
        }
    }
}
