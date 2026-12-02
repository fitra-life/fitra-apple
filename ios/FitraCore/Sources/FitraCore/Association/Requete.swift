import Foundation

// Requête signée par l'appareil (contrat du compte §4, version du soir).
//
// Message signé (UTF-8, séparateur « \n », pas de saut final), 8 lignes :
//   FITRA-SIG-V1 / audience / MÉTHODE / chemin avec sa requête tel qu'envoyé, SANS l'hôte / horodatage (secondes Unix)
//   / nonce / sha256 hex du jeton (vide s'il n'y a pas de jeton) / sha256 hex du corps
// En-têtes : Authorization: Bearer <jeton>, X-Fitra-Appareil, X-Fitra-Horodatage, X-Fitra-Nonce, X-Fitra-Signature (base64url).

public struct RequeteSignee: Sendable, Equatable {
    public var methode: String
    public var chemin: String
    public var horodatage: Int64
    public var nonce: String
    public var corps: Data
    public var appareilId: String
    public var signatureB64: String
    public var jeton: String
    /// Réservé au témoin de la garde « audience » : le service n'utilise JAMAIS ce champ quand la garde est en place.
    public var audienceRevendiquee: String?

    public init(
        methode: String, chemin: String, horodatage: Int64, nonce: String, corps: Data,
        appareilId: String, signatureB64: String, jeton: String = "", audienceRevendiquee: String? = nil
    ) {
        self.methode = methode; self.chemin = chemin; self.horodatage = horodatage; self.nonce = nonce
        self.corps = corps; self.appareilId = appareilId; self.signatureB64 = signatureB64
        self.jeton = jeton; self.audienceRevendiquee = audienceRevendiquee
    }
}

public enum Audiences {
    /// 1 à 32 caractères : minuscules, chiffres, tiret.
    public static func valide(_ a: String) -> Bool {
        !a.isEmpty && a.utf8.count <= 32 && a.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 }
    }
}

public enum Nonce {
    public static let octets = 16
    public static let longueur = 22

    public static func generer() -> String {
        var hasard = SystemRandomNumberGenerator()
        return Encodage.b64u(Data((0..<octets).map { _ in UInt8.random(in: 0...255, using: &hasard) }))
    }

    /// 22 caractères base64url qui décodent en 16 octets (forme canonique, garantie par `deB64u`).
    public static func valide(_ n: String) -> Bool {
        n.utf8.count == longueur && Encodage.deB64u(n)?.count == octets
    }
}

public enum Canonique {
    public static let etiquette = "FITRA-SIG-V1"

    public static func empreinteJeton(_ jeton: String) -> String {
        jeton.isEmpty ? "" : Encodage.sha256hex(Data(jeton.utf8))
    }

    public static func message(
        audience: String, methode: String, chemin: String, horodatage: Int64,
        nonce: String, jeton: String, corps: Data
    ) -> Data {
        let lignes = [etiquette, audience, methode, chemin, String(horodatage), nonce, empreinteJeton(jeton), Encodage.sha256hex(corps)]
        return Data(lignes.joined(separator: "\n").utf8)
    }

    public static func signer(
        _ s: Signataire, audience: String, methode: String, chemin: String, horodatage: Int64,
        nonce: String, corps: Data, appareilId: String, jeton: String = ""
    ) throws -> RequeteSignee {
        let signature = try s.signer(message(
            audience: audience, methode: methode, chemin: chemin, horodatage: horodatage, nonce: nonce, jeton: jeton, corps: corps))
        return RequeteSignee(
            methode: methode, chemin: chemin, horodatage: horodatage, nonce: nonce, corps: corps,
            appareilId: appareilId, signatureB64: Encodage.b64u(signature), jeton: jeton, audienceRevendiquee: audience)
    }
}

/// Algorithme de la clé de l'appareil (champ `alg` du lien). ES256 est prévu mais pas encore pris en charge.
public enum Alg: String, Sendable {
    case ed25519, es256

