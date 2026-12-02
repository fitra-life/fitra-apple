import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if !os(watchOS)
import AVFoundation
#endif

// La PRÉPARATION des pièces, sur l'appareil, avant tout envoi :
// - une PHOTO est réduite (2 048 px de côté au plus pour le chemin « personne », 1 536 pour la démo), l'orientation appliquée aux pixels, puis RÉÉCRITE
//   en JPEG ; le HEIC (et tout ce qu'ImageIO sait lire) devient du JPEG. Ses couleurs passent d'abord en sRGB. Ensuite, les segments du JPEG sont relus
//   un par un : tout ce qui peut porter des métadonnées (APP1 à APP15, dont l'EXIF, la position GPS, le XMP, le MPF et, depuis la 1.1, le profil de
//   couleur ICC ; les commentaires) est RETIRÉ. On ne dépend donc pas de ce qu'ImageIO choisit d'écrire.
// - une VIDÉO (MP4 ou QuickTime, 50 Mo au plus) est copiée SANS TRANSCODAGE (export « passthrough »), sans sa position (le filtre « partage »
//   d'AVFoundation : PROUVÉ en passthrough, MOV et MP4) ; la copie est relue : s'il y reste une position, elle est effacée et rien ne part
//   (échec fermé). NB, prouvé le même jour : remplacer soi-même les métadonnées de l'export (`metadata` sans les positions) ne suffit PAS en
//   passthrough ; ce n'est donc pas une protection, et ce n'est pas fait.
// Les fichiers préparés vivent dans le dossier temporaire de l'appli (hors sauvegarde, protégés) et sont effacés dès que la pièce part ou est retirée.
// La montre n'a pas de pièces jointes : rien de vidéo n'y est compilé.

/// Le dossier des pièces préparées : `tmp/fitra-pieces`, 0700, hors sauvegarde ; sur l'iPhone, protégé tant que l'appareil est verrouillé (sauf un fichier
/// déjà ouvert, pour qu'un envoi commencé finisse).
public struct DossierDesPieces: Sendable {
    public let url: URL

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: url.path)
        #endif
        var valeurs = URLResourceValues()
        valeurs.isExcludedFromBackup = true
        var u = url
        try u.setResourceValues(valeurs)
        self.url = url
    }

    public static func parDefaut() throws -> DossierDesPieces {
        try DossierDesPieces(url: FileManager.default.temporaryDirectory.appendingPathComponent("fitra-pieces", isDirectory: true))
    }

    /// Un nom neuf dans ce dossier (jamais le nom de la personne : il ne sert que dans `Content-Disposition`).
    public func fichierNeuf(_ ext: String) -> URL { url.appendingPathComponent("\(UUID().uuidString.lowercased()).\(ext)") }

    /// Ce fichier est-il À NOUS (dans ce dossier) ? On n'efface jamais un fichier de la personne.
    public func contient(_ fichier: URL) -> Bool {
        fichier.isFileURL && fichier.resolvingSymlinksInPath().deletingLastPathComponent().path == url.resolvingSymlinksInPath().path
    }

    public func effacer(_ fichier: URL) {
        guard contient(fichier) else { return }
        try? FileManager.default.removeItem(at: fichier)
    }

    /// Tout le contenu part (le dossier reste) : à la fermeture de la conversation, et au lancement de l'appli (ce qu'un arrêt brutal aurait laissé).
    public func vider() {
        for u in (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) }
    }
}

/// Ce que la personne a choisi, avant la préparation.
public enum SourceDePiece: Sendable {
    /// Un fichier (Fichiers, ou une copie de ce que la galerie a rendu).
    case fichier(URL)
    /// Des octets (la photo de l'appareil photo).
    case donnees(Data)
}

public enum PreparationPieces {
    /// Au-delà, une image n'est même pas ouverte (une photo RAW fait 25 à 75 Mo).
    public static let octetsMaxImageSource = 100_000_000
    /// Le côté de l'aperçu, en pixels.
    public static let coteApercu = 256

