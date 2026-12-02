#if DEBUG
import CoreGraphics
import FitraCore
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// La bascule de la capture `signaler` : allumée, « Arrêter et signaler » s'ouvre sur la conversation déjà montrée.
@Observable final class BasculeDeCapture { var signaler = false }

/// Les captures de l'App Store, SANS piloter la fenêtre (le simulateur ne touche pas l'écran) : avec `-capture <écran>`, l'appli va d'elle-même à l'écran
/// demandé et le dit sur sa sortie (`FITRA_CAPTURE <repère>`). Le script prend alors la photo de l'écran. Seulement en essai (Debug).
/// Aucun geste n'est fait à la place de la personne : ni « Oui, c'est moi », ni l'accord (ils passent par `-essai demo`, la zone d'essai de FitraApp).
///  - `code` : « Relier mon IA », puis le code ; puis « c'est bien toi ? » quand le compte a approuvé ;
///  - `accord` : l'accord est OUBLIÉ sur cet appareil, puis la conversation s'ouvre (l'accord s'affiche) ;
///  - `conversation` : une photo dessinée ici est jointe (la vignette et la phrase de la démo), envoyée, et la réponse arrive ;
///  - `signaler` : la même conversation, puis « Arrêter et signaler » ouvert par-dessus ;
///  - `charte` : la charte 1.0 embarquée ;
///  - `relie` : l'écran « relié » (Parler à mon IA, Mon ordinateur, Délier, Supprimer mon compte).
enum EssaiCaptures {
    static var ecran: String? { ArgumentsEssai.argument("-capture") }
    /// Le temps laissé au script pour prendre la photo de l'écran entre deux étapes (17 captures sur 20 ont été ratées avec 3 s).
    static let pause: Duration = .seconds(12)

    static func dire(_ repere: String) { FileHandle.standardError.write(Data("FITRA_CAPTURE \(repere)\n".utf8)) }

    /// `code` : le geste « Relier mon IA », le code affiché, puis la question quand le compte a approuvé (le sondage de l'écran tourne).
    @MainActor static func apresOuverture(_ m: ModeleConnexion) async {
        guard ecran == "code", m.ecran == .debut else { return }
        await m.relier()
        guard case .code(let c) = m.ecran else { dire("erreur code \(m.ecran)"); return }
        dire("code \(c.code)")
        for _ in 0..<300 {
            if case .question = m.ecran { dire("question"); return }
            try? await Task.sleep(for: .seconds(1))
        }
        dire("erreur question \(m.ecran)")
    }

    /// La conversation de la capture : une photo jointe (la vignette et la phrase de la démo), envoyée, la réponse. `pauses` : le temps de la photo
    /// de l'écran entre deux étapes (la capture `conversation`) ; sans pause, pour la capture `signaler`.
    @MainActor static func jouerLaConversation(_ m: ModeleConversation, pauses: Bool) async {
        guard m.ecran == .pret, m.messages.isEmpty else { dire("erreur conversation \(m.ecran)"); return }
        try? await Task.sleep(for: .seconds(2))
        await m.joindre(.donnees(paysage()), nom: "paysage.jpg")
        m.saisie = "Qu'est-ce que tu vois sur cette photo ?"
        if pauses { dire("piece-jointe \(m.pieces.count) ; phrase \(m.avisImageAMontrer)"); try? await Task.sleep(for: pause) }
        await m.envoyer()
        if pauses { dire("reponse \(String(describing: m.messages.last?.etat))") }
    }

    /// La charte 1.0, lue sur le site (plus aucune copie dans l'appli), telle que l'écran la montre quand elle est à accepter.
    static func presentationDeLaCharte() async -> ModeleCharte.Presentation? {
        guard let d = await SourcesCharteEnLigne().octets(version: "1.0", langue: "fr") else { return nil }
        return ModeleCharte.Presentation(version: "1.0", langue: "fr", texte: String(decoding: d, as: UTF8.self), bloquante: true)
    }

    /// Un paysage DESSINÉ ici (ciel, soleil, collines, un lac) : jamais la photo d'une personne ni d'un lieu réel.
    static func paysage() -> Data {
        let l = 2_400, h = 1_600
        guard let c = CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return Data() }
        for y in 0..<32 {                       // le ciel sur TOUTE la hauteur, du bleu profond au bleu pâle (sans lui : une bande noire sous l'horizon)
            let t = CGFloat(y) / 32
            c.setFillColor(CGColor(red: 0.25 + 0.5 * t, green: 0.5 + 0.35 * t, blue: 0.9, alpha: 1))
            c.fill(CGRect(x: 0, y: y * (h / 32), width: l, height: h / 32 + 1))
        }
        c.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.3, alpha: 1))
        c.fillEllipse(in: CGRect(x: 1_700, y: 1_150, width: 260, height: 260))   // le soleil
        c.setFillColor(CGColor(red: 0.2, green: 0.55, blue: 0.3, alpha: 1))
        c.move(to: CGPoint(x: 0, y: 500)); c.addCurve(to: CGPoint(x: 2_400, y: 650), control1: CGPoint(x: 700, y: 1_050), control2: CGPoint(x: 1_500, y: 350))
        c.addLine(to: CGPoint(x: 2_400, y: 0)); c.addLine(to: CGPoint(x: 0, y: 0)); c.fillPath()     // les collines
        c.setFillColor(CGColor(red: 0.2, green: 0.45, blue: 0.75, alpha: 1))
        c.fillEllipse(in: CGRect(x: 700, y: 120, width: 1_000, height: 260))     // le lac
        guard let image = c.makeImage() else { return Data() }
        let sortie = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(sortie, UTType.jpeg.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        CGImageDestinationFinalize(d)
        return sortie as Data
    }
}
#endif
