import Foundation

/// L'interprète des événements de la « porte » (`texte`, `fin`, `quota`, `erreur`) : le MÊME modèle d'événement pour la route de démonstration
/// et, plus tard, pour le cockpit de la personne (contrat-ia-demo.md v2 §2 ; contrat-appareil-ia-personne.md §2). Il transforme un événement SSE
/// en éléments neutres (`ElementDeReponse`) et garde les règles du format :
/// - `message_id` est OBLIGATOIRE sur un vrai flux, de la forme `msg_` + 26 signes, et le MÊME pour tous les événements d'une réponse ;
/// - `index` part de 0 et ne saute pas ;
/// - une seule issue : après elle, rien n'est plus interprété ;
/// - un nom d'événement inconnu est ignoré ; un événement connu mal formé est une faute de protocole (la réponse est abandonnée).
public struct InterpreteFluxIA: Sendable {
    private let identifiantObligatoire: Bool
    private var identifiant: String?
    private var indexAttendu = 0
    public private(set) var termine = false

    /// `identifiantObligatoire` : vrai pour la démonstration. Un autre serveur du même flux peut le rendre facultatif, mais seulement en le disant ici.
    public init(identifiantObligatoire: Bool = true) { self.identifiantObligatoire = identifiantObligatoire }

    private struct Texte: Decodable { let message_id: String?; let index: Int; let delta: String }
    private struct Usage: Decodable { let entree: Int; let sortie: Int }
    private struct Fin: Decodable { let message_id: String?; let usage: Usage; let arret: String }
    private struct Quota: Decodable { let message_id: String?; let message: String; let reessayer: Bool; let reessayer_apres: Int? }
    private struct Erreur: Decodable { let message_id: String?; let message: String; let reessayer: Bool; let reessayer_apres: Int? }

    private static let faute: [ElementDeReponse] = [.issue(.erreur(.protocole, reessayer: false, reessayerApres: nil))]

    public mutating func interpreter(_ evenement: EvenementSSE) -> [ElementDeReponse] {
        guard !termine else { return [] }
        let donnees = Data(evenement.donnees.utf8)
        let d = JSONDecoder()
        switch evenement.nom {
        case "texte":
            guard let t = try? d.decode(Texte.self, from: donnees), t.index == indexAttendu, let debut = verifier(t.message_id) else { return abandonner() }
            indexAttendu += 1
            return debut + (t.delta.isEmpty ? [] : [.texte(t.delta)])
        case "fin":
            guard let f = try? d.decode(Fin.self, from: donnees), f.usage.entree >= 0, f.usage.sortie >= 0,
                  let arret = ["fini": ArretReponse.fini, "longueur": .longueur][f.arret], let debut = verifier(f.message_id) else { return abandonner() }
            return finir(debut, .complete(arret))
        case "quota":
            guard let q = try? d.decode(Quota.self, from: donnees), let debut = verifier(q.message_id) else { return abandonner() }
            return finir(debut, .quota(reessayerApres: q.reessayer_apres))
        case "erreur":
            guard let e = try? d.decode(Erreur.self, from: donnees), let debut = verifier(e.message_id) else { return abandonner() }
            switch e.message {
            case "reponse_retenue": return finir(debut, .reponseRetenue)
            case "indisponible": return finir(debut, .erreur(.indisponible, reessayer: e.reessayer, reessayerApres: e.reessayer_apres))
            default: return finir(debut, .erreur(.autre(e.message), reessayer: e.reessayer, reessayerApres: e.reessayer_apres))
            }
        default:
            return []
        }
    }

    private mutating func finir(_ debut: [ElementDeReponse], _ issue: IssueConversation) -> [ElementDeReponse] {
        termine = true
        return debut + [.issue(issue)]
    }

    private mutating func abandonner() -> [ElementDeReponse] {
        termine = true
        return Self.faute
    }

    /// Contrôle l'identifiant d'un événement. Rend nil si le flux est fautif ; sinon les éléments d'ouverture (l'identifiant, la PREMIÈRE fois).
    private mutating func verifier(_ id: String?) -> [ElementDeReponse]? {
        guard let id else { return identifiantObligatoire ? nil : [] }
        guard Self.formeValide(id) else { return nil }
        if let courant = identifiant { return courant == id ? [] : nil }
        identifiant = id
        return [.identifiant(id)]
    }

    /// `msg_` suivi de 26 signes alphanumériques (Crockford, majuscules : on ne rejette pas une variante de casse).
    static func formeValide(_ id: String) -> Bool {
        let o = Array(id.utf8)
        guard o.count == 30, o.starts(with: Array("msg_".utf8)) else { return false }
        return o[4...].allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) }
    }
}