    /// Prépare ce que la personne a choisi, d'après ce que la conversation sait joindre. Lève `ErreurPiece`.
    public static func preparer(_ source: SourceDePiece, nom: String, capacites: CapacitesPieces, dossier: DossierDesPieces) async throws -> PieceJointe {
        guard !capacites.aucunePiece else { throw ErreurPiece.indisponible }
        let debut: Data
        switch source {
        case .donnees(let d): debut = d.prefix(16)
        case .fichier(let u): debut = Self.premiersOctets(u)
        }
        if let t = TypePiece.reconnaitre(debut), t.estUneVideo {
            guard capacites.videos else { throw ErreurPiece.videoIndisponible }
            guard case .fichier(let u) = source else { throw ErreurPiece.typeRefuse }
            #if os(watchOS)
            throw ErreurPiece.indisponible
            #else
            return try await PreparationVideo.preparer(u, nom: nom, octetsMax: capacites.octetsMaxVideo, dossier: dossier)
            #endif
        }
        guard capacites.images else { throw ErreurPiece.indisponible }
        let image: CGImageSource
        switch source {
        case .donnees(let d):
            guard d.count <= octetsMaxImageSource else { throw ErreurPiece.tropGrande }
            guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw ErreurPiece.typeRefuse }
            image = s
        case .fichier(let u):
            guard let taille = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw ErreurPiece.illisible }
            guard taille <= octetsMaxImageSource else { throw ErreurPiece.tropGrande }
            guard let s = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw ErreurPiece.typeRefuse }
            image = s
        }
        guard CGImageSourceGetCount(image) >= 1, CGImageSourceGetType(image) != nil else { throw ErreurPiece.typeRefuse }
        let photo = try PreparationPhoto.jpeg(depuis: image, coteMax: capacites.coteMaxPhoto, qualite: capacites.qualitePhoto, octetsMax: capacites.octetsMaxPhoto)
        let apercu = try? PreparationPhoto.apercu(photo.donnees)
        let fichier = dossier.fichierNeuf(TypePiece.jpeg.extensionDeFichier)
        do { try photo.donnees.write(to: fichier, options: [.atomic]) } catch { throw ErreurPiece.illisible }
        let base = (NomDePiece.nettoyer(nom) as NSString).deletingPathExtension
        return PieceJointe(type: .jpeg, fichier: fichier, taille: photo.donnees.count, sha256: Empreinte.hex(photo.donnees),
                           nom: "\(base.isEmpty ? NomDePiece.parDefaut : base).jpg", apercu: apercu)
    }

    static func premiersOctets(_ u: URL) -> Data {
        guard let h = try? FileHandle(forReadingFrom: u) else { return Data() }
        defer { try? h.close() }
        return (try? h.read(upToCount: 16)) ?? Data()
    }
}

/// Les photos : réduites, orientées, réécrites en JPEG, puis débarrassées de tout segment de métadonnées.
public enum PreparationPhoto {
    public struct Photo: Sendable, Equatable {
        public let donnees: Data
        public let largeur: Int
        public let hauteur: Int
    }

    /// La qualité ne descend jamais sous ce seuil ; ensuite, c'est le côté qui baisse (par quarts), jusqu'à 512 px.
    static let qualiteMin = 0.5
    static let coteMin = 512

    /// La photo réduite à `coteMax` (jamais agrandie), en JPEG SANS métadonnée, de `octetsMax` octets au plus (la qualité puis le côté baissent).
    public static func jpeg(depuis source: CGImageSource, coteMax: Int, qualite: Double, octetsMax: Int) throws -> Photo {
        guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let l = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, l > 0, h > 0
        else { throw ErreurPiece.illisible }
        var cote = min(coteMax, max(l, h))
        while true {
            guard let image = vignette(source, cote: cote) else { throw ErreurPiece.illisible }
            var q = qualite
            while true {
                let d = try encoder(image, qualite: q)
                if d.count <= octetsMax { return Photo(donnees: d, largeur: image.width, hauteur: image.height) }
                if q - 0.1 < qualiteMin - 0.000_1 { break }
                q -= 0.1
            }
            guard cote > coteMin else { throw ErreurPiece.tropGrandePourLaDemo }
            cote = max(coteMin, cote * 3 / 4)
        }
    }

    /// Un aperçu de 256 px, sans métadonnée.
    public static func apercu(_ jpeg: Data) throws -> Data {
        guard let s = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = vignette(s, cote: PreparationPieces.coteApercu) else { throw ErreurPiece.illisible }
        return try encoder(image, qualite: 0.7)
    }

