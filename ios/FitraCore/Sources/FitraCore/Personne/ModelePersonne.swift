import Foundation
import Observation

/// Le chemin « personne » côté écran : relier cet appareil à l'ordinateur de la personne par le pont réseau, et dire où l'on en est. Il ne décide rien du
/// réseau : le pont le fait. Ici, seulement les gestes (relier avec un code, délier) et le cycle de vie.
/// - RIEN ne démarre sans un geste de la personne (un code scanné ou collé), sauf la REPRISE, avec le même code, au premier plan ;
/// - le code est donné au pont TEL QUEL : on ne le découpe pas, on n'en lit aucun champ ;
/// - le code, une clé d'association, est gardé dans le coffre (le Trousseau), jamais en clair sur le disque, et seulement après un démarrage réussi ;
/// - le pont ne tourne que l'appli au premier plan : il se FERME en arrière-plan et rouvre au retour, avec le même code. Un flux coupé est une
///   « réponse interrompue » (le client le dit déjà), jamais relancée seule.
@MainActor @Observable
public final class ModelePersonne {
    /// Le verrou de l'appareil devant le chemin « personne » : décision du propriétaire, visage ou empreinte, sinon le code de l'appareil ; sans aucun code, fermé.
    public enum EtatDuVerrou: Equatable, Sendable {
        /// Fermé : le pont ne démarre pas, rien ne s'ouvre.
        case ferme
        /// La fenêtre du système est ouverte.
        case enCours
        case ouvert
        /// L'appareil n'a aucun verrou : le chemin reste fermé (« Active un code sur ton iPhone pour parler à ton IA »).
        case sansCode
    }

    public enum Ecran: Equatable, Sendable {
        /// Pas encore relié : l'écran demande un code (scan ou collage).
        case aucune
        /// Le pont démarre (jusqu'à plus d'une minute).
        case enCours
        /// Le pont tourne mais l'ordinateur n'a pas encore dit OUI à ce téléphone (« Dis oui sur ton Mac ») : rien n'est envoyé tant qu'il attend.
        case attenteDuOui
        /// Le pont tourne et l'ordinateur est d'accord : la conversation est ouverte.
        case prete
        /// Le pont est fermé (l'appli était en arrière-plan, ou vient de s'ouvrir) : il rouvre au premier plan avec le même code.
        case endormie
        case erreur(ErreurPont)
    }

    public private(set) var ecran: Ecran
    public private(set) var verrou: EtatDuVerrou = .ferme

    @ObservationIgnored private let pont: any PontReseau
    @ObservationIgnored private let dossier: URL
    @ObservationIgnored private let code: any StockageQR
    @ObservationIgnored private let coffre: any CoffreDeSecrets
    @ObservationIgnored private let fabrique: @Sendable (Int) throws -> any TransportFlux
    @ObservationIgnored private let pause: @Sendable () async -> Void
    @ObservationIgnored private let verrouLocal: any VerrouLocal
    @ObservationIgnored private var enArrierePlan = false
    @ObservationIgnored private let maintenant: @Sendable () -> Date
    /// Quand l'appli a quitté le premier plan, verrou ouvert : la règle des 5 minutes d'absence part de là.
    @ObservationIgnored private var departEnArrierePlan: Date?
    /// Le verrou d'empreinte du COCKPIT, ouvert en natif (VerrouDuCockpit) : la clé du Secure Enclave, l'id au coffre, le magasin de cookies de la
    /// WebView. `nil` seulement sans clé ni magasin (les essais du chemin « personne » qui ne touchent pas la coquille).
    public let verrouDuCockpit: VerrouDuCockpit?
    /// Le dernier code essayé, en mémoire seulement : « Réessayer » après une panne de réseau n'oblige pas à le scanner de nouveau.
    @ObservationIgnored private var dernierEssai: String?

