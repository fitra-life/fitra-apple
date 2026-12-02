import Foundation

// Le signalement d'une réponse de l'IA (règle 1.2 d'Apple ; contrat-ia-demo.md v2 §5) : `POST /v1/ia/signalement`, signé comme la conversation,
// `{conversation_id, message_id, motif, extrait}` → 202 `{"etat":"recu"}`. L'extrait est le SEUL texte que le service garde (30 jours, à part) :
// c'est la personne qui l'envoie, par un geste, après avoir lu ce qui part.

public enum MotifSignalement: String, Sendable, Equatable, CaseIterable { case offensant, dangereux, faux, autre }

public enum DefautSignalement: Error, Equatable, Sendable {
    case identifiantDeConversationInvalide
    case identifiantDeMessageInvalide
    case extraitVide
    case extraitTropLong
}

public struct DemandeDeSignalement: Sendable, Equatable {
    /// Au plus 4 000 signes (unités UTF-16, comme JavaScript).
    public static let extraitMax = 4_000

    public let conversationId: String
    public let messageId: String
    public let motif: MotifSignalement
    public let extrait: String

    public init(conversationId: String, messageId: String, motif: MotifSignalement, extrait: String) throws {
        guard DemandeConversation.estUnUuidQuatre(conversationId) else { throw DefautSignalement.identifiantDeConversationInvalide }
        guard InterpreteFluxIA.formeValide(messageId) else { throw DefautSignalement.identifiantDeMessageInvalide }
        guard !extrait.isEmpty else { throw DefautSignalement.extraitVide }
        guard extrait.utf16.count <= Self.extraitMax else { throw DefautSignalement.extraitTropLong }
        self.conversationId = conversationId; self.messageId = messageId; self.motif = motif; self.extrait = extrait
    }

    /// Un texte rendu assez court pour le signalement, coupé sur une limite de caractère (jamais au milieu d'un caractère).
    public static func abreger(_ texte: String) -> String {
        guard texte.utf16.count > extraitMax else { return texte }
        var r = ""
        var n = 0
        for c in texte {
            let u = String(c).utf16.count
            if n + u > extraitMax { break }
            r.append(c); n += u
        }
        return r
    }

    /// Le corps JSON, dans l'ordre du contrat.
    public var corps: Data {
        func j(_ t: String) -> String {
            let d = (try? JSONSerialization.data(withJSONObject: t, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data("\"\"".utf8)
            return String(decoding: d, as: UTF8.self)
        }
        return Data("{\"conversation_id\":\(j(conversationId)),\"message_id\":\(j(messageId)),\"motif\":\(j(motif.rawValue)),\"extrait\":\(j(extrait))}".utf8)
    }
}

public protocol SignalementConversation: Sendable {
    /// Envoie le signalement. Lève `ErreurConversation` s'il n'est pas reçu (202).
    func signaler(_ demande: DemandeDeSignalement) async throws
}