    /// L'image au plus grand côté `cote`, l'orientation APPLIQUÉE aux pixels (il n'y aura plus d'étiquette d'orientation), ses couleurs EN sRGB, sur fond
    /// blanc si elle était transparente (un JPEG n'a pas de transparence). Le JPEG part SANS profil de couleur (1.1), et un lecteur lit un JPEG sans profil
    /// en sRGB : une photo de l'iPhone (Display P3) gardée telle quelle aurait des couleurs fausses.
    static func vignette(_ source: CGImageSource, cote: Int) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: cote, kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let opaque = [CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        if opaque, image.bitsPerComponent == 8, image.colorSpace?.name == CGColorSpace.sRGB { return image }
        guard let espace = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: espace,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        if !opaque {
            c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))     // la conversion des couleurs vers le sRGB
        return c.makeImage()
    }

    /// Le JPEG, puis le nettoyage de ses segments.
    static func encoder(_ image: CGImage, qualite: Double) throws -> Data {
        let sortie = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(sortie, UTType.jpeg.identifier as CFString, 1, nil) else { throw ErreurPiece.illisible }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: qualite] as CFDictionary)
        guard CGImageDestinationFinalize(d), let propre = JpegSansMetadonnees.nettoyer(sortie as Data) else { throw ErreurPiece.illisible }
        return propre
    }
}

/// Le nettoyage d'un JPEG, segment par segment, jusqu'au début des données de l'image (SOS) : APP1 à APP15 (EXIF, GPS, XMP, IPTC, MPF, et depuis la 1.1
/// le profil de couleur APP2 « ICC_PROFILE ») et les commentaires sont RETIRÉS ; restent APP0 (JFIF) et ce qui décrit l'image (tables, dimensions). Les
/// couleurs sont déjà en sRGB (`PreparationPhoto.vignette`). Un JPEG mal formé : `nil`.
public enum JpegSansMetadonnees {

    public static func nettoyer(_ d: Data) -> Data? {
        let o = [UInt8](d)
        guard o.count >= 4, o[0] == 0xFF, o[1] == 0xD8 else { return nil }
        var sortie: [UInt8] = [0xFF, 0xD8]
        var i = 2
        while i < o.count {
            guard o[i] == 0xFF else { return nil }
            var j = i
            while j < o.count && o[j] == 0xFF { j += 1 }                      // octets de remplissage
            guard j < o.count else { return nil }
            let m = o[j]
            if m == 0xDA { sortie += [0xFF]; sortie += o[j...]; return Data(sortie) }   // SOS : le reste est l'image, telle quelle
            if m == 0xD9 { sortie += [0xFF, 0xD9]; return Data(sortie) }
            if (0xD0...0xD7).contains(m) || m == 0x01 { sortie += [0xFF, m]; i = j + 1; continue }
            guard j + 2 < o.count else { return nil }
            let longueur = Int(o[j + 1]) << 8 | Int(o[j + 2])
            guard longueur >= 2, j + longueur < o.count else { return nil }
            let garder: Bool
            switch m {
            case 0xE1...0xEF, 0xFE: garder = false
            default: garder = true
            }
            if garder { sortie += [0xFF]; sortie += o[j...(j + longueur)] }
            i = j + longueur + 1
        }
        return nil
    }

    /// Les marqueurs des segments avant SOS (pour les tests et les vérifications).
    public static func marqueurs(_ d: Data) -> [UInt8] {
        let o = [UInt8](d)
        guard o.count >= 4, o[0] == 0xFF, o[1] == 0xD8 else { return [] }
        var r: [UInt8] = []
        var i = 2
        while i + 3 < o.count, o[i] == 0xFF {
            let m = o[i + 1]
            r.append(m)
            if m == 0xDA || m == 0xD9 { break }
            i += 2 + (Int(o[i + 2]) << 8 | Int(o[i + 3]))
        }
        return r
    }
}

#if !os(watchOS)
/// Les vidéos : copiées sans transcodage et sans leur position.
public enum PreparationVideo {
    /// Les identifiants de métadonnées qui portent une position (QuickTime, données utilisateur, ID3, « commun »).
    static let positions: Set<AVMetadataIdentifier> = [.quickTimeMetadataLocationISO6709, .quickTimeUserDataLocationISO6709, .commonIdentifierLocation,
                                                       .quickTimeMetadataLocationName, .quickTimeMetadataLocationBody, .quickTimeMetadataLocationNote,
                                                       .quickTimeMetadataLocationRole, .quickTimeMetadataLocationDate, .quickTimeMetadataDirectionFacing,
                                                       .quickTimeMetadataDirectionMotion]

    static func estUnePosition(_ item: AVMetadataItem) -> Bool {
        if let id = item.identifier, positions.contains(id) { return true }
        if item.commonKey == .commonKeyLocation { return true }
        let id = item.identifier?.rawValue.lowercased() ?? ""
        return id.contains("location") || id.contains("iso6709") || id.contains("%a9xyz") || id.contains("©xyz")
    }

