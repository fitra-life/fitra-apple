import Foundation

/// Les choix du bouton « Joindre » de l'écran de conversation. Ils viennent des capacités de la conversation, donc de sa STRATÉGIE. Un choix
/// grisé dit TOUJOURS pourquoi : jamais un bouton qui échoue en silence (règle 2.1).
public enum GenreDeChoix: String, Sendable, CaseIterable {
    /// La galerie : le sélecteur de photos du système (sans accès à toute la photothèque).
    case galerie
    /// L'appareil photo : des PHOTOS seulement (filmer demanderait le micro).
    case appareilPhoto
    /// Le sélecteur de documents, limité aux mêmes types.
    case fichiers
    /// Montré seulement là où les vidéos n'existent pas (la démo), grisé, avec sa phrase.
    case video
}

public struct ChoixDePiece: Identifiable, Equatable, Sendable {
    public let genre: GenreDeChoix
    public let actif: Bool
    /// Pourquoi il est grisé.
    public let note: String?
    public var id: String { genre.rawValue }
}

public enum MenuDesPieces {
    public static func choix(capacites c: CapacitesPieces, dejaJointes n: Int, appareilPhotoDisponible camera: Bool) -> [ChoixDePiece] {
        guard !c.aucunePiece else {
            return [GenreDeChoix.galerie, .appareilPhoto, .fichiers].map { ChoixDePiece(genre: $0, actif: false, note: TextesPieces.rienDansCetteConversation) }
        }
        let place = n < c.parMessage
        let plein = place ? nil : TextesPieces.plein(c.parMessage)
        var l = [ChoixDePiece(genre: .galerie, actif: place, note: plein),
                 ChoixDePiece(genre: .appareilPhoto, actif: place && c.images && camera, note: camera ? plein : TextesPieces.pasDAppareilPhoto),
                 ChoixDePiece(genre: .fichiers, actif: place, note: plein)]
        if !c.videos { l.append(ChoixDePiece(genre: .video, actif: false, note: TextesPieces.videoPasDansLaDemo)) }
        return l
    }

    /// Le bouton « Joindre » reste VISIBLE ; il est grisé quand la conversation ne prend aucune pièce, et cette phrase le dit sous la saisie.
    public static func phraseSousLeBouton(_ c: CapacitesPieces) -> String? { c.aucunePiece ? TextesPieces.rienDansCetteConversation : nil }

    /// Ce que la galerie et Fichiers proposent : des images, et des vidéos là où elles existent.
    public static func types(_ c: CapacitesPieces) -> [TypePiece] {
        var t: [TypePiece] = []
        if c.images { t += [.jpeg, .png, .heic, .webp] }
        if c.videos { t += [.mp4, .quicktime] }
        return t
    }

    /// Combien on peut encore en choisir.
    public static func reste(_ c: CapacitesPieces, dejaJointes n: Int) -> Int { max(0, c.parMessage - n) }
}

/// Ce dont le modèle de conversation a besoin pour les pièces, remplaçable dans les essais : le dossier, la préparation, l'heure.
public struct OutilsDePieces: Sendable {
    public var dossier: @Sendable () throws -> DossierDesPieces
    public var preparer: @Sendable (SourceDePiece, String, CapacitesPieces, DossierDesPieces) async throws -> PieceJointe
    public var maintenant: @Sendable () -> Date

    public init(dossier: @escaping @Sendable () throws -> DossierDesPieces,
                preparer: @escaping @Sendable (SourceDePiece, String, CapacitesPieces, DossierDesPieces) async throws -> PieceJointe,
                maintenant: @escaping @Sendable () -> Date) {
        self.dossier = dossier; self.preparer = preparer; self.maintenant = maintenant
    }

    public static let parDefaut = OutilsDePieces(dossier: { try DossierDesPieces.parDefaut() },
                                                 preparer: { try await PreparationPieces.preparer($0, nom: $1, capacites: $2, dossier: $3) },
                                                 maintenant: { Date() })
}
