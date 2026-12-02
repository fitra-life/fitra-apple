import FitraCore
import Security
import SwiftUI

@main
struct FitraApp: App {
    init() {
        #if DEBUG
        EssaiTrousseau.siDemande()
        EssaiPont.siDemande()
        EssaiDemo.siDemande()
        #endif
    }

    var body: some Scene {
        WindowGroup { RacineView().introDeLaPremiereOuverture() }
    }
}

/// Bienvenue, puis la connexion (le code du service, la question, l'état relié). La v1 est sans Santé : plus d'écran des capteurs.
struct RacineView: View {
    enum Etape: String { case bienvenue, connexion }

    @State private var etape: Etape
    @State private var modele = Services.modeleConnexion(plateforme: "ios", nom: "iPhone")
    @State private var personne = ServicesPersonne.modelePersonne()
    @State private var relais: RelaisMontre?
    @Environment(\.scenePhase) private var phase
    /// Le réglage « Langue » (toute l'appli est en fr, en et ar) : il choisit le catalogue, la direction et la locale de TOUTE l'appli.
    @AppStorage(LangueDeLAppli.cle) private var cleLangue = ReglageLangue.automatique.cle

    init() {
        // En essai (Debug) : `-etape connexion` ouvre directement un écran, pour les captures.
        _etape = State(initialValue: Etape(rawValue: ArgumentsEssai.argument("-etape") ?? "") ?? .bienvenue)
    }

    var body: some View {
        let langue = LangueDeLAppli.effective(.depuisCle(cleLangue))
        // le catalogue AVANT que les écrans ne se dessinent (ils lisent Chaines dans leur body) ; `.id` les redessine tous quand la langue change,
        // sans toucher aux modèles gardés ici (la connexion, la personne, le relais de la montre)
        let _ = LangueDeLAppli.installer(langue)
        Group {
            switch etape {
            case .bienvenue: BienvenueView { etape = .connexion }
            case .connexion: ConnexionView(modele: modele, personne: personne)
            }
        }
        .id(langue)
        .environment(\.layoutDirection, langue.droiteAGauche ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: langue.code))
        // Le pont réseau ne tourne que l'appli au premier plan : il se ferme en arrière-plan, et rouvre avec le même code au retour (ou à l'ouverture).
        .task { await personne.revenirAuPremierPlan() }
        // la montre parle à l'IA de l'ordinateur PAR CET iPhone : le relais écoute la montre, et ne lui prête le pont que tant qu'il tourne
        .task {
            PasserelleWatchConnectivity.partagee.activer()
            let r = personne.relaisPourLaMontre(passerelle: PasserelleWatchConnectivity.partagee)
            r.demarrer()
            relais = r
        }
        .onChange(of: phase) { _, nouvelle in
            switch nouvelle {
            case .background: personne.passerEnArrierePlan()
            case .active: Task { await personne.revenirAuPremierPlan() }
            default: break
            }
        }
    }
}

#if DEBUG
/// Preuve du VRAI Trousseau, DANS l'appli (le processus de test n'en a pas le droit : -34018). Seulement en essai (Debug).
///  - `-essai trousseau` : relit la clé d'essai, ou la crée UNE fois ; tente de la remplacer (doit être refusé) ; relit les
///    attributs posés par le système. Lancé deux fois : la clé publique doit être IDENTIQUE à la relance.
///  - `-essai trousseau-effacer` : efface la clé d'essai et vérifie qu'elle a disparu.
/// Tout sort sur la sortie d'erreur ; la graine, elle, n'est JAMAIS écrite (on ne montre que la clé publique).
/// Un service d'essai à part : l'identité réelle de l'appli n'est pas touchée.
enum EssaiTrousseau {
    static func siDemande() {
        guard let mode = ArgumentsEssai.argument("-essai"), mode.hasPrefix("trousseau") else { return }       // « pont » et « demo » ont leurs propres essais
        func dire(_ ligne: String) { FileHandle.standardError.write(Data("FITRA_ESSAI \(ligne)\n".utf8)) }
        let service = "life.fitra.app.essai"
        let trousseau = TrousseauGraine(service: service)
        do {
            if mode == "trousseau-effacer" {
                try trousseau.effacer()
                dire("effacee ; relecture : \(try trousseau.lire() == nil ? "absente" : "ENCORE PRESENTE")")
                return
            }
            let existait = try trousseau.lire() != nil
            let cle = try CleAppareil.chargerOuCreer(dans: trousseau)
            dire("cle \(existait ? "RELUE" : "CREEE") ; publique = \(Encodage.b64u(cle.clePublique()))")
            do {
                try trousseau.ranger(Data(repeating: 7, count: 32))
                dire("REMPLACEMENT ACCEPTE : DEFAUT")
            } catch ErreurTrousseau.dejaPresente {
                dire("remplacement refuse : dejaPresente")
            }
            let apres = try CleAppareil.chargerOuCreer(dans: trousseau)
            dire("apres la tentative : meme cle = \(apres.clePublique() == cle.clePublique())")
            var resultat: CFTypeRef?
            let requete: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                             kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitOne]
            if SecItemCopyMatching(requete as CFDictionary, &resultat) == errSecSuccess, let attributs = resultat as? [String: Any] {
                dire("accessibilite = \(attributs[kSecAttrAccessible as String] ?? "?") ; synchronisable = \(attributs[kSecAttrSynchronizable as String] ?? "absent")")
            }
        } catch {
            dire("ERREUR \(error)")
        }
    }
}