    /// Absent = ed25519. Sensible à la casse. Nil = inconnu.
    public static func depuis(_ texte: String?) -> Alg? {
        guard let texte else { return .ed25519 }
        return Alg(rawValue: texte)
    }
}

public enum Verdict: String, Sendable, CaseIterable {
    case ok = "OK"
    case formatInvalide = "FORMAT_INVALIDE"
    case algInconnu = "ALG_INCONNU"
    case algNonSupporte = "ALG_NON_SUPPORTE"
    case horodatagePerime = "HORODATAGE_PERIME"
    case horodatageFutur = "HORODATAGE_FUTUR"
    case signatureInvalide = "SIGNATURE_INVALIDE"
    case rejeu = "REJEU"
    /// Signature VALIDE d'un appareil révoqué : 403 `appareil_revoque` (jamais avant la signature : un tiers ne doit rien apprendre).
    case revoque = "REVOQUE"
    /// Signature valide d'un appareil dont la liaison n'est pas confirmée, hors des quatre routes permises : 403 `liaison_non_confirmee`.
    case nonConfirme = "NON_CONFIRME"
}

/// Ce que le serveur sait de l'appareil qui signe (pour les deux derniers contrôles).
public struct EtatAppareilServeur: Sendable, Equatable {
    public var revoque: Bool
    public var confirme: Bool
    public init(revoque: Bool = false, confirme: Bool = true) { self.revoque = revoque; self.confirme = confirme }
}

/// Avant le « oui », un appareil n'a droit qu'à QUATRE routes, et seulement pour lui-même (ou son lien).
public enum RoutesPermises {
    public static let liste = [
        "GET /v1/liens/{lien_id}", "GET /v1/appareils/{appareil_id}",
        "POST /v1/appareils/{appareil_id}/confirmer", "POST /v1/appareils/{appareil_id}/delier"
    ]

    /// Les deux routes signées par le LIEN (jamais par un appareil, et donc PAS dans `liste`, qui est celle des appareils, liée au fichier de vecteurs
    /// partagé) : le sondage, et le code de revue des boutiques (« J'ai un code de revue », contrat du compte figé).
    public static let routesDuLien = ["GET /v1/liens/{lien_id}", "POST /v1/liens/{lien_id}/revue"]

    /// `chemin` peut porter une requête (« ?a=1 ») ; `appareilId` est l'appareil qui signe : le chemin doit être le sien.
    /// Le sondage `GET /v1/liens/{id}` est signé par le LIEN, pas par un appareil : l'identifiant du lien, dans le CHEMIN, fait foi (le compte, contrat §4
    /// point 6) ; l'en-tête `X-Fitra-Appareil` y est ABSENT et le message signé ne porte aucun identifiant. Le code de revue
    /// `POST /v1/liens/{id}/revue` est signé de la MÊME façon (même signataire : le lien, sans en-tête d'appareil). Rend l'identifiant du lien d'une
    /// telle requête (la requête du chemin est ôtée), sinon nil.
    public static func lienDuChemin(methode: String, chemin: String) -> String? {
        guard methode == "GET" || methode == "POST" else { return nil }
        let p = String(chemin.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0])
        let morceaux = p.split(separator: "/", omittingEmptySubsequences: false)
        guard morceaux.count == (methode == "GET" ? 4 : 5), morceaux[0].isEmpty, morceaux[1] == "v1", morceaux[2] == "liens", !morceaux[3].isEmpty,
              methode == "GET" || morceaux[4] == "revue" else { return nil }
        return String(morceaux[3])
    }

    public static func avantConfirmation(methode: String, chemin: String, appareilId: String) -> Bool {
        let p = String(chemin.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0])
        switch methode {
        case "GET":
            let morceaux = p.split(separator: "/", omittingEmptySubsequences: false)
            let lien = morceaux.count == 4 && morceaux[1] == "v1" && morceaux[2] == "liens" && !morceaux[3].isEmpty
            return lien || p == "/v1/appareils/\(appareilId)"
        case "POST": return p == "/v1/appareils/\(appareilId)/confirmer" || p == "/v1/appareils/\(appareilId)/delier"
        default: return false
        }
    }
}

