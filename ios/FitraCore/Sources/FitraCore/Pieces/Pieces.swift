import CryptoKit
import Foundation

// Les PIÈCES JOINTES de la conversation (décision du propriétaire : dans la v1 soumise). Deux formes, choisies par la STRATÉGIE de transport, jamais
// par l'adresse :
// - le chemin « personne » (joindre-camera-plan.md §2, forme de la session 3) : chaque fichier part d'abord par `POST /v1/ia/fichiers` (corps BRUT,
//   en flux), la réponse donne un `id`, puis `pieces: [id, …]` (5 au plus) dans le DERNIER message de la personne ;
// - la démo de revue (contrat-ia-demo.md §10) : UNE image, en base64, DANS le dernier message ; pas de vidéo ;
// - tout le reste (hébergé, tiers) : aucune pièce.
// La montre n'a pas de pièces jointes.

/// Les types qu'une pièce peut avoir en partant (les plafonds de la session 3). Les photos partent toujours en JPEG (réduites, sans métadonnées).
public enum TypePiece: String, Sendable, Equatable, CaseIterable {
    case jpeg = "image/jpeg", png = "image/png", heic = "image/heic", webp = "image/webp", mp4 = "video/mp4", quicktime = "video/quicktime"

    public var estUneVideo: Bool { self == .mp4 || self == .quicktime }

