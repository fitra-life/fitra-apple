import Foundation

// La conversation avec l'IA, côté appli : un CLIENT ABSTRAIT (`ClientConversation`) qui ne suppose RIEN de la démo. Sa première
// implémentation parle à la route de démonstration (`POST /v1/ia/conversation`, contrat-ia-demo.md v2) ; la même servira le connecteur de la
// personne (`contrat-appareil-ia-personne.md`) avec une autre stratégie d'authentification. Rien n'est gardé sur le disque ici.

public enum RoleMessage: String, Sendable, Equatable { case personne, ia }

public struct MessageConversation: Sendable, Equatable {
    public var role: RoleMessage
    public var texte: String
    /// Les pièces jointes : SEULEMENT dans le dernier message, celui de la personne (contrat-ia-demo.md §10 ; joindre-camera-plan.md §2).
    public var pieces: [PieceDeMessage]
    public init(role: RoleMessage, texte: String, pieces: [PieceDeMessage] = []) { self.role = role; self.texte = texte; self.pieces = pieces }
}

/// La langue de la réponse.
public enum LangueConversation: String, Sendable, Equatable, CaseIterable { case fr, en, ar }

/// Pourquoi une demande n'est jamais partie : elle est refusée AVANT l'envoi.
public enum DefautDemande: Error, Equatable, Sendable {
    case aucunMessage
    case tropDeMessages
    case messageVide(index: Int)
    case messageTropLong(index: Int)
    case dernierMessageNonPersonne
    case identifiantInvalide
    case corpsTropGros
    /// Une pièce ailleurs que dans le dernier message.
    case piecesHorsDuDernierMessage
    /// Plus de 5 pièces, plus d'une image en ligne, ou les deux formes mêlées.
    case tropDePieces
    /// Un identifiant de pièce vide, trop long, avec un caractère de contrôle, ou en double ; une image en ligne qui n'est ni JPEG ni PNG.
    case pieceInvalide
    /// Une image en ligne de plus de 1,5 Mio, ou vide.
    case pieceTropGrande
}

/// Ce qu'on demande : la langue, l'identifiant de la conversation (UUID v4 en minuscules), et les messages (l'appli renvoie TOUT à chaque tour :
/// le service ne garde rien). Les bornes sont celles du contrat : 20 messages de 2 000 caractères, 32 Kio de corps.
public struct DemandeConversation: Sendable, Equatable {
    public static let messagesMax = 20
    public static let caracteresMax = 2_000
    public static let octetsMax = 32 * 1_024
    /// Les pièces (contrat-ia-demo.md §10 ; joindre-camera-plan.md §2) : 5 au plus, une seule image en ligne (la démo), 2 Mio de corps avec elle,
    /// 1,5 Mio pour l'image décodée, et des identifiants de 128 signes au plus.
    public static let piecesMax = 5
    public static let piecesEnLigneMax = 1
    public static let octetsMaxAvecPiece = 2 * 1_048_576
    public static let octetsPieceEnLigneMax = 1_572_864
    public static let identifiantPieceMax = 128

    public let langue: LangueConversation
    public let conversationId: String
    public let messages: [MessageConversation]

    public init(langue: LangueConversation, conversationId: String, messages: [MessageConversation]) throws {
        guard !messages.isEmpty else { throw DefautDemande.aucunMessage }
        guard messages.count <= Self.messagesMax else { throw DefautDemande.tropDeMessages }
        for (i, m) in messages.enumerated() {
            // avec une pièce, le texte peut être vide (la démo, §10 ; le chemin « personne », session 3) ; sans pièce ni texte, jamais
            if m.pieces.isEmpty {
                guard !m.texte.isEmpty else { throw DefautDemande.messageVide(index: i) }
            }
            guard m.pieces.isEmpty || i == messages.count - 1 else { throw DefautDemande.piecesHorsDuDernierMessage }
            // les « caractères » du contrat sont ceux de JavaScript (unités UTF-16) : on compte comme lui, au plus strict.
            guard m.texte.utf16.count <= Self.caracteresMax else { throw DefautDemande.messageTropLong(index: i) }
        }
        guard messages.last?.role == .personne else { throw DefautDemande.dernierMessageNonPersonne }
        guard Self.estUnUuidQuatre(conversationId) else { throw DefautDemande.identifiantInvalide }
        try Self.verifierLesPieces(messages.last?.pieces ?? [])
        self.langue = langue; self.conversationId = conversationId; self.messages = messages
        if messages.last?.pieces.contains(where: \.estEnLigne) == true {
            guard corps.count <= Self.octetsMaxAvecPiece else { throw DefautDemande.corpsTropGros }
        } else {
            guard corps.count <= Self.octetsMax else { throw DefautDemande.corpsTropGros }
        }
    }

