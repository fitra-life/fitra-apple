#if DEBUG
import AVFoundation
import CoreVideo
import FitraCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Preuves des pièces jointes au simulateur, SANS piloter la fenêtre (le simulateur ne touche pas l'écran) : l'appli joint elle-même ce qu'elle a fabriqué.
/// Seulement en essai (Debug), lancé par l'essai du pont. Il ne confirme rien, ne donne aucun accord, ne délie rien.
///  - `-essai demo-image` : la démo avec UNE photo fabriquée ici AVEC une position GPS. L'appareil doit être déjà relié, et l'accord déjà donné
///    (lancer `-essai demo` d'abord). Il dit ce que la photo préparée garde (jamais de position), puis la réponse de l'IA de démo.
///  - `-essai pont-pieces -qr <texte du code>` : le chemin « personne » par le VRAI pont, avec une photo (position GPS), une vidéo (position ISO 6709) et
///    un fichier PNG au nom arabe, SANS texte ; puis un second tour, où les pièces deviennent leur phrase.
enum EssaiPieces {
    /// `fabriquerPont` vient de l'essai du pont : seul le fichier du vrai pont connaît le framework réseau.
    static func siDemande(fabriquerPont: @escaping @Sendable () -> any PontReseau) {
        switch ArgumentsEssai.argument("-essai") {
        case "demo-image": Task { @MainActor in await demoImage(); exit(0) }
        case "pont-pieces":
            guard let qr = ArgumentsEssai.argument("-qr") else { dire("erreur -qr absent"); exit(0) }
            Task { @MainActor in await pontPieces(qr: qr, pont: fabriquerPont()); exit(0) }
        default: return
        }
    }

    private static func dire(_ ligne: String) { FileHandle.standardError.write(Data("FITRA_ESSAI_PIECES \(ligne)\n".utf8)) }

    private static func millisecondes(depuis debut: ContinuousClock.Instant) -> Int {
        let d = debut.duration(to: .now).components
        return Int(d.seconds) * 1_000 + Int(d.attoseconds / 1_000_000_000_000_000)
    }

    // MARK: - la démo avec une image

    @MainActor private static func demoImage() async {
        let connexion = Services.modeleConnexion(plateforme: "ios", nom: "iPhone")
        await connexion.ouvrir()
        guard case .reliee = connexion.ecran, let pilote = connexion.pilote else { dire("erreur pas_relie : lancer -essai demo d'abord"); return }
        let stockage: any StockageAccord = (try? AccordDansUnFichier.parDefaut()) ?? AccordEnMemoireVolatile()
        guard AccordIATierce(stockage: stockage).estDonne(pour: .demo) else { dire("erreur accord_absent : lancer -essai demo d'abord"); return }
        guard let client = try? ClientIADemo.creer(fournisseur: pilote, horloge: pilote.horloge), let dossier = try? DossierDesPieces.parDefaut() else { dire("erreur client"); return }
        let cap = client.pieces.capacites
        dire("capacites images \(cap.images) videos \(cap.videos) par_message \(cap.parMessage) cote \(cap.coteMaxPhoto)")
        // 1. la photo, fabriquée AVEC une position, préparée comme dans l'appli
        let photo = Fabrique.photoAvecPosition(3_000, 2_000)
        dire("entree \(photo.count) octets ; position \(Fabrique.aUnePosition(photo)) ; exif \(Fabrique.aDeLExif(photo))")
        do {
            let p = try await PreparationPieces.preparer(.donnees(photo), nom: "essai.jpg", capacites: cap, dossier: dossier)
            defer { dossier.effacer(p.fichier) }
            let preparee = try Data(contentsOf: p.fichier)
            dire("preparee \(p.type.rawValue) \(p.taille) octets ; \(Fabrique.cotes(preparee)) ; position \(Fabrique.aUnePosition(preparee)) ; exif \(Fabrique.aDeLExif(preparee))")
            // 2. le premier tour : l'image DANS le dernier message (contrat-ia-demo.md §10)
            let piece = try await client.pieces.expedier(p)
            let question = "Qu'est-ce que tu vois sur cette image ?"
            let cid = DemandeConversation.identifiantNeuf()
            let premiere = try DemandeConversation(langue: .fr, conversationId: cid, messages: [MessageConversation(role: .personne, texte: question, pieces: [piece])])
            dire("corps \(premiere.corps.count) octets ; image decodee \(p.taille) octets")
            let reponse = await tour(client, premiere, "image")
            // 3. le second tour : l'image ne repart pas, elle devient « [image envoyée plus tôt] »
            let suite = try DemandeConversation(langue: .fr, conversationId: cid, messages: [
                MessageConversation(role: .personne, texte: question + " " + TextesPieces.envoyeePlusTot(.jpeg, .fr)),
                MessageConversation(role: .ia, texte: reponse.isEmpty ? "…" : reponse),
                MessageConversation(role: .personne, texte: "Et quelle est la couleur dominante ?")])
            dire("second corps \(suite.corps.count) octets ; sans piece \(suite.messages.allSatisfy { $0.pieces.isEmpty })")
            _ = await tour(client, suite, "second")
        } catch {
            dire("erreur \(error)")
        }
        // 4. une VRAIE erreur : une image de plus de 1,5 Mio, que l'appli ne laisse jamais partir ; envoyée ici à la main, signée comme la démo
        await tropGrande(pilote)
    }

    /// Un tour de la démo, mesuré : le premier texte, la réponse complète, et le début de ce que l'IA répond.
    @MainActor private static func tour(_ client: ClientConversationFiltre, _ demande: DemandeConversation, _ nom: String) async -> String {
        let debut = ContinuousClock.now
        var texte = "", morceaux = 0
        var issue: IssueConversation?
        do {
            for await element in try await client.converser(demande) {
                switch element {
                case .texte(let t):
                    if morceaux == 0 { dire("\(nom) premier_texte \(millisecondes(depuis: debut)) ms") }
                    morceaux += 1; texte += t
                case .issue(let i): issue = i
                case .identifiant: break
                }
            }
        } catch {
            dire("\(nom) erreur \(error) ; phrase « \(phraseDe(error)) »"); return ""
        }
        dire("\(nom) issue \(String(describing: issue)) en \(millisecondes(depuis: debut)) ms ; \(morceaux) morceaux, \(texte.count) caracteres")
        dire("\(nom) reponse « \(String(texte.prefix(160)).replacingOccurrences(of: "\n", with: " ")) »")
        return texte
    }

    private static func phraseDe(_ e: any Error) -> String {
        if case ErreurConversation.piece(let p)? = e as? ErreurConversation { return TextesPieces.erreur(p) }
        return "-"
    }

    /// 1,6 Mio d'image, en base64, dans le corps : la démo doit répondre 413 `piece_trop_grande`.
    @MainActor private static func tropGrande(_ pilote: LiaisonAppareil) async {
        do {
            let image = Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 0x5A, count: 1_677_721) + Data([0xFF, 0xD9])
            let corps = Data(("{\"langue\":\"fr\",\"conversation_id\":\"\(DemandeConversation.identifiantNeuf())\",\"messages\":[{\"role\":\"personne\",\"texte\":\"essai\","
                              + "\"pieces\":[{\"type\":\"image/jpeg\",\"donnees_base64\":\"\(image.base64EncodedString())\"}]}]}").utf8)
            let auth = AuthentificationSigneeParAppareil(audience: ClientIADemo.audience, fournisseur: pilote, horloge: pilote.horloge)
            let requete = try await auth.authentifier(RequeteHttp(methode: "POST", chemin: ClientIADemo.chemin,
                                                                  enTetes: ["Content-Type": "application/json", "Accept": "text/event-stream"], corps: corps))
            let r = try await TransportFluxURLSession(base: ClientIADemo.base).ouvrir(requete)
            var d = Data()
            for try await m in r.corps { d.append(m); if d.count > 4_096 { break } }
            let code = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["code"] as? String
            let lu = ClientConversationSSE.refusDePiece(statut: r.statut, code: code)
            dire("trop_grande image \(image.count) octets ; corps \(corps.count) octets ; statut \(r.statut) ; code \(code ?? "-") ; phrase « \(lu.map(phraseDe) ?? "-") »")
        } catch {
            dire("trop_grande erreur \(error)")
        }
    }

    // MARK: - le chemin « personne » : photo, vidéo et fichier par le vrai pont

    @MainActor private static func pontPieces(qr: String, pont: any PontReseau) async {
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent("fitra-pont-essai", isDirectory: true)
        try? DossierDuPont.preparer(dossier)
        defer { pont.fermer() }
        do {
            let port = try await pont.demarrer(qr: qr, dossier: dossier)
            dire("pont demarre ; port \(port) ; etat \(pont.etat())")
        } catch {
            dire("erreur pont \(error)"); return
        }
        let modele = ModeleConversation.pourMonIA(client: ClientIAPersonne.creer(pont: pont), langues: ["fr"])
        dire("capacites images \(modele.capacitesPieces.images) videos \(modele.capacitesPieces.videos) par_message \(modele.capacitesPieces.parMessage)")
        let tmp = FileManager.default.temporaryDirectory
        // 1. une photo AVEC une position GPS
        let photo = Fabrique.photoAvecPosition(4_000, 3_000)
        dire("photo entree : position \(Fabrique.aUnePosition(photo))")
        await modele.joindre(.donnees(photo), nom: "photo de fête.jpg")
        // 2. une vidéo AVEC une position ISO 6709
        let video = tmp.appendingPathComponent("essai-\(UUID().uuidString).mov")
        do { try await Fabrique.videoAvecPosition(video) } catch { dire("erreur video \(error)") }
        dire("video entree : position \((try? await PreparationVideo.contientUnePosition(video)) ?? false)")
        await modele.joindre(.fichier(video), nom: "essai.mov")
        try? FileManager.default.removeItem(at: video)
        // 3. un « fichier » (comme Fichiers) : un PNG au nom arabe
        let png = tmp.appendingPathComponent("صورة.png")
        try? Fabrique.png(300, 200).write(to: png)
        await modele.joindre(.fichier(png), nom: png.lastPathComponent)
        try? FileManager.default.removeItem(at: png)
        if let refus = modele.refusDePiece { dire("refus \(refus.code)") }
        for p in modele.pieces {
            let position: Bool
            if p.type.estUneVideo { position = (try? await PreparationVideo.contientUnePosition(p.fichier)) ?? true }
            else { position = Fabrique.aUnePosition((try? Data(contentsOf: p.fichier)) ?? Data()) }
            dire("piece \(p.type.rawValue) \(p.taille) octets ; nom \(p.nom) ; position \(position)")
        }
        // le premier tour : SEULEMENT des pièces, sans texte
        var debut = ContinuousClock.now
        await modele.envoyer()
        resultat(modele, debut)
        // le second tour : les pièces deviennent leur phrase, et ne repartent pas
        modele.saisie = "Merci. Qu'y avait-il dans la vidéo ?"
        debut = ContinuousClock.now
        await modele.envoyer()
        resultat(modele, debut)
    }

    @MainActor private static func resultat(_ modele: ModeleConversation, _ debut: ContinuousClock.Instant) {
        let ms = millisecondes(depuis: debut)
        guard let r = modele.messages.last, r.role == .ia else { dire("pas_de_reponse ecran \(modele.ecran)"); return }
        dire("reponse \(r.etat) en \(ms) ms ; \(r.texte.count) caracteres ; debut « \(String(r.texte.prefix(100)).replacingOccurrences(of: "\n", with: " ")) »")
    }
}