    public var extensionDeFichier: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        case .heic: "heic"
        case .webp: "webp"
        case .mp4: "mp4"
        case .quicktime: "mov"
        }
    }

    /// Reconnaît le type par les PREMIERS OCTETS (comme le serveur), jamais par le nom ni l'extension. `nil` : ce n'est aucun des six.
    public static func reconnaitre(_ debut: Data) -> TypePiece? {
        let o = [UInt8](debut.prefix(16))
        func ascii(_ a: Int, _ b: Int) -> String { a < o.count && b <= o.count ? String(decoding: o[a..<b], as: UTF8.self) : "" }
        if o.count >= 3, o[0] == 0xFF, o[1] == 0xD8, o[2] == 0xFF { return .jpeg }
        if o.count >= 8, o[0..<8].elementsEqual([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if o.count >= 12, ascii(0, 4) == "RIFF", ascii(8, 12) == "WEBP" { return .webp }
        guard o.count >= 12 else { return nil }
        let boite = ascii(4, 8)
        if boite == "ftyp" {
            let marque = ascii(8, 12)
            if marque == "qt  " { return .quicktime }
            if Self.marquesHeif.contains(marque) { return .heic }
            if Self.marquesAudioOuImage.contains(marque) { return nil }
            return .mp4
        }
        // un vieux QuickTime commence directement par ses atomes, sans « ftyp »
        if ["moov", "mdat", "wide", "free", "skip", "pnot"].contains(boite) { return .quicktime }
        return nil
    }

    static let marquesHeif: Set<String> = ["heic", "heix", "heim", "heis", "hevc", "hevx", "mif1", "msf1"]
    /// Des fichiers ISO qui ne sont pas des vidéos : du son seul (M4A, livres audio) ou des images (AVIF).
    static let marquesAudioOuImage: Set<String> = ["M4A ", "M4B ", "M4P ", "avif", "avis"]
}

/// Une pièce, telle qu'elle part DANS le dernier message de la personne.
public enum PieceDeMessage: Sendable, Equatable {
    /// Le chemin « personne » : l'identifiant rendu par `POST /v1/ia/fichiers` (le fichier est déjà sur l'ordinateur de la personne).
    case reference(String)
    /// La démo : l'image elle-même, en base64 dans le message (contrat-ia-demo.md §10).
    case enLigne(type: TypePiece, donnees: Data)

    public var estEnLigne: Bool { if case .enLigne = self { true } else { false } }
}

/// Pourquoi une pièce ne part pas. Chaque cas a sa phrase (`TextesPieces.erreur`) : jamais un bouton qui échoue en silence.
public enum ErreurPiece: Error, Equatable, Sendable {
    /// Cette conversation ne prend pas de pièces.
    case indisponible
    /// Ce n'est ni une image lisible ni une vidéo MP4 ou QuickTime (ou l'ordinateur a refusé le type : 415).
    case typeRefuse
    /// La démo ne prend pas de vidéo.
    case videoIndisponible
    /// Plus de 50 Mo, soit 52 428 800 octets (ou 413 `fichier_trop_lourd` de l'ordinateur).
    case tropGrande
    /// La démo : une image qui ne tient pas dans sa limite, même réduite (ou 413 `piece_trop_grande`).
    case tropGrandePourLaDemo
    /// L'ordinateur refuse : trop de pièces envoyées aujourd'hui par cet appareil (429). Pas de réessai.
    case limiteDuJour
    /// Plus de pièces qu'un message n'en prend (5 ; 1 dans la démo).
    case tropDePieces
    /// Le fichier ne se lit pas (image abîmée, fichier disparu).
    case illisible
    /// L'ordinateur n'a pas reçu le même fichier (empreinte, taille ou type différents) : rien n'est envoyé dans la conversation.
    case alteree
    /// La route des fichiers a refusé la demande (400), avec son code.
    case refusee(code: String?)
    /// L'ordinateur ne connaît pas encore la route des fichiers (404) : son logiciel Fitra est plus ancien.
    case routeAbsente
    /// L'ordinateur ne connaît pas (ou plus) la pièce (400 `piece_inconnue` : inconnue, expirée après 24 h, ou d'un autre appareil), même après un renvoi.
    case expiree

    /// Le code court (pour le lien avec la montre et les journaux d'essai : jamais un nom de fichier).
    public var code: String {
        switch self {
        case .indisponible: "indisponible"
        case .typeRefuse: "type_refuse"
        case .videoIndisponible: "video_indisponible"
        case .tropGrande: "trop_grande"
        case .tropGrandePourLaDemo: "trop_grande_demo"
        case .limiteDuJour: "limite_du_jour"
        case .tropDePieces: "trop_de_pieces"
        case .illisible: "illisible"
        case .alteree: "alteree"
        case .refusee(let c): "refusee=\(c ?? "-")"
        case .routeAbsente: "route_absente"
        case .expiree: "expiree"
        }
    }
}

/// Une pièce PRÉPARÉE sur l'appareil, prête à partir : un fichier à nous (dossier temporaire de l'appli), sa taille et son empreinte. Les photos sont déjà
/// réduites et réécrites en JPEG sans métadonnées, les vidéos déjà débarrassées de leur position (`PreparationPieces`).
public struct PieceJointe: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let type: TypePiece
    public let fichier: URL
    public let taille: Int
    /// SHA-256 du fichier, en hexadécimal minuscule.
    public let sha256: String
    /// Le nom donné à l'ordinateur (déjà nettoyé : jamais un chemin).
    public let nom: String
    /// Une petite image pour l'aperçu (JPEG sans métadonnées) ; `nil` pour une vidéo.
    public let apercu: Data?

    public init(id: UUID = UUID(), type: TypePiece, fichier: URL, taille: Int, sha256: String, nom: String, apercu: Data? = nil) {
        self.id = id; self.type = type; self.fichier = fichier; self.taille = taille; self.sha256 = sha256
        self.nom = NomDePiece.nettoyer(nom); self.apercu = apercu
    }

    /// Une pièce d'après un fichier déjà préparé : la taille et l'empreinte sont LUES sur le disque.
    public static func depuis(fichier: URL, type: TypePiece, nom: String, apercu: Data? = nil) throws -> PieceJointe {
        let (taille, empreinte) = try Empreinte.duFichier(fichier)
        return PieceJointe(type: type, fichier: fichier, taille: taille, sha256: empreinte, nom: nom, apercu: apercu)
    }
}