/// Ce que le client voit : un seul refus, sans détail (le détail va au journal).
public enum Reponses {
    public static let codeRefus = "requete_refusee"

    /// `succes` : le statut d'un succès (200 le plus souvent, 201 pour `POST /v1/liens`). Une signature valide d'un appareil
    /// révoqué ou non confirmé reçoit 403. Un `alg` refusé (inconnu, ou pas encore pris en charge) n'existe que sur `POST /v1/liens` : il est DANS le
    /// corps signé, et le serveur le refuse comme une erreur de FORME, AVANT la signature : **400** `requete_refusee` (rejeu des vecteurs contre la vraie
    /// garde du compte). Tout autre refus d'avant la signature reste un refus uniforme 401.
    public static func statut(_ v: Verdict, succes: Int = 200) -> Int {
        switch v {
        case .ok: succes
        case .revoque, .nonConfirme: 403
        case .algInconnu, .algNonSupporte: 400
        default: 401
        }
    }

    public static func code(_ v: Verdict, gardes: GardesAssociation = GardesAssociation()) -> String? {
        switch v {
        case .ok: nil
        case .revoque: "appareil_revoque"
        case .nonConfirme: "liaison_non_confirmee"
        default: gardes.reponseUniforme ? codeRefus : v.rawValue.lowercased()
        }
    }

    /// Le statut d'un succès selon la route : 201 pour la création d'un lien, 204 SANS corps pour `confirmer` et `delier`
    /// (idempotents), 200 pour le reste.
    public static func statutDeSucces(methode: String, chemin: String) -> Int {
        let p = chemin.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0].split(separator: "/", omittingEmptySubsequences: false)
        guard methode == "POST", p.count >= 3 else { return 200 }
        if p.count == 3 && p[1] == "v1" && p[2] == "liens" { return 201 }
        if p.count == 5 && p[1] == "v1" && p[2] == "appareils" && (p[4] == "confirmer" || p[4] == "delier") { return 204 }
        return 200
    }
}

/// Contrainte d'unicité (appareil, nonce) : doit tenir à un redémarrage.
public protocol StockageNonces: Sendable {
    /// Vrai si le nonce était nouveau (et est noté jusqu'à `expireA`) ; faux s'il est déjà connu et pas expiré,
    /// OU si la note n'a pas pu être écrite (on refuse plutôt que d'accepter un rejeu possible). Atomique.
    func noterSiNouveau(cle: String, expireA: Int64, maintenant: Int64) -> Bool
    func taille() -> Int
}

/// Mémoire volatile : oubliée à un redémarrage (utile aux tests ; le vrai service veut `NoncesFichier`).
public final class MemoireNonces: StockageNonces, @unchecked Sendable {
    // @unchecked : tout accès à `vus` passe par `verrou`.
    private let verrou = NSLock()
    private var vus: [String: Int64] = [:]

    public init() {}

    public func noterSiNouveau(cle: String, expireA: Int64, maintenant: Int64) -> Bool {
        verrou.lock(); defer { verrou.unlock() }
        vus = vus.filter { $0.value >= maintenant }
        if vus[cle] != nil { return false }
        vus[cle] = expireA
        return true
    }

    public func taille() -> Int { verrou.lock(); defer { verrou.unlock() }; return vus.count }

    /// Pour rejouer des états connus (vecteurs).
    public func precharger(cle: String, expireA: Int64) { verrou.lock(); vus[cle] = expireA; verrou.unlock() }
}

/// Mémoire persistée : journal en ajout seul, relu au démarrage, expirés ignorés, dernière ligne tronquée tolérée.
public final class NoncesFichier: StockageNonces, @unchecked Sendable {
    // @unchecked : tout accès à `vus` et au fichier passe par `verrou`.
    private let verrou = NSLock()
    private let fichier: URL
    private var vus: [String: Int64] = [:]