    /// Avec un code gardé d'une ouverture précédente, l'écran commence « endormi » : le pont rouvrira au premier plan.
    /// `fabrique` : le transport vers le port du pont (celui de la boucle locale ; les essais en donnent un faux).
    /// `pause` : l'attente entre deux lectures de l'état du pont pendant « Dis oui sur ton Mac » (2 s ; les essais la raccourcissent).
    public init(pont: any PontReseau, dossier: URL, code: any StockageQR, coffre: any CoffreDeSecrets, verrou: any VerrouLocal,
                fabrique: @escaping @Sendable (Int) throws -> any TransportFlux = { try TransportFluxURLSession.boucleLocale(port: $0) },
                pause: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(2)) },
                cleDuVerrou: (any CleDuVerrou)? = nil, cookiesDeLaPage: (any CookiesDeLaPage)? = nil, maintenant: @escaping @Sendable () -> Date = { Date() }) {
        self.pont = pont; self.dossier = dossier; self.code = code; self.coffre = coffre; self.fabrique = fabrique; self.pause = pause; self.verrouLocal = verrou
        self.maintenant = maintenant
        if let cleDuVerrou, let cookiesDeLaPage {
            // le protocole du verrou passe par le PONT : le transport vers le port de l'origine, le seul X-Fitra-Pont du pont
            verrouDuCockpit = VerrouDuCockpit(protocole: ProtocoleDuVerrou.parLePont(pont, fabrique: fabrique), cle: cleDuVerrou,
                                              memoire: MemoireDuVerrouDansLeCoffre(coffre: coffre), cookies: cookiesDeLaPage)
        } else {
            verrouDuCockpit = nil
        }
        self.ecran = code.lire() == nil ? .aucune : .endormie
    }

    /// Au plus 300 lectures (10 minutes) : au-delà, l'ordinateur est dit injoignable et « Réessayer » reprend avec le même code.
    public static let attentesMax = 300
    /// La règle du propriétaire (comme Android) : la preuve d'ouverture (Face ID, Touch ID ou le code) UNE fois, puis seulement après plus de 5 minutes d'absence.
    public static let absenceMax: TimeInterval = 300

    /// Le port 127.0.0.1 du pont, quand il tourne.
    public var port: Int? { pont.port }

    /// La conversation avec SON IA : seulement avec le pont ouvert (sinon rien à dire). Pas d'accord à demander, pas de signalement.
    public func modeleDeConversation(langues: [String]) -> ModeleConversation? {
        guard ecran == .prete, pont.port != nil else { return nil }
        return ModeleConversation.pourMonIA(client: ClientIAPersonne.creer(pont: pont, fabrique: fabrique), langues: langues)
    }

    /// Ce que le pont dit de lui (pour l'écran d'état).
    public func etatDuPont() -> EtatPont { pont.etat() }

    /// La coquille du cockpit (spec-coquille-cockpit-mobile.md) : SEULEMENT pont ouvert, donc après le verrou de l'appareil. Elle charge le cockpit du Mac par
    /// le mandataire de CE pont.
    public func modeleDeCoquille(amorcage: any AmorcageDuMandataire, nettoyeur: any NettoyeurDuWeb) -> ModeleCoquille? {
        guard ecran == .prete, pont.port != nil else { return nil }
        return ModeleCoquille(pont: pont, amorcage: amorcage, nettoyeur: nettoyeur, verrou: verrouDuCockpit, appliOuverte: { [weak self] in self?.verrou == .ouvert })
    }

    /// Ce que « Parler à mon IA » ouvre.
    public enum Parler {
        case coquille(ModeleCoquille)
        case conversation(ModeleConversation)
    }

    /// « Parler à mon IA » (décision du propriétaire, spec §1.11 a) : la COQUILLE du cockpit, sur /parler, comme l'appli du cockpit. La conversation native ne
    /// reste qu'en SECOURS : le pont est ouvert, mais son mandataire ne sait pas amorcer la page. Sans pont ouvert : rien. (La montre garde la sienne.)
    public func parler(amorcage: any AmorcageDuMandataire, nettoyeur: any NettoyeurDuWeb, langues: [String]) -> Parler? {
        if let c = modeleDeCoquille(amorcage: amorcage, nettoyeur: nettoyeur), c.peutOuvrir { return .coquille(c) }
        return modeleDeConversation(langues: langues).map(Parler.conversation)
    }

    /// Attend que le pont soit rouvert (`fois` lectures, `pause` entre deux), SANS rien relancer : c'est l'appli qui le rouvre au retour au premier plan,
    /// avec le verrou. Vrai : prêt. Faux : en panne, sans code, ou toujours fermé à la fin de l'attente.
    public func attendreLePont(fois: Int = 800, pause: Duration = .milliseconds(100)) async -> Bool {
        for _ in 0..<max(1, fois) {
            switch ecran {
            case .prete: return pont.port != nil
            case .aucune, .erreur: return false
            case .enCours, .attenteDuOui, .endormie: try? await Task.sleep(for: pause)
            }
        }
        return ecran == .prete && pont.port != nil
    }

    /// Le client que l'iPhone prête à la MONTRE : celui du chemin « personne », SEULEMENT pont ouvert (sinon la montre est priée d'ouvrir Fitra).
    public func clientPourLaMontre() -> (any ClientConversation)? {
        guard ecran == .prete, pont.port != nil else { return nil }
        return ClientIAPersonne.creer(pont: pont, fabrique: fabrique)
    }

    /// Le relais qui écoute la montre et lui prête le client du chemin « personne » tant que le pont tourne.
    public func relaisPourLaMontre(passerelle: any PasserelleMessages) -> RelaisMontre {
        RelaisMontre(passerelle: passerelle, client: { [self] in await self.clientPourLaMontre() })
    }

    /// « Réessayer » avec le code gardé : seulement après une panne qui n'exige pas un nouveau code.
    public var peutReessayer: Bool {
        guard case .erreur(let e) = ecran else { return false }
        return !e.exigeUnNouveauCode && (dernierEssai != nil || code.lire() != nil)
    }

    // MARK: - le verrou de l'appareil

    /// Demande le verrou de l'appareil (visage, empreinte, sinon le code). Rend vrai s'il est ouvert. Sans aucun verrou sur l'appareil : `sansCode`, fermé.
    /// Une seule fenêtre à la fois : un second appel pendant qu'elle est ouverte rend faux.
    @discardableResult
    public func deverrouiller() async -> Bool {
        expirerSiAbsent()
        switch verrou {
        case .ouvert: return true
        case .enCours: return false
        case .ferme, .sansCode: break
        }
        guard verrouLocal.possedeUnVerrou() else { verrou = .sansCode; return false }
        verrou = .enCours
        let reussi = await verrouLocal.verifier(raison: TextesPersonne.raisonDuVerrou)
        verrou = reussi ? .ouvert : .ferme
        return reussi
    }

    /// « Confirmer que c'est moi » : la clé du Secure Enclave a refusé de signer (sa preuve est trop vieille) ; la preuve est VRAIMENT redemandée, même
    /// verrou ouvert, et l'ancienne oubliée.
    @discardableResult
    public func redemanderLaPreuve() async -> Bool {
        guard verrou != .enCours else { return false }
        if verrou == .ouvert { verrou = .ferme; verrouLocal.oublierLaPreuve() }
        departEnArrierePlan = nil
        return await deverrouiller()
    }

    /// Plus de 5 minutes d'absence : le verrou se referme, et sa preuve est oubliée (le Secure Enclave ne signera plus avec elle).
    private func expirerSiAbsent() {
        guard let depart = departEnArrierePlan, maintenant().timeIntervalSince(depart) > Self.absenceMax else { return }
        departEnArrierePlan = nil
        if verrou == .ouvert { verrou = .ferme; verrouLocal.oublierLaPreuve() }
    }

    // MARK: - les gestes

    /// Le geste « Relier » avec le texte du code (scanné ou collé). Rend la main quand le pont a démarré, ou n'a pas pu.
    public func relier(qr: String) async {
        guard ecran != .enCours, ecran != .attenteDuOui else { return }
        guard !qr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { ecran = .erreur(.qrInvalide); return }
        guard await deverrouiller() else { return }         // le chemin ne s'ouvre pas sans la réussite du verrou
        guard ecran != .enCours, ecran != .attenteDuOui else { return }
        await lancer(code: qr, neuf: true)
    }

    /// Le code COLLÉ : les blancs et retours à la ligne autour (un collage en apporte souvent) sont retirés, rien d'autre.
    public func relierDepuisLeCollage(_ texte: String) async { await relier(qr: texte.trimmingCharacters(in: .whitespacesAndNewlines)) }

    /// « Réessayer » : le même code que la dernière fois.
    public func reessayer() async {
        guard peutReessayer, let essai = dernierEssai ?? code.lire() else { return }
        guard await deverrouiller() else { return }
        await lancer(code: essai, neuf: code.lire() != essai)
    }

    /// « Délier cet ordinateur » : le pont se ferme, le code et toutes les clés du pont sont effacés, le dossier est vidé. L'ordinateur, lui, retire cet
    /// appareil de sa table (« J'ai perdu cet appareil » dans Mon espace).
    public func oublier() {
        pont.fermer()
        verrouDuCockpit?.oublier()
        try? code.effacer()
        try? coffre.toutEffacer()
        try? DossierDuPont.vider(dossier)
        dernierEssai = nil
        ecran = .aucune
    }

    // MARK: - le cycle de vie

    /// L'appli quitte le premier plan : le pont se ferme (iOS suspend l'appli, un pont ouvert n'y survivrait pas). Le code est gardé.
    public func passerEnArrierePlan() {
        enArrierePlan = true
        // l'appli quitte l'écran : le verrou RESTE ouvert 5 minutes (règle du propriétaire) ; au-delà, il faudra le rouvrir
        if verrou == .ouvert, departEnArrierePlan == nil { departEnArrierePlan = maintenant() }
        switch ecran {
        case .prete:
            pont.fermer()
            ecran = .endormie
        case .attenteDuOui:
            pont.fermer()
            ecran = .endormie
        case .aucune, .enCours, .endormie, .erreur:
            break       // `enCours` : le démarrage en cours se fermera de lui-même en finissant
        }
    }

    /// L'appli revient au premier plan (ou vient de s'ouvrir) : le pont rouvre avec le même code.
    public func revenirAuPremierPlan() async {
        enArrierePlan = false
        expirerSiAbsent()
        departEnArrierePlan = nil
        guard ecran == .endormie else { return }
        guard await deverrouiller() else { return }         // l'appli s'ouvre : le verrou d'abord, le pont ensuite
        guard ecran == .endormie else { return }
        await reprendre()
    }

    // MARK: - le détail

    private func reprendre() async {
        guard ecran != .enCours else { return }
        // un code qui n'a pas pu être gardé (Trousseau refusé) ne se rouvre pas : on repart de l'écran du code
        guard let garde = code.lire() else { ecran = .aucune; return }
        await lancer(code: garde, neuf: false)
    }

    /// Le Mac doit avoir dit OUI à ce téléphone avant qu'on lui parle : tant que l'état du pont dit `en_attente`, on affiche « Dis oui sur ton Mac » et RIEN
    /// n'est envoyé (le premier envoi d'une nouvelle liaison partait trop tôt et était refusé). Une réponse vide ou `autorise` ouvre le chemin.
    private func attendreLeOui() async {
        var lectures = 0
        while true {
            switch pont.etat().appareil {
            case "en_attente":
                guard lectures < Self.attentesMax else {
                    pont.fermer()
                    ecran = .erreur(.pairInjoignable)
                    return
                }
                lectures += 1
                ecran = .attenteDuOui
                await pause()
                guard ecran == .attenteDuOui else { return }        // la personne a annulé, ou l'appli est partie : plus rien à attendre
            case "revoque":
                pont.fermer()
                try? code.effacer()
                ecran = .erreur(.appareilRevoque)
                return
            default:
                ecran = .prete
                return
            }
        }
    }

    private func lancer(code texte: String, neuf: Bool) async {
        ecran = .enCours
        dernierEssai = texte
        do {
            // le port PRÉFÉRÉ : celui que le pont a rendu la dernière fois ; on garde celui qu'il rend (un repli compris), jamais celui qu'on a demandé
            let garde = PortGardeDansLeCoffre(coffre: coffre)
            let port = try await pont.demarrer(qr: texte, dossier: dossier, portPrefere: garde.lire() ?? 0)
            if port != garde.lire() { try? garde.ranger(port) }
            if neuf { try? code.ranger(texte) }
            dernierEssai = nil
            if enArrierePlan {
                pont.fermer()
                ecran = .endormie       // le démarrage a fini pendant que l'appli partait : on ne laisse rien ouvert
            } else {
                await attendreLeOui()
            }
        } catch let e as ErreurPont {
            pont.fermer()
            // un code qui ne vaut plus (expiré, usé, autre Mac, illisible) ne sert plus à rien : on le retire, la personne en scanne un neuf
            if e.exigeUnNouveauCode { try? code.effacer() }
            ecran = .erreur(e)
        } catch {
            pont.fermer()
            ecran = neuf ? .aucune : .endormie      // le démarrage a été annulé : rien n'est dit, rien ne reste ouvert
        }
    }
}

/// Un transport qui n'atteint rien (le port du pont n'a pas donné de transport) : toute requête du verrou est « injoignable ».
struct TransportSansPont: TransportFlux {
    func ouvrir(_ requete: RequeteHttp) async throws -> ReponseEnFlux { throw ErreurReseau.injoignable }
}
