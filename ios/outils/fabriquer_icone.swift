// Fabrique l'icône de l'appli : le « i » de fitra dont le point est le petit cœur (choix du propriétaire),
// le même dessin que le site (fitra-site, scripts/icones.mjs) et l'Android. Tout en local, avec CoreGraphics.
//
//   swift ios/outils/fabriquer_icone.swift <fichier.png>
//
// Les nombres sont ceux du site, en unités du logo : fût M777 1644V564H1024V1644Z, cœur cx 900 cy 200 r 200,
// encre #0a0c0b, vert du cœur #169a4f, tuile blanche de 2600 unités centrée sur x 900, y 822 (le i occupe 63 %
// de la hauteur). Image de 1024 x 1024, sRGB, OPAQUE (Apple refuse la transparence), SANS métadonnées (aucun bloc eXIf, tEXt, iTXt, zTXt ni tIME). On n'écrase rien.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage : swift fabriquer_icone.swift <fichier.png>\n".utf8))
    exit(2)
}
let sortie = URL(fileURLWithPath: CommandLine.arguments[1])
guard !FileManager.default.fileExists(atPath: sortie.path) else {
    FileHandle.standardError.write(Data("\(sortie.path) existe déjà : je n'écrase rien\n".utf8))
    exit(1)
}

let cote = 1024
let tuile = 2600.0                       // côté de la tuile, en unités du logo
let echelle = Double(cote) / tuile
let origineX = 900.0 - tuile / 2         // coin haut-gauche de la tuile, en unités du logo
let origineY = 822.0 - tuile / 2

guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(data: nil, width: cote, height: cote, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)   // RVB sans canal alpha
else { fatalError("contexte graphique impossible") }

func couleur(_ r: Int, _ v: Int, _ b: Int) -> CGColor {
    CGColor(colorSpace: srgb, components: [CGFloat(r) / 255, CGFloat(v) / 255, CGFloat(b) / 255, 1])!
}

// Fond blanc, puis repère du logo (y vers le bas, comme dans le SVG).
ctx.setFillColor(couleur(255, 255, 255))
ctx.fill(CGRect(x: 0, y: 0, width: cote, height: cote))
ctx.translateBy(x: 0, y: CGFloat(cote))
ctx.scaleBy(x: CGFloat(echelle), y: -CGFloat(echelle))
ctx.translateBy(x: CGFloat(-origineX), y: CGFloat(-origineY))
ctx.setAllowsAntialiasing(true)

// Le fût : M777 1644 V564 H1024 V1644 Z
ctx.setFillColor(couleur(10, 12, 11))
ctx.fill(CGRect(x: 777, y: 564, width: 1024 - 777, height: 1644 - 564))
// Le point : le cœur vert
ctx.setFillColor(couleur(22, 154, 79))
ctx.fillEllipse(in: CGRect(x: 900 - 200, y: 200 - 200, width: 400, height: 400))

guard let image = ctx.makeImage(),
      let destination = CGImageDestinationCreateWithURL(sortie as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fatalError("image impossible") }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("écriture impossible") }

// ImageIO ajoute un bloc eXIf (et peut en ajouter d'autres : tEXt, iTXt, zTXt, tIME) : l'icône ne garde que son dessin. Les blocs du dessin (IHDR, sRGB, IDAT, IEND) restent
// tels quels, octet pour octet ; seuls les blocs de métadonnées sortent, et le fichier est réécrit entier.
let metadonnees: Set<String> = ["eXIf", "tEXt", "iTXt", "zTXt", "tIME"]
guard let ecrit = try? Data(contentsOf: sortie) else { fatalError("relecture impossible") }
let octets = [UInt8](ecrit)
let signaturePng: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
guard octets.count > 8, Array(octets[0..<8]) == signaturePng else { fatalError("ce n'est pas un PNG") }
var propre = Array(octets[0..<8])
var position = 8
while position + 12 <= octets.count {
    let longueur = (Int(octets[position]) << 24) | (Int(octets[position + 1]) << 16) | (Int(octets[position + 2]) << 8) | Int(octets[position + 3])
    let type = String(decoding: octets[(position + 4)..<(position + 8)], as: UTF8.self)
    guard position + 12 + longueur <= octets.count else { fatalError("PNG coupé") }
    if !metadonnees.contains(type) { propre += octets[position..<(position + 12 + longueur)] }
    position += 12 + longueur
}
guard position == octets.count else { fatalError("PNG coupé") }
do { try Data(propre).write(to: sortie, options: .atomic) } catch { fatalError("réécriture impossible") }
print("\(sortie.path) écrit (\(cote) x \(cote), sRGB, sans alpha)")