/// Le SHA-256 d'un fichier, lu par morceaux (une vidéo de 50 Mo n'entre jamais en mémoire d'un coup).
public enum Empreinte {
    public static let morceau = 1_048_576

    public static func hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    /// La taille et l'empreinte du fichier. Lève `ErreurPiece.illisible` s'il ne s'ouvre pas.
    public static func duFichier(_ url: URL) throws -> (taille: Int, sha256: String) {
        guard let h = try? FileHandle(forReadingFrom: url) else { throw ErreurPiece.illisible }
        defer { try? h.close() }
        var calcul = SHA256()
        var taille = 0
        while true {
            let d: Data
            do { d = try h.read(upToCount: morceau) ?? Data() } catch { throw ErreurPiece.illisible }
            if d.isEmpty { break }
            taille += d.count
            calcul.update(data: d)
        }
        return (taille, calcul.finalize().map { String(format: "%02x", $0) }.joined())
    }
}

/// Le nom d'une pièce : le dernier élément d'un chemin, sans caractère de contrôle, 100 caractères au plus ; vide, il devient « piece ».
public enum NomDePiece {
    public static let caracteresMax = 100
    public static let parDefaut = "piece"

    public static func nettoyer(_ nom: String) -> String {
        let dernier = nom.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let propre = String(String.UnicodeScalarView(dernier.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0 != "\u{FFFD}" }))
            .trimmingCharacters(in: .whitespaces)
        let court = String(String.UnicodeScalarView(propre.unicodeScalars.prefix(caracteresMax)))
        return (court.isEmpty || court == "." || court == "..") ? parDefaut : court
    }
}

/// Ce qu'une conversation sait joindre. Les valeurs viennent des contrats : la démo (§10 de contrat-ia-demo.md, avec la marge du corps de 2 Mio),
/// le chemin « personne » (joindre-camera-plan.md §2).
public struct CapacitesPieces: Sendable, Equatable {
    public let images: Bool
    public let videos: Bool
    /// Combien de pièces un message peut porter.
    public let parMessage: Int
    /// Le plus grand côté d'une photo, en pixels.
    public let coteMaxPhoto: Int
    /// La qualité du JPEG (0 à 1).
    public let qualitePhoto: Double
    /// La taille maximale d'une photo préparée, en octets.
    public let octetsMaxPhoto: Int
    /// La taille maximale d'une vidéo, en octets (0 : pas de vidéo).
    public let octetsMaxVideo: Int
    /// Une phrase avant la première image (la démo : l'image part chez Infomaniak, et le refus de la démo ne lit pas les images).
    public let avisAvantLaPremiereImage: Bool

    /// 50 Mo par fichier : 52 428 800 octets, EXACTEMENT le plafond de l'ordinateur (session 3 : 50 Mo pile passent par le vrai pont, 50 Mo + 1 octet non).
    public static let cinquanteMo = 52_428_800

    public static let aucune = CapacitesPieces(images: false, videos: false, parMessage: 0, coteMaxPhoto: 0, qualitePhoto: 0, octetsMaxPhoto: 0,
                                               octetsMaxVideo: 0, avisAvantLaPremiereImage: false)
    /// La démo : une image par message, 1 536 px, qualité 0,8. 1 400 000 octets au plus : la démo accepte 1,5 Mio d'image décodée, mais le corps entier
    /// (base64, soit un tiers de plus que l'image, plus l'historique) ne doit pas dépasser 2 Mio.
    public static let demo = CapacitesPieces(images: true, videos: false, parMessage: 1, coteMaxPhoto: 1_536, qualitePhoto: 0.8, octetsMaxPhoto: 1_400_000,
                                             octetsMaxVideo: 0, avisAvantLaPremiereImage: true)
    /// Le chemin « personne » : 5 pièces, photos à 2 048 px, vidéos de 50 Mo au plus.
    public static let personne = CapacitesPieces(images: true, videos: true, parMessage: 5, coteMaxPhoto: 2_048, qualitePhoto: 0.85,
                                                 octetsMaxPhoto: cinquanteMo, octetsMaxVideo: cinquanteMo, avisAvantLaPremiereImage: false)

