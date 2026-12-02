import CryptoKit
import Foundation

/// Petits outils d'encodage : base64url sans remplissage, hexadécimal, SHA-256.
public enum Encodage {
    /// base64url sans « = » (RFC 4648 §5).
    public static func b64u(_ octets: Data) -> String {
        octets.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Décode du base64url sans remplissage. Nil si le texte n'est pas EXACTEMENT la forme canonique
    /// d'un encodage sans remplissage (caractère étranger, « = », bits de fin non nuls).
    /// Plus strict que le Kotlin (qui accepte un remplissage) : aucun des 37 vecteurs ne le touche.
    public static func deB64u(_ texte: String) -> Data? {
        guard texte.utf8.allSatisfy({ Self.alphabetUrl.contains($0) }) else { return nil }
        guard texte.utf8.count % 4 != 1 else { return nil }
        var standard = texte.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while standard.utf8.count % 4 != 0 { standard += "=" }
        guard let octets = Data(base64Encoded: standard), b64u(octets) == texte else { return nil }
        return octets
    }

    private static let alphabetUrl = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".utf8)

    public static func hex(_ octets: Data) -> String {
        octets.map { String(format: "%02x", $0) }.joined()
    }

    /// Nil si la longueur est impaire ou si un caractère n'est pas hexadécimal.
    public static func deHex(_ texte: String) -> Data? {
        let c = Array(texte.utf8)
        guard c.count % 2 == 0 else { return nil }
        var sortie = Data()
        for i in stride(from: 0, to: c.count, by: 2) {
            guard let h = valeurHex(c[i]), let b = valeurHex(c[i + 1]) else { return nil }
            sortie.append(UInt8(h << 4 | b))
        }
        return sortie
    }

    private static func valeurHex(_ c: UInt8) -> Int? {
        switch c {
        case 48...57: return Int(c) - 48        // 0-9
        case 97...102: return Int(c) - 87       // a-f
        case 65...70: return Int(c) - 55        // A-F
        default: return nil
        }
    }

    public static func sha256hex(_ octets: Data) -> String {
        hex(Data(SHA256.hash(data: octets)))
    }

    /// L'identifiant de celui qui signe une CRÉATION de lien (`POST /v1/liens`) : il n'a pas encore d'appareil, la clé qui s'enregistre signe,
    /// l'en-tête `X-Fitra-Appareil` est ABSENT et le serveur garde le nonce sous l'empreinte de cette clé : `cle_` + SHA-256 de la clé publique
    /// (32 octets) en base64url sans remplissage.
    public static func empreinteDeCle(_ clePublique: Data) -> String {
        "cle_" + b64u(Data(SHA256.hash(data: clePublique)))
    }
}