    /// Les pièces du dernier message : 5 au plus ; une image en ligne au plus, jamais mêlée à des identifiants ; des identifiants valides et sans doublon ;
    /// une image en ligne JPEG ou PNG, de 1,5 Mio au plus.
    static func verifierLesPieces(_ pieces: [PieceDeMessage]) throws {
        guard pieces.count <= piecesMax else { throw DefautDemande.tropDePieces }
        let enLigne = pieces.filter(\.estEnLigne).count
        guard enLigne == 0 || (enLigne <= piecesEnLigneMax && enLigne == pieces.count) else { throw DefautDemande.tropDePieces }
        var vus = Set<String>()
        for p in pieces {
            switch p {
            case .reference(let id):
                guard identifiantDePieceValide(id), vus.insert(id).inserted else { throw DefautDemande.pieceInvalide }
            case .enLigne(let type, let donnees):
                guard type == .jpeg || type == .png else { throw DefautDemande.pieceInvalide }
                guard !donnees.isEmpty, donnees.count <= octetsPieceEnLigneMax else { throw DefautDemande.pieceTropGrande }
            }
        }
    }

    /// Un identifiant de pièce rendu par l'ordinateur : de l'ASCII imprimable, sans espace, guillemet ni barre oblique inverse, 128 signes au plus.
    public static func identifiantDePieceValide(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= identifiantPieceMax
            && id.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value < 0x7F && $0 != "\"" && $0 != "\\" }
    }

    /// Un identifiant neuf pour une nouvelle conversation (UUID v4, minuscules).
    public static func identifiantNeuf() -> String { UUID().uuidString.lowercased() }

    static func estUnUuidQuatre(_ s: String) -> Bool {
        let c = Array(s.utf8)
        guard c.count == 36 else { return false }
        for (i, o) in c.enumerated() {
            switch i {
            case 8, 13, 18, 23: if o != 0x2D { return false }
            case 14: if o != 0x34 { return false }                                              // version 4
            case 19: if ![0x38, 0x39, 0x61, 0x62].contains(o) { return false }                  // variante : 8, 9, a, b
            default: if !((o >= 0x30 && o <= 0x39) || (o >= 0x61 && o <= 0x66)) { return false } // hexadécimal MINUSCULE
            }
        }
        return true
    }

    /// Le corps JSON, dans l'ordre du contrat (langue, conversation_id, messages), en UTF-8 : ce sont CES octets qui sont signés.
    public var corps: Data {
        func j(_ t: String) -> String {
            let d = (try? JSONSerialization.data(withJSONObject: t, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data("\"\"".utf8)
            return String(decoding: d, as: UTF8.self)
        }
        let liste = messages.map { "{\"role\":\(j($0.role.rawValue)),\"texte\":\(j($0.texte))\(Self.champDesPieces($0.pieces, j))}" }.joined(separator: ",")
        return Data("{\"langue\":\(j(langue.rawValue)),\"conversation_id\":\(j(conversationId)),\"messages\":[\(liste)]}".utf8)
    }
}

extension DemandeConversation {
    /// `,"pieces":[…]` après le texte, seulement s'il y a des pièces (sans pièce, le corps reste octet pour octet celui des vecteurs) : un identifiant est une
    /// chaîne ; une image en ligne est `{"type", "donnees_base64"}`, en base64 STRICT (alphabet standard, avec le remplissage, sans retour à la ligne).
    static func champDesPieces(_ pieces: [PieceDeMessage], _ j: (String) -> String) -> String {
        guard !pieces.isEmpty else { return "" }
        let liste = pieces.map { p -> String in
            switch p {
            case .reference(let id): return j(id)
            case .enLigne(let type, let d): return "{\"type\":\(j(type.rawValue)),\"donnees_base64\":\"\(d.base64EncodedString())\"}"
            }
        }
        return ",\"pieces\":[\(liste.joined(separator: ","))]"
    }
}

/// Pourquoi la réponse s'est arrêtée quand elle est complète.
public enum ArretReponse: Sendable, Equatable { case fini, longueur }

public enum CodeErreurReponse: Sendable, Equatable {
    case indisponible
    /// Le flux n'a pas la forme du contrat (champ manquant, index qui saute, identifiant qui change…) : la réponse est abandonnée.
    case protocole
    /// Un code que cette version ne connaît pas, gardé tel quel.
    case autre(String)
}

/// COMMENT une réponse s'est terminée : toujours UNE seule issue, et c'est toujours le dernier élément du flux.
public enum IssueConversation: Sendable, Equatable {
    case complete(ArretReponse)
    /// Le flux s'est fermé (ou le réseau est tombé) sans fin, sans quota et sans erreur : on garde ce qui est reçu, JAMAIS de relance seule.
    case interrompue
    case quota(reessayerApres: Int?)
    case erreur(CodeErreurReponse, reessayer: Bool, reessayerApres: Int?)
    /// Le filtre de sortie du service a retenu la réponse.
    case reponseRetenue
}

/// Ce que le client rend, dans l'ordre : l'identifiant de la réponse (une fois), ses morceaux de texte, puis l'issue.
public enum ElementDeReponse: Sendable, Equatable {
    case identifiant(String)
    case texte(String)
    case issue(IssueConversation)
}

/// Pourquoi la conversation n'a même pas commencé (avant le flux).
public enum ErreurConversation: Error, Equatable, Sendable {
    case nonRelie
    case nonAutorise
    case demandeRefusee
    case appareilRevoque
    case liaisonNonConfirmee
    case refuse(code: String?)
    /// Ce compte n'a pas de conversation (404).
    case nonOuverte
    case conversationTropLongue
    case formatRefuse
    case tropDEssais(attendreSecondes: Int?)
    case quotaAtteint(attendreSecondes: Int?)
    case indisponible(attendreSecondes: Int?)
    case reseau(ErreurReseau)
    case reponseInattendue(statut: Int)
    /// Le texte contient ce que la démonstration n'envoie pas (adresse e-mail, numéro, IBAN, position) : RIEN n'est parti.
    case refuseeAvantEnvoi(motifs: [MotifRefus])
    /// Aucun filtre n'est ouvert pour cette stratégie : RIEN n'est parti (échec fermé).
    case filtreFerme
    /// Ce client n'a pas de route de signalement.
    case signalementNonPrisEnCharge
    /// La montre ne joint pas son iPhone, ou l'iPhone n'a pas son pont ouvert (Fitra fermé, ordinateur non relié) : « Ouvre Fitra sur ton iPhone ».
    case iPhoneNonPret
    /// Une pièce jointe n'est pas partie : RIEN n'est parti dans la conversation.
    case piece(ErreurPiece)
}

/// Le client abstrait : il ouvre une conversation et rend le flux de la réponse. Il ne suppose rien de ce qu'il y a derrière.
public protocol ClientConversation: Sendable {
    /// Ouvre la réponse. Lève `ErreurConversation` si elle n'a pas pu s'ouvrir (la demande n'est alors pas traitée) ; sinon, le flux rendu ne lève
    /// jamais : il finit TOUJOURS par exactement UNE issue.
    func converser(_ demande: DemandeConversation) async throws -> AsyncStream<ElementDeReponse>
    /// Ce que ce client sait joindre, choisi par sa STRATÉGIE (`EnvoiDePieces.pour`) ; par défaut, rien.
    var pieces: EnvoiDePieces { get }
}

extension ClientConversation {
    public var pieces: EnvoiDePieces { .aucun }
}