    public var aucunePiece: Bool { !images && !videos }
}

/// L'ENDROIT du choix des pièces : il dépend de la STRATÉGIE de transport, jamais d'une adresse (comme `PolitiqueDeFiltre`).
public enum PolitiqueDePieces {
    public static func capacites(pour strategie: StrategieDeTransport) -> CapacitesPieces {
        switch strategie {
        case .demo: return .demo
        case .personne: return .personne
        case .hebergeOuTiers: return .aucune
        }
    }
}

/// Comment une pièce préparée devient ce qui part dans le message.
public protocol ExpediteurDePieces: Sendable {
    /// Envoie (ou lit) la pièce et rend sa forme dans le message. Lève `ErreurConversation` : rien ne part alors dans la conversation.
    func expedier(_ piece: PieceJointe) async throws -> PieceDeMessage
}

/// La démo : l'image est relue sur le disque et mise DANS le message (aucun envoi à part). Pas de vidéo.
public struct ExpediteurEnLigne: ExpediteurDePieces {
    public init() {}

    public func expedier(_ piece: PieceJointe) async throws -> PieceDeMessage {
        guard !piece.type.estUneVideo else { throw ErreurConversation.piece(.videoIndisponible) }
        guard piece.type == .jpeg || piece.type == .png else { throw ErreurConversation.piece(.typeRefuse) }
        guard piece.taille <= DemandeConversation.octetsPieceEnLigneMax else { throw ErreurConversation.piece(.tropGrandePourLaDemo) }
        guard let d = try? Data(contentsOf: piece.fichier) else { throw ErreurConversation.piece(.illisible) }
        // le fichier préparé n'a pas bougé depuis (sinon, ce n'est plus ce que la personne a vu dans l'aperçu)
        guard d.count == piece.taille, Empreinte.hex(d) == piece.sha256 else { throw ErreurConversation.piece(.alteree) }
        return .enLigne(type: piece.type, donnees: d)
    }
}

/// Ce qu'un client de conversation sait joindre, et comment. Bâti par `EnvoiDePieces.pour(strategie:fichiers:)` SEULEMENT, donc d'après la stratégie.
public struct EnvoiDePieces: Sendable {
    public let capacites: CapacitesPieces
    let expediteur: (any ExpediteurDePieces)?

    public static let aucun = EnvoiDePieces(capacites: .aucune, expediteur: nil)

    /// La démo met l'image dans le message (le client des fichiers est ignoré) ; le chemin « personne » envoie par la route des fichiers, s'il en a une ;
    /// tout le reste n'a pas de pièces.
    static func pour(strategie: StrategieDeTransport?, fichiers: (any ExpediteurDePieces)?) -> EnvoiDePieces {
        switch strategie {
        case .demo: return EnvoiDePieces(capacites: PolitiqueDePieces.capacites(pour: .demo), expediteur: ExpediteurEnLigne())
        case .personne:
            guard let fichiers else { return .aucun }
            return EnvoiDePieces(capacites: PolitiqueDePieces.capacites(pour: .personne), expediteur: fichiers)
        case .hebergeOuTiers, nil: return .aucun
        }
    }

    /// Envoie une pièce ; sans expéditeur, rien ne part.
    public func expedier(_ piece: PieceJointe) async throws -> PieceDeMessage {
        guard let expediteur, !capacites.aucunePiece else { throw ErreurConversation.piece(.indisponible) }
        if piece.type.estUneVideo && !capacites.videos { throw ErreurConversation.piece(.videoIndisponible) }
        return try await expediteur.expedier(piece)
    }
}
