#if DEBUG
import FitraCore
import Foundation
import SwiftUI
import UIKit
import WebKit

/// LA PREUVE DU COOKIE DE LA COQUILLE, sur le simulateur : `-preuve-coquille env [-vers <chemin de la page de test>]`, le QR d'essai dans la variable
/// d'environnement FITRA_PREUVE_QR (`SIMCTL_CHILD_FITRA_PREUVE_QR=… xcrun simctl launch …` : le QR en ARGUMENT faisait refuser le lancement, « No such
/// process », rapport C §35) ; avec FITRA_PREUVE_CODE (le code à 6 chiffres tiré sur le Mac d'essai), il ouvre aussi le verrou du cockpit EN NATIF, avec
/// une clé LOGICIELLE (le simulateur n'a pas de Secure Enclave). EN ESSAI SEULEMENT (Debug) : il n'existe pas dans l'App Store (garde
/// `PreuveCoquilleSourcesTests`, avec ses témoins).
/// Il démarre le pont avec ce QR (un pont d'ESSAI), ouvre la VRAIE vue de la coquille (`WebCockpit` : sa configuration, ses règles, le vrai amorçage par
/// le pont) sur la page demandée, PAR-DESSUS l'appli, puis écrit dans le conteneur de l'appli (`Library/Caches/fitra-preuve/cookie.txt`) et sur sa
/// sortie le NOM du cookie `fitra_pont` et ses réglages (HttpOnly, SameSite, domaine, chemin), JAMAIS sa valeur. Le code et le jeton ne sont jamais écrits.
/// Avec `-capture personne` : le vrai écran « Mon ordinateur », pour la capture (voir `montrerLEcranPersonne`).
/// Il ne fait aucun geste de la personne : aucun compte, aucune liaison gardée (le pont d'essai a son propre dossier), rien n'est délié.
enum EssaiCoquille {
    static var qr: String? { PreuveDuCookie.qr(arguments: ProcessInfo.processInfo.arguments, environnement: ProcessInfo.processInfo.environment) }
    static var code: String? { PreuveDuCookie.code(environnement: ProcessInfo.processInfo.environment) }
    static var vers: String { ArgumentsEssai.argument("-vers") ?? "/parler" }
    /// Le temps laissé à la page pour son fetch et ses événements, après le cookie (le script prend la photo de l'écran après « fin »).
    static let tempsDeLaPage: Duration = .seconds(20)
    @MainActor private static var fenetre: UIWindow?

