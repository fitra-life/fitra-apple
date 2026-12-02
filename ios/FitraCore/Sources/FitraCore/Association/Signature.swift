import CryptoKit
import Foundation

/// La clé de l'appareil : elle signe, et on peut lire sa partie publique (32 octets bruts).
public protocol Signataire: Sendable {
    func clePublique() -> Data
    /// Signature Ed25519 de 64 octets.
    func signer(_ message: Data) throws -> Data
}

public protocol Verificateur25519: Sendable {
    func verifier(clePublique: Data, message: Data, signature: Data) -> Bool
}

/// Ed25519 par CryptoKit (`Curve25519.Signing`) : aucune cryptographie maison.
public struct Ed25519CryptoKit: Verificateur25519 {
    public init() {}

    public func verifier(clePublique: Data, message: Data, signature: Data) -> Bool {
        guard clePublique.count == 32, signature.count == 64,
              let cle = try? Curve25519.Signing.PublicKey(rawRepresentation: clePublique)
        else { return false }
        return cle.isValidSignature(signature, for: message)
    }
}

/// Signataire CryptoKit. Ed25519 ne peut PAS vivre dans la Secure Enclave (qui ne fait que P-256) :
/// la graine de 32 octets se garde dans le Trousseau (à faire côté appli), d'où le champ `alg` du lien.
public struct SignataireCryptoKit: Signataire {
    private let cle: Curve25519.Signing.PrivateKey

    /// Nouvelle clé au hasard.
    public init() { cle = Curve25519.Signing.PrivateKey() }

    /// Clé à partir d'une graine de 32 octets (pour la relire du Trousseau, ou pour les vecteurs de test).
    public init(graine: Data) throws { cle = try Curve25519.Signing.PrivateKey(rawRepresentation: graine) }

    /// La graine, POUR LE TROUSSEAU SEULEMENT : elle ne doit jamais quitter l'appareil.
    public func graine() -> Data { cle.rawRepresentation }

    public func clePublique() -> Data { cle.publicKey.rawRepresentation }

    public func signer(_ message: Data) throws -> Data { try cle.signature(for: message) }
}