    public init(fichier: URL) {
        self.fichier = fichier
        guard let texte = try? String(contentsOf: fichier, encoding: .utf8) else { return }
        for ligne in texte.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tab = ligne.firstIndex(of: "\t"), tab != ligne.startIndex,
                  let expire = Int64(ligne[ligne.startIndex..<tab])
            else { continue }
            let cle = ligne[ligne.index(after: tab)...]
            if !cle.isEmpty { vus[String(cle)] = expire }
        }
    }

    public func noterSiNouveau(cle: String, expireA: Int64, maintenant: Int64) -> Bool {
        verrou.lock(); defer { verrou.unlock() }
        vus = vus.filter { $0.value >= maintenant }
        if vus[cle] != nil { return false }
        guard ajouterAuJournal("\(expireA)\t\(cle)\n") else { return false }
        vus[cle] = expireA
        return true
    }

    public func taille() -> Int { verrou.lock(); defer { verrou.unlock() }; return vus.count }

    private func ajouterAuJournal(_ ligne: String) -> Bool {
        if !FileManager.default.fileExists(atPath: fichier.path) {
            guard FileManager.default.createFile(atPath: fichier.path, contents: nil) else { return false }
        }
        guard let poignee = try? FileHandle(forWritingTo: fichier) else { return false }
        defer { try? poignee.close() }
        do {
            try poignee.seekToEnd()
            try poignee.write(contentsOf: Data(ligne.utf8))
            try poignee.synchronize()   // fsync : la note doit survivre à un redémarrage
            return true
        } catch { return false }
    }
}

public enum ErreurConfiguration: Error, Equatable {
    case audienceInvalide
    case retentionTropCourte
}

/// Gardes coupables, pour les tests témoins. En production, toutes sont vraies.
public struct GardesAssociation: Sendable, Equatable {
    public var horodatage: Bool
    public var signature: Bool
    public var rejeu: Bool
    public var audience: Bool
    public var jeton: Bool
    public var reponseUniforme: Bool

    public init(horodatage: Bool = true, signature: Bool = true, rejeu: Bool = true,
                audience: Bool = true, jeton: Bool = true, reponseUniforme: Bool = true) {
        self.horodatage = horodatage; self.signature = signature; self.rejeu = rejeu
        self.audience = audience; self.jeton = jeton; self.reponseUniforme = reponseUniforme
    }
}

public struct VerificateurRequetes: Sendable {
    private let audience: String
    private let ed: any Verificateur25519
    private let fenetreSecondes: Int64
    private let retentionSecondes: Int64
    private let nonces: any StockageNonces
    private let gardes: GardesAssociation

    public init(
        audience: String, ed: any Verificateur25519 = Ed25519CryptoKit(), fenetreSecondes: Int64 = 60,
        retentionSecondes: Int64 = 120, nonces: any StockageNonces = MemoireNonces(),
        gardes: GardesAssociation = GardesAssociation()
    ) throws {
        guard Audiences.valide(audience) else { throw ErreurConfiguration.audienceInvalide }
        // Un nonce doit être gardé au moins le double de la fenêtre d'horloge.
        guard retentionSecondes >= 2 * fenetreSecondes else { throw ErreurConfiguration.retentionTropCourte }
        self.audience = audience; self.ed = ed; self.fenetreSecondes = fenetreSecondes
        self.retentionSecondes = retentionSecondes; self.nonces = nonces; self.gardes = gardes
    }