/// Preuve de la conversation de DÉMONSTRATION de bout en bout, avec le VRAI compte (https://api.fitra.life) et la vraie IA (https://coeur.fitra.life) : `-essai demo`.
/// Il crée le lien (le code court sort sur stderr), sonde jusqu'à l'approbation (faite par l'API avec le compte de revue, 5 minutes au plus), CONFIRME tout seul
/// (« c'est bien toi : oui ») et ACCEPTE tout seul l'accord de l'IA tierce : ces deux gestes sont ceux de la PERSONNE, ils n'existent QUE dans ce mode d'essai de
/// débogage (absent de Release), jamais dans l'appli livrée. Puis il envoie « Bonjour, c'est un essai. » par la stratégie « démo » et dit le temps du premier texte
/// et celui de la réponse complète. Il ne délie PAS (la suppression se fait depuis le site) et n'écrit ni jeton ni clé.
@MainActor
enum EssaiDemo {
    static let delaiMaxSecondes = 300

    static func siDemande() {
        guard ArgumentsEssai.argument("-essai") == "demo" else { return }
        Task { @MainActor in await jouer() }
    }

    private static func dire(_ ligne: String) { FileHandle.standardError.write(Data("FITRA_ESSAI_DEMO \(ligne)\n".utf8)) }

    private static func millisecondes(depuis debut: ContinuousClock.Instant) -> Int {
        let d = debut.duration(to: .now).components
        return Int(d.seconds) * 1_000 + Int(d.attoseconds / 1_000_000_000_000_000)
    }

    private static func jouer() async {
        let connexion = Services.modeleConnexion(plateforme: "ios", nom: "iPhone")
        await connexion.ouvrir()
        if case .reliee = connexion.ecran {
            dire("deja_relie")
        } else {
            if case .question = connexion.ecran {} else {
                await connexion.relier()
                guard case .code(let code) = connexion.ecran else { dire("erreur lien \(connexion.ecran)"); exit(0) }
                dire("code \(code.code)")
                // l'approbation vient de l'API (compte de revue) : le sondage du modèle tourne, on attend au plus 5 minutes
                for _ in 0..<delaiMaxSecondes {
                    if case .question = connexion.ecran { break }
                    if case .code = connexion.ecran { try? await Task.sleep(for: .seconds(1)); continue }
                    break
                }
            }
            guard case .question = connexion.ecran else { dire("erreur approbation \(connexion.ecran)"); exit(0) }
            await connexion.repondre(oui: true)
            guard case .reliee = connexion.ecran else { dire("erreur confirmation \(connexion.ecran)"); exit(0) }
        }
        guard let pilote = connexion.pilote else { dire("erreur pilote"); exit(0) }
        let stockage: any StockageAccord = (try? AccordDansUnFichier.parDefaut()) ?? AccordEnMemoireVolatile()
        AccordIATierce(stockage: stockage).donner(pour: .demo)
        do {
            let client = try ClientIADemo.creer(fournisseur: pilote, horloge: pilote.horloge)
            let demande = try DemandeConversation(langue: .fr, conversationId: DemandeConversation.identifiantNeuf(),
                                                  messages: [MessageConversation(role: .personne, texte: "Bonjour, c'est un essai.")])
            let debut = ContinuousClock.now
            var morceaux = 0, caracteres = 0
            var issue: IssueConversation?
            for await element in try await client.converser(demande) {
                switch element {
                case .texte(let t):
                    if morceaux == 0 { dire("premier_texte \(millisecondes(depuis: debut))") }
                    morceaux += 1; caracteres += t.count
                case .issue(let i): issue = i
                case .identifiant: break
                }
            }
            if case .complete? = issue { dire("complete \(millisecondes(depuis: debut)) \(morceaux) \(caracteres)") } else { dire("erreur issue \(String(describing: issue))") }
        } catch {
            dire("erreur \(error)")
        }
        // on ne délie PAS : la suppression se fait depuis le site
        dire("fin")
        exit(0)
    }
}
#endif
