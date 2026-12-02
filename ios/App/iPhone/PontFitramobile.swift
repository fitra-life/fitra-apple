import FitraCore
import Fitramobile
import Foundation

// Le VRAI pont réseau : le Fitramobile.xcframework de la session 3 (tsnet : WireGuard en espace utilisateur, aucun VPN système), lié à l'iPhone SEULEMENT
// (la montre passe par l'iPhone). Ce fichier est le seul à connaître le framework ; tout le reste de l'appli parle à `PontReseau`.

/// Le coffre que le pont appelle : le Trousseau (jamais un fichier). Le pont l'appelle depuis ses propres fils : rien ici ne touche l'interface.
/// Une clé absente se lit « vide », sans erreur (le pont l'attend ainsi) ; un Trousseau qui refuse de répondre lève, et le pont le dit (`interne`).
/// `FitramobileCoffreProtocol` : gomobile écrit à la fois un protocole ET une classe `FitramobileCoffre` ; Swift renomme alors le protocole en « …Protocol ».
final class CoffreDuPont: NSObject, FitramobileCoffreProtocol, @unchecked Sendable {
    private let coffre: any CoffreDeSecrets

    init(_ coffre: any CoffreDeSecrets) { self.coffre = coffre }

    func lire(_ cle: String?) throws -> Data {
        guard let cle else { return Data() }
        return try coffre.lire(cle) ?? Data()
    }

    func ecrire(_ cle: String?, val: Data?) throws {
        guard let cle else { return }
        try coffre.ecrire(cle, val)
    }
}

/// La VARIANTE de cette appli pour le pont 1.0.4 (VarianteDuPont) : la CONFIGURATION de compilation la fixe, rien d'autre. La condition DEVELOPPEUR n'existe que
/// dans Developpeur.xcconfig ; l'App Store se compile sans, donc « magasin-ios ». Garde : VarianteDuPontTests.
#if DEVELOPPEUR
private let compileePourLeDeveloppeur = true
#else
private let compileePourLeDeveloppeur = false
#endif

final class PontFitramobile: PontReseau, @unchecked Sendable {
    private let coffre: CoffreDuPont
    private let verrou = NSLock()
    private var _port: Int?

    init(coffre: any CoffreDeSecrets) { self.coffre = CoffreDuPont(coffre) }

    var port: Int? { verrou.withLock { _port } }

    /// `PoserVariante` (1.0.4) puis `DemarrerQRAvecCoffreSurPort` : le démarrage BLOQUE (de 4 à 70 s) : hors du fil principal. Annuler la tâche ferme le pont (qui annule le démarrage en cours).
    /// `portPrefere` (1.0.3) : le port gardé de l'installation ; le pont le prend s'il est libre, sinon un repli, et rend le port pris.
    func demarrer(qr: String, dossier: URL, portPrefere: Int) async throws -> Int {
        let coffre = self.coffre
        let chemin = dossier.path
        let resultat: Result<Int, ErreurPont> = await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) { () -> Result<Int, ErreurPont> in
                // la variante d'abord (1.0.4), à CHAQUE démarrage : refusée, rien ne démarre
                do {
                    let port = try VarianteDuPont.poserPuisDemarrer(developpeur: compileePourLeDeveloppeur, poser: { variante in
                        var refus: NSError?
                        guard FitramobilePoserVariante(variante, &refus) else { throw ErreurPont.depuis(message: refus?.localizedDescription ?? "variante_inconnue") }
                    }) { () throws -> Int in
                        var port = 0
                        var erreur: NSError?
                        guard FitramobileDemarrerQRAvecCoffreSurPort(chemin, coffre, qr, portPrefere, &port, &erreur) else {
                            throw ErreurPont.depuis(message: erreur?.localizedDescription ?? "interne")
                        }
                        return port
                    }
                    return .success(port)
                } catch let e as ErreurPont {
                    return .failure(e)
                } catch {
                    return .failure(ErreurPont.autre("interne"))
                }
            }.value
        } onCancel: {
            FitramobileFermer()
        }
        if Task.isCancelled { verrou.withLock { _port = nil }; throw CancellationError() }
        switch resultat {
        case .success(let p):
            verrou.withLock { _port = p }
            return p
        case .failure(let e):
            verrou.withLock { _port = nil }
            throw e
        }
    }

    /// Le jeton du pont (version 1.0.1) : lu à CHAQUE requête, jamais gardé, jamais écrit.
    func jeton() -> String? { port == nil ? nil : FitramobileJeton() }

    func etat() -> EtatPont { EtatPont.depuis(json: FitramobileEtat()) ?? .inconnu }

    /// L'adresse d'amorçage (1.0.3) : c'est le pont qui la BÂTIT, sur le port qu'il a pris ; vide = pas de pont démarré, ou `vers` refusé.
    func adresseAmorce(vers: String) -> String? {
        guard port != nil else { return nil }
        let a = FitramobileAdresseAmorce(vers)
        return a.isEmpty ? nil : a
    }

    func fermer() {
        verrou.withLock { _port = nil }
        FitramobileFermer()
    }
}

