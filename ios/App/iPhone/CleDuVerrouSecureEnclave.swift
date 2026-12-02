import CryptoKit
import FitraCore
import Foundation
import LocalAuthentication
import Security
import WebKit

/// LA CLÉ DU VERROU DU COCKPIT, dans le SECURE ENCLAVE de l'iPhone (comme la clé Keystore d'Android, 266196d) : EC P-256, jamais exportable, utilisable
/// seulement appareil déverrouillé avec un code (`WhenPasscodeSetThisDeviceOnly` : retirer le code de l'iPhone la rend inutilisable), et seulement avec la
/// PREUVE de la personne (`.userPresence` : Face ID, Touch ID ou le code). La preuve est celle de l'OUVERTURE de l'appli (le `LAContext` gardé par
/// VerrouBiometrique) : aucune deuxième fenêtre ; `interactionNotAllowed` interdit au système d'en ouvrir une de lui-même. Sans preuve valable, la clé
/// refuse (`empreinteRequise`) et l'écran propose le geste « Confirmer que c'est moi ».
/// Le Secure Enclave rend une clé « enveloppée » (`dataRepresentation`, chiffrée par l'appareil, inutilisable ailleurs) : elle est gardée au coffre du pont
/// (le Trousseau de l'appli), effacée avec la liaison. Rien n'est journalisé.
final class CleDuVerrouSecureEnclave: CleDuVerrou, @unchecked Sendable {
    static let cleDuCoffre = "verrou-cockpit-cle"
    private let coffre: any CoffreDeSecrets
    private let preuve: VerrouBiometrique

    init(coffre: any CoffreDeSecrets, preuve: VerrouBiometrique) { self.coffre = coffre; self.preuve = preuve }

    func creer() throws -> Data {
        oublier()
        guard SecureEnclave.isAvailable else { throw ErreurCleDuVerrou.cleInvalidee }
        guard let contexte = preuve.contexteOuvert() else { throw ErreurCleDuVerrou.empreinteRequise }
        contexte.interactionNotAllowed = true
        var refus: Unmanaged<CFError>?
        guard let acces = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, [.privateKeyUsage, .userPresence], &refus)
        else { throw ErreurCleDuVerrou.cleInvalidee }
        do {
            let cle = try SecureEnclave.P256.Signing.PrivateKey(compactRepresentable: false, accessControl: acces, authenticationContext: contexte)
            try coffre.ecrire(CleDuVerrouSecureEnclave.cleDuCoffre, cle.dataRepresentation)
            return cle.publicKey.derRepresentation
        } catch {
            throw ErreurCleDuVerrou.cleInvalidee
        }
    }

    func signer(_ donnees: Data) throws -> Data {
        guard let enveloppe = try? coffre.lire(CleDuVerrouSecureEnclave.cleDuCoffre) else { throw ErreurCleDuVerrou.cleInvalidee }
        guard let contexte = preuve.contexteOuvert() else { throw ErreurCleDuVerrou.empreinteRequise }
        contexte.interactionNotAllowed = true
        let cle: SecureEnclave.P256.Signing.PrivateKey
        do { cle = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: enveloppe, authenticationContext: contexte) }
        catch { throw ErreurCleDuVerrou.cleInvalidee }
        do { return try cle.signature(for: donnees).derRepresentation }
        catch { throw ErreurCleDuVerrou.empreinteRequise }      // la preuve ne vaut plus (ou la fenêtre aurait été nécessaire) : un geste la redemande
    }

    func oublier() { try? coffre.ecrire(CleDuVerrouSecureEnclave.cleDuCoffre, nil) }
}

/// Le magasin de cookies de la WebView de la coquille (`WKWebsiteDataStore.default()`, le même que la WebView) : le cookie du verrou y est posé tel que
/// `CookieDuVerrou.pourLaPage` l'a écrit, puis relu. Il se manipule sur le fil principal.
struct CookiesWebKit: CookiesDeLaPage {
    func poser(base: String, setCookie: String) async { await Self.poserIci(base: base, setCookie: setCookie) }
    func lire(base: String) async -> String? { await Self.lireIci(base: base) }

    @MainActor private static func poserIci(base: String, setCookie: String) async {
        guard let url = URL(string: base) else { return }
        for c in HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": setCookie], for: url) {
            await WKWebsiteDataStore.default().httpCookieStore.setCookie(c)
        }
    }

    @MainActor private static func lireIci(base: String) async -> String? {
        guard let hote = URL(string: base)?.host() else { return nil }
        let tous = await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter { $0.domain == hote }
        return tous.isEmpty ? nil : tous.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }
}