    /// Ordre des contrôles : format, algorithme, horloge, signature, rejeu.
    public func verifier(_ r: RequeteSignee, clePublique: Data, maintenant: Int64, alg: String? = nil,
                         etat: EtatAppareilServeur = EtatAppareilServeur()) -> Verdict {
        // GET /v1/liens/{id} : celui qui signe est le LIEN (son identifiant est dans le chemin), l'en-tête X-Fitra-Appareil est absent ;
        // ailleurs, c'est l'appareil de l'en-tête
        let lien = RoutesPermises.lienDuChemin(methode: r.methode, chemin: r.chemin)
        // POST /v1/liens : la clé qui s'enregistre signe, l'en-tête X-Fitra-Appareil est ABSENT aussi (le serveur prend l'empreinte de la clé du corps)
        let cheminSansRequete = String(r.chemin.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0])
        let creation = r.methode == "POST" && cheminSansRequete == "/v1/liens"
        let signataire = lien ?? (creation ? Encodage.empreinteDeCle(clePublique) : r.appareilId)
        if r.methode.isEmpty || r.methode != r.methode.uppercased() || !r.chemin.hasPrefix("/") || r.chemin.hasPrefix("//")
            || !Nonce.valide(r.nonce) || signataire.isEmpty { return .formatInvalide }
        guard let signature = Encodage.deB64u(r.signatureB64), signature.count == 64 else { return .formatInvalide }
        guard let a = Alg.depuis(alg) else { return .algInconnu }
        if a != .ed25519 { return .algNonSupporte }
        if gardes.horodatage {
            if r.horodatage < maintenant - fenetreSecondes { return .horodatagePerime }
            if r.horodatage > maintenant + fenetreSecondes { return .horodatageFutur }
        }
        if gardes.signature {
            // Garde « audience » coupée = le service croit l'audience que la requête revendique.
            let aud = gardes.audience ? audience : (r.audienceRevendiquee ?? audience)
            // Garde « jeton » coupée = l'empreinte du jeton n'est pas liée à la signature.
            let jeton = gardes.jeton ? r.jeton : ""
            let message = Canonique.message(
                audience: aud, methode: r.methode, chemin: r.chemin, horodatage: r.horodatage,
                nonce: r.nonce, jeton: jeton, corps: r.corps)
            if !ed.verifier(clePublique: clePublique, message: message, signature: signature) { return .signatureInvalide }
        }
        // Le nonce n'est noté qu'après une signature valide : un inconnu ne peut pas remplir la mémoire.
        if gardes.rejeu,
           !nonces.noterSiNouveau(cle: signataire + "|" + r.nonce, expireA: maintenant + retentionSecondes, maintenant: maintenant)
        { return .rejeu }
        // Seulement APRÈS une signature valide : un tiers ne doit rien apprendre de l'état d'un appareil.
        // un lien n'est jamais « révoqué » : l'état de l'appareil n'y change rien
        if lien == nil && etat.revoque && !(r.methode == "GET" && cheminSansRequete == "/v1/appareils/\(r.appareilId)") { return .revoque }
        // (ni « révoqué » ni « non confirmé » ne s'appliquent à une requête du LIEN : sondage ou code de revue)
        if lien == nil && !etat.confirme && !RoutesPermises.avantConfirmation(methode: r.methode, chemin: r.chemin, appareilId: r.appareilId) { return .nonConfirme }
        return .ok
    }
}

public enum ResultatLien: String, Sendable {
    case ok = "OK"
    case plateformeInconnue = "PLATEFORME_INCONNUE"
    case nomInvalide = "NOM_INVALIDE"
    case algInconnu = "ALG_INCONNU"
    case algNonSupporte = "ALG_NON_SUPPORTE"
    case cleInvalide = "CLE_INVALIDE"
}

/// Format du lien (`POST /v1/liens`) : plateforme, nom, clé publique, alg.
public enum LienAppareil {
    public static let plateformes: Set<String> = ["android", "wearos", "ios", "watchos", "mac", "windows", "linux"]

    public static func valider(plateforme: String, nom: String, clePubliqueB64u: String, alg: String? = nil) -> ResultatLien {
        if !plateformes.contains(plateforme) { return .plateformeInconnue }
        let vide = nom.unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) }
        if vide || nom.utf16.count > 64 || nom.unicodeScalars.contains(where: { $0.value < 0x20 }) { return .nomInvalide }
        guard let a = Alg.depuis(alg) else { return .algInconnu }
        if a != .ed25519 { return .algNonSupporte }
        guard let cle = Encodage.deB64u(clePubliqueB64u), cle.count == 32 else { return .cleInvalide }
        return .ok
    }
}