/// Ce que l'essai fabrique : des médias QUI ONT une position, pour montrer qu'elle part.
private enum Fabrique {
    static func image(_ l: Int, _ h: Int) -> CGImage {
        let c = CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for x in stride(from: 0, to: l, by: max(1, l / 32)) {
            c.setFillColor(CGColor(red: CGFloat(x) / CGFloat(l), green: 0.6, blue: 1 - CGFloat(x) / CGFloat(l), alpha: 1))
            c.fill(CGRect(x: x, y: 0, width: max(1, l / 32), height: h))
        }
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        c.fillEllipse(in: CGRect(x: l / 3, y: h / 3, width: l / 3, height: h / 3))
        return c.makeImage()!
    }

    static func photoAvecPosition(_ l: Int, _ h: Int) -> Data {
        let sortie = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(sortie, UTType.jpeg.identifier as CFString, 1, nil) else { return Data() }
        let p: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 46.2044, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 6.1432,
                                            kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "essai-exif"],
        ]
        CGImageDestinationAddImage(d, image(l, h), p as CFDictionary)
        CGImageDestinationFinalize(d)
        return sortie as Data
    }

    static func png(_ l: Int, _ h: Int) -> Data {
        let sortie = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(sortie, UTType.png.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(d, image(l, h), nil)
        CGImageDestinationFinalize(d)
        return sortie as Data
    }

    static func proprietes(_ d: Data) -> [CFString: Any] {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return [:] }
        return (CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any]) ?? [:]
    }

    static func aUnePosition(_ d: Data) -> Bool { proprietes(d)[kCGImagePropertyGPSDictionary] != nil }
    static func aDeLExif(_ d: Data) -> Bool { proprietes(d)[kCGImagePropertyExifDictionary] != nil || d.range(of: Data("essai-exif".utf8)) != nil }
    static func cotes(_ d: Data) -> String {
        let p = proprietes(d)
        return "\(p[kCGImagePropertyPixelWidth] as? Int ?? 0) x \(p[kCGImagePropertyPixelHeight] as? Int ?? 0)"
    }

    /// Deux secondes de vidéo H.264 en 128 × 128, avec une position.
    static func videoAvecPosition(_ url: URL) async throws {
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataLocationISO6709
        item.value = "+46.2044+006.1432+375.000/" as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        w.metadata = [item]
        let entree = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 128])
        let adaptateur = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: entree, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 128, kCVPixelBufferHeightKey as String: 128])
        w.add(entree)
        w.startWriting()
        w.startSession(atSourceTime: .zero)
        for i in 0..<20 {
            while !entree.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 128, 128, kCVPixelFormatType_32BGRA, nil, &pb)
            guard let tampon = pb else { continue }
            CVPixelBufferLockBaseAddress(tampon, [])
            memset(CVPixelBufferGetBaseAddress(tampon), Int32(i * 12), CVPixelBufferGetDataSize(tampon))
            CVPixelBufferUnlockBaseAddress(tampon, [])
            adaptateur.append(tampon, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 10))
        }
        entree.markAsFinished()
        await w.finishWriting()
    }
}
#endif