/// Ce que l'appli construit une fois pour le chemin « personne » : le vrai pont, le Trousseau, le dossier de travail (Application Support, protégé,
/// hors sauvegarde), le verrou de l'appareil, et le verrou du cockpit ouvert en natif (la clé du Secure Enclave, qui signe avec la preuve de CE verrou ;
/// le magasin de cookies de la WebView). Rien d'autre ne les crée.
@MainActor
enum ServicesPersonne {
    static func modelePersonne() -> ModelePersonne {
        let coffre = CoffreTrousseau()
        let dossier = (try? DossierDuPont.parDefaut()) ?? FileManager.default.temporaryDirectory.appendingPathComponent("fitra-pont", isDirectory: true)
        try? DossierDuPont.preparer(dossier)
        let verrou = VerrouBiometrique()
        return ModelePersonne(pont: PontFitramobile(coffre: coffre), dossier: dossier, code: QRGardeDansLeCoffre(coffre: coffre), coffre: coffre,
                              verrou: verrou,
                              cleDuVerrou: CleDuVerrouSecureEnclave(coffre: coffre, preuve: verrou),
                              cookiesDeLaPage: CookiesWebKit())
    }
}

#if DEBUG
/// Preuve du VRAI pont, DANS l'appli, sur le simulateur : `-essai pont -qr <le texte du code>` (un QR de 5 minutes du banc, voir banc-local.sh). Il démarre le
/// pont avec le coffre (Trousseau), envoie UNE conversation par le chemin « personne », puis tente la même sans le jeton du pont (le pont doit répondre
/// 401 `jeton_pont`), puis coupe un flux en fermant le pont (« réponse interrompue »). Tout sort sur la sortie d'erreur (`FITRA_ESSAI_PONT …`) ; le code,
/// le jeton et les clés ne sont JAMAIS écrits. Seulement en essai (Debug).
enum EssaiPont {
    static func siDemande() {
        // « -essai demo-image » et « -essai pont-pieces » : les pièces jointes (EssaiPieces.swift), sans toucher au point d'entrée de l'appli
        EssaiPieces.siDemande(fabriquerPont: { PontFitramobile(coffre: CoffreTrousseau()) })
        // « -preuve-coquille » et « -capture personne » : la preuve du cookie de la coquille (EssaiCoquille.swift), sans toucher au point d'entrée
        EssaiCoquille.siDemande(fabriquerPont: { PontFitramobile(coffre: CoffreTrousseau()) })
        guard ArgumentsEssai.argument("-essai") == "pont", let qr = ArgumentsEssai.argument("-qr") else { return }
        Task.detached {
            func dire(_ ligne: String) { FileHandle.standardError.write(Data("FITRA_ESSAI_PONT \(ligne)\n".utf8)) }
            let dossier = FileManager.default.temporaryDirectory.appendingPathComponent("fitra-pont-essai", isDirectory: true)
            try? DossierDuPont.preparer(dossier)
            let coffre = CoffreTrousseau()
            let pont = PontFitramobile(coffre: coffre)
            dire("version \(FitramobileVersion())")
            do {
                let debut = Date()
                let port = try await pont.demarrer(qr: qr, dossier: dossier)
                dire("demarre en \(Int(Date().timeIntervalSince(debut) * 1000)) ms ; port \(port) ; etat \(pont.etat())")
                // 1. une vraie conversation, comme l'appli
                let client = ClientIAPersonne.creer(pont: pont)
                func demande(_ texte: String) throws -> DemandeConversation {
                    try DemandeConversation(langue: .fr, conversationId: DemandeConversation.identifiantNeuf(), messages: [MessageConversation(role: .personne, texte: texte)])
                }
                var morceaux = 0, caracteres = 0
                for await element in try await client.converser(try demande("Bonjour, ceci est un essai du pont.")) {
                    switch element {
                    case .identifiant: dire("identifiant recu")
                    case .texte(let t): morceaux += 1; caracteres += t.count
                    case .issue(let i): dire("issue \(i) apres \(morceaux) morceaux, \(caracteres) caracteres")
                    }
                }
                // 2. la même requête SANS le jeton du pont : le pont doit la refuser
                var adresse = URLComponents()
                adresse.scheme = "http"; adresse.host = "127.0.0.1"; adresse.port = port; adresse.path = ClientIAPersonne.chemin
                var requete = URLRequest(url: adresse.url!)
                requete.httpMethod = "POST"
                requete.setValue("application/json", forHTTPHeaderField: "Content-Type")
                requete.httpBody = try demande("sans jeton").corps
                let (corps, reponse) = try await URLSession(configuration: .ephemeral).data(for: requete)
                dire("sans jeton : statut \((reponse as? HTTPURLResponse)?.statusCode ?? -1) ; \(String(decoding: corps.prefix(80), as: UTF8.self))")
                // 3. une coupure en route : on ferme le pont pendant le flux
                var recus = 0
                var derniere: IssueConversation?
                for await element in try await client.converser(try demande("Raconte-moi quelque chose de long.")) {
                    switch element {
                    case .texte: recus += 1; if recus == 1 { pont.fermer(); dire("pont ferme en plein flux") }
                    case .issue(let i): derniere = i
                    case .identifiant: break
                    }
                }
                dire("apres la coupure : issue \(String(describing: derniere)) ; port \(String(describing: pont.port))")
            } catch {
                dire("ERREUR \(error)")
            }
            pont.fermer()
            dire("fin")
            exit(0)
        }
    }
}
#endif