    static func fichier() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return caches.appendingPathComponent("fitra-preuve", isDirectory: true).appendingPathComponent("cookie.txt")
    }

    static func dire(_ ligne: String) {
        FileHandle.standardError.write(Data("\(ligne)\n".utf8))
        guard let f = fichier() else { return }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        let avant = (try? Data(contentsOf: f)) ?? Data()
        try? (avant + Data("\(ligne)\n".utf8)).write(to: f, options: .atomic)
    }

    /// `fabriquerPont` vient de l'essai du pont (le fichier du vrai pont) : lui seul connaît le framework réseau.
    static func siDemande(fabriquerPont: @escaping @Sendable () -> any PontReseau) {
        if ArgumentsEssai.argument("-capture") == "personne" { Task { @MainActor in await montrerLEcranPersonne() } }
        guard let qr else { return }
        if let f = fichier() { try? FileManager.default.removeItem(at: f) }
        Task { @MainActor in await jouer(qr: qr, pont: fabriquerPont()) }
    }

    @MainActor private static func jouer(qr: String, pont: any PontReseau) async {
        let m = PreuveDuCookie.marque
        dire("\(m) debut vers=\(vers)")
        await NettoyeurWebKit().effacer()                    // un ancien cookie ne compte pas
        let avant = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        dire("\(m) magasin vide au depart : \(avant.isEmpty)")
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent("fitra-pont-essai-coquille", isDirectory: true)
        try? DossierDuPont.preparer(dossier)
        do {
            let debut = ContinuousClock.now
            let port = try await pont.demarrer(qr: qr, dossier: dossier)
            dire("\(m) pont demarre en \(debut.duration(to: .now).components.seconds) s ; port \(port)")
        } catch {
            dire("\(m) erreur pont \(error)")
            dire(PreuveDuCookie.fin)
            return
        }
        // avec le code du Mac : le VERROU DU COCKPIT en natif (une clé logicielle : pas de Secure Enclave au simulateur), puis la page
        var verrou: VerrouDuCockpit?
        if let code {
            verrou = VerrouDuCockpit(protocole: ProtocoleDuVerrou.parLePont(pont), cle: CleLogicielleDuVerrou(), memoire: MemoireDuVerrouEnMemoire(),
                                     cookies: CookiesWebKit())
        }
        let modele = ModeleCoquille(pont: pont, amorcage: AmorcageParLePont(), nettoyeur: NettoyeurWebKit(), vers: vers, verrou: verrou)
        modele.ouvrir()
        if case .verrouDuCockpit = modele.ecran, let code {
            await modele.avancerLeVerrou()
            dire("\(m) verrou \(Self.nom(modele.verrouDuCockpit?.etat))")
            if case .nonAssocie? = modele.verrouDuCockpit?.etat { await modele.associer(code: code, nom: VerrouDuCockpit.nomDeLAppli) }
            dire("\(m) verrou apres le code \(Self.nom(modele.verrouDuCockpit?.etat))")
            let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
            for l in PreuveDuCookie.lignes(cookies, nom: ProtocoleDuVerrou.nomCookie) { dire(l) }
        }
        guard case .ouverte = modele.ecran else { dire("\(m) erreur amorcage refuse"); dire(PreuveDuCookie.fin); return }
        guard await montrer(EssaiCoquilleVue(modele: modele)) else { dire("\(m) erreur aucune scene"); dire(PreuveDuCookie.fin); return }
        dire("\(m) coquille ouverte")
        var cookies: [HTTPCookie] = []
        for _ in 0..<60 {
            cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
            if cookies.contains(where: { $0.name == ContratDuMandataire.nomDuCookie }) { break }
            try? await Task.sleep(for: .seconds(1))
        }
        for l in PreuveDuCookie.lignes(cookies) { dire(l) }
        try? await Task.sleep(for: tempsDeLaPage)
        cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        for l in PreuveDuCookie.lignes(cookies) { dire("\(l) (apres la page)") }
        dire("\(m) ecran \(modele.ecran == .retourALaLiaison ? "retour a la liaison" : "coquille")")
        dire(PreuveDuCookie.fin)
    }

    /// Le NOM de l'état du verrou (jamais une valeur) : « deverrouille », « nonAssocie », « echec » suivi de l'erreur…
    static func nom(_ e: VerrouDuCockpit.Etat?) -> String {
        switch e {
        case .aVerifier?: "aVerifier"
        case .nonAssocie?: "nonAssocie"
        case .verrouille?: "verrouille"
        case .deverrouille?: "deverrouille"
        case .echec(let erreur, _)?: "echec \(erreur.rawValue)"
        case nil: "absent"
        }
    }

    /// La capture « liaison par QR » (`-capture personne`, accord de la coordination) : le VRAI écran « Mon ordinateur » (`PersonneView`) avec le VRAI modèle
    /// de l'appli, par-dessus l'appli, sans compte. Aucune donnée inventée (règle 2.3.1) : le verrou de l'appareil est fermé, comme à l'ouverture.
    @MainActor private static func montrerLEcranPersonne() async {
        if await montrer(PersonneView(modele: ServicesPersonne.modelePersonne())) { FileHandle.standardError.write(Data("FITRA_CAPTURE personne\n".utf8)) }
    }

    /// La coquille par-dessus l'appli, dans sa propre fenêtre (le point d'entrée et l'écran de l'appli ne sont pas touchés).
    @MainActor private static func montrer<V: View>(_ vue: V) async -> Bool {
        for _ in 0..<20 {
            if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                let w = UIWindow(windowScene: scene)
                w.rootViewController = UIHostingController(rootView: vue)
                w.windowLevel = .alert + 1
                w.makeKeyAndVisible()
                fenetre = w
                return true
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return false
    }
}

/// L'id du verrou de l'ESSAI : en mémoire seulement (l'essai ne garde rien au Trousseau de l'appli).
final class MemoireDuVerrouEnMemoire: MemoireDuVerrou, @unchecked Sendable {
    private let v = NSLock(); private var _id: String?
    func id() -> String? { v.withLock { _id } }
    func garder(_ id: String) { v.withLock { _id = id } }
    func oublier() { v.withLock { _id = nil } }
}

/// La vraie vue de la coquille, sans la barre de l'écran « personne » : la WebView et ses règles, rien d'autre.
struct EssaiCoquilleVue: View {
    let modele: ModeleCoquille
    var body: some View {
        switch modele.ecran {
        case .ouverte(let origine, let requete, let chargement):
            WebCockpit(origine: origine, requete: requete, chargement: chargement, modele: modele, lienExterne: { _ in }, telecharge: { _ in })
        default:
            Text(verbatim: modele.ecran == .retourALaLiaison ? "retour a la liaison" : "coquille en attente")
        }
    }
}
#endif