    /// La vidéo, copiée dans `dossier` SANS sa position et sans transcodage. Refusée sans rien copier si elle dépasse `octetsMax` ou n'est pas une
    /// vidéo MP4 ou QuickTime. Échec fermé : une copie où il reste une position est effacée.
    public static func preparer(_ source: URL, nom: String, octetsMax: Int, dossier: DossierDesPieces) async throws -> PieceJointe {
        try await preparer(source, nom: nom, octetsMax: octetsMax, dossier: dossier, filtreDuSysteme: true)
    }

    /// Le filtre se coupe dans les essais : sans lui, la position reste, et la relecture refuse la copie (échec fermé).
    static func preparer(_ source: URL, nom: String, octetsMax: Int, dossier: DossierDesPieces, filtreDuSysteme: Bool) async throws -> PieceJointe {
        guard let taille = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw ErreurPiece.illisible }
        guard taille <= octetsMax else { throw ErreurPiece.tropGrande }
        guard let type = TypePiece.reconnaitre(PreparationPieces.premiersOctets(source)), type.estUneVideo else { throw ErreurPiece.typeRefuse }
        let sortie = dossier.fichierNeuf(type.extensionDeFichier)
        do {
            try await exporterSansPosition(source, vers: sortie, type: type, filtreDuSysteme: filtreDuSysteme)
            guard let tailleSortie = try? sortie.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw ErreurPiece.illisible }
            guard tailleSortie <= octetsMax else { throw ErreurPiece.tropGrande }
            guard TypePiece.reconnaitre(PreparationPieces.premiersOctets(sortie)) == type else { throw ErreurPiece.illisible }
            guard try await !contientUnePosition(sortie) else { throw ErreurPiece.illisible }
            let apercu = await apercu(sortie)
            let base = (NomDePiece.nettoyer(nom) as NSString).deletingPathExtension
            return try PieceJointe.depuis(fichier: sortie, type: type, nom: "\(base.isEmpty ? NomDePiece.parDefaut : base).\(type.extensionDeFichier)", apercu: apercu)
        } catch {
            dossier.effacer(sortie)
            throw (error as? ErreurPiece) ?? ErreurPiece.illisible
        }
    }

    /// L'export « passthrough » (les images et le son sont copiés tels quels), avec le filtre « partage » d'AVFoundation, qui retire la position.
    static func exporterSansPosition(_ source: URL, vers sortie: URL, type: TypePiece, filtreDuSysteme: Bool = true) async throws {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { throw ErreurPiece.illisible }
        let format: AVFileType = type == .quicktime ? .mov : .mp4
        if filtreDuSysteme { session.metadataItemFilter = .forSharing() }
        session.shouldOptimizeForNetworkUse = false
        let boite = BoiteExport(session)
        if #available(iOS 18, macOS 15, *) {
            do { try await boite.session.export(to: sortie, as: format) } catch { throw ErreurPiece.illisible }
        } else {
            boite.session.outputURL = sortie
            boite.session.outputFileType = format
            await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in boite.session.exportAsynchronously { k.resume() } }
            guard boite.session.status == .completed else { throw ErreurPiece.illisible }
        }
    }

    /// Reste-t-il une position, dans les métadonnées du fichier ou de ses pistes ?
    public static func contientUnePosition(_ u: URL) async throws -> Bool {
        let asset = AVURLAsset(url: u)
        var items = (try? await asset.load(.metadata)) ?? []
        for format in (try? await asset.load(.availableMetadataFormats)) ?? [] { items += (try? await asset.loadMetadata(for: format)) ?? [] }
        for piste in (try? await asset.load(.tracks)) ?? [] { items += (try? await piste.load(.metadata)) ?? [] }
        return items.contains(where: estUnePosition)
    }

    /// La première image, en aperçu de 256 px sans métadonnée ; `nil` si elle ne se lit pas.
    static func apercu(_ u: URL) async -> Data? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: PreparationPieces.coteApercu, height: PreparationPieces.coteApercu)
        guard let image = try? await g.image(at: .zero).image else { return nil }
        return try? PreparationPhoto.encoder(image, qualite: 0.7)
    }
}

/// L'export d'AVFoundation n'est pas `Sendable` : il ne quitte jamais cette fonction.
private final class BoiteExport: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ s: AVAssetExportSession) { session = s }
}
#endif
