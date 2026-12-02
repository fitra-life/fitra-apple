import Foundation
import Observation

/// Un message de la conversation, tel que l'écran le montre.
public struct MessageAffiche: Identifiable, Equatable, Sendable {
    public enum Etat: Equatable, Sendable {
        /// Le message de la personne, parti.
        case envoye
        /// La réponse arrive.
        case enCours
        case complet
        /// La réponse s'est arrêtée parce qu'elle avait atteint sa longueur maximale.
        case coupeParLaLongueur
        /// Le flux s'est coupé en route : on garde ce qui est arrivé, la personne décide de réessayer.
        case interrompu
        /// La personne a arrêté la réponse.
        case arrete
        /// Le service a retenu la réponse.
        case retenu
        case limiteAtteinte(reessayerApres: Int?)
        case enErreur(CodeErreurReponse, reessayer: Bool, reessayerApres: Int?)
    }

    public let id: Int
    public let role: RoleMessage
    public var texte: String
    public var etat: Etat
    /// L'identifiant de la réponse donné par le service (pour la signaler).
    public var identifiantReponse: String?
    /// Les pièces envoyées avec ce message (la personne) : leur aperçu, et, pour le DERNIER message seulement, leur fichier (« Réessayer » les renvoie).
    public var pieces: [PieceJointe] = []
}

/// L'écran de conversation, sans interface : l'état, et ce que fait chaque geste.
/// - RIEN n'est envoyé sans un geste de la personne (`envoyer`, `reessayer`) : aucune relance seule, jamais ;
/// - RIEN n'est gardé sur le disque : la conversation vit dans ce modèle, en mémoire, et disparaît avec lui (l'accord est la seule chose retenue, par son
///   nom, ailleurs : `StockageAccord`) ;
/// - AVANT le premier message, l'accord qui nomme l'IA tierce (5.1.2(i)) ; sans lui, rien ne part ;
/// - « Arrêter et signaler » envoie à la fois le signalement et l'effacement : plus rien ne part pour cette conversation.
@MainActor @Observable
public final class ModeleConversation {
    public enum Ecran: Equatable {
        /// Il faut d'abord l'accord qui nomme l'IA tierce.
        case accordRequis
        case pret
        case enCours
        /// Le texte contient ce que la démonstration n'envoie pas : il reste dans le champ, rien n'est parti.
        case refuse([MotifRefus])
        /// La conversation n'a pas pu s'ouvrir (avant le flux).
        case erreur(ErreurConversation)
        case messageTropLong
        /// Vingt messages, ou 32 Kio : il faut une nouvelle conversation.
        case conversationPleine
        case signalementEnvoye
        case signalementEnEchec(ErreurConversation)
        /// Aucune réponse à signaler : la conversation est seulement arrêtée et effacée.
        case rienASignaler
    }

    public private(set) var messages: [MessageAffiche] = []
    public var saisie = ""
    /// Les pièces du message en cours, en aperçu, AVANT l'envoi : on peut en retirer ; rien ne part sans « Envoyer ».
    public private(set) var pieces: [PieceJointe] = []
    /// Une pièce est en préparation (réduite, réécrite sans métadonnées, copiée sans position).
    public private(set) var preparationEnCours = false
    /// Les pièces partent (le chemin « personne » envoie d'abord chaque fichier à l'ordinateur).
    public private(set) var envoiDesPiecesEnCours = false
    /// La dernière pièce refusée : sa phrase est dite jusqu'au geste suivant (jamais en silence).
    public private(set) var refusDePiece: ErreurPiece?
    /// Une image est partie dans cette conversation : la phrase d'avant la première image (la démo) n'est plus montrée.
    public private(set) var avisImageVu = false
    /// L'appareil est RÉVOQUÉ (la réponse l'a dit) : plus RIEN ne part de cette conversation, ni texte, ni image, ni signalement ; l'écran propose
    /// « Relier de nouveau ».
    public private(set) var appareilRevoque = false
    public private(set) var ecran: Ecran
    public private(set) var identifiantConversation: String
    public let ia: IATierce
    /// Le signalement (règle 1.2 d'Apple) existe pour la conversation de démonstration, tenue par une IA tierce : sur le chemin « personne », il n'y a pas de
    /// service de Fitra à qui signaler (c'est SON ordinateur).
    public let signalementDisponible: Bool

    @ObservationIgnored private let client: any ClientConversation
    @ObservationIgnored private let signalementClient: any SignalementConversation
    @ObservationIgnored private let accord: AccordIATierce
    @ObservationIgnored private let accordRequis: Bool
    @ObservationIgnored private let langue: LangueConversation
    @ObservationIgnored private let identifiants: @Sendable () -> String
    @ObservationIgnored private var compteur = 0
    @ObservationIgnored private var lecture: Task<Void, Never>?
    @ObservationIgnored private var arretDemande = false
    @ObservationIgnored private var enAttente: DemandeDeSignalement?
    @ObservationIgnored private let outils: OutilsDePieces
    /// Prévenu UNE fois, au premier « appareil révoqué » (l'écran de l'iPhone fait relire l'état de la liaison au compte).
    @ObservationIgnored private let quandRevoque: @MainActor () async -> Void
    /// Ce que chaque pièce est devenue une fois partie (l'identifiant de l'ordinateur, ou l'image en ligne), et quand : « Réessayer » ne renvoie pas un
    /// fichier qui est déjà sur l'ordinateur (un identifiant vaut 24 h).
    @ObservationIgnored private var envoyees: [UUID: (piece: PieceDeMessage, le: Date)] = [:]
    @ObservationIgnored private var envoiTache: Task<PieceDeMessage, any Error>?

    /// Un identifiant de pièce vaut 24 h sur l'ordinateur : au-delà de 23 h, le fichier repart.
    public static let dureeDUnePiece: TimeInterval = 23 * 3_600

    /// Ce que cette conversation sait joindre : choisi par la STRATÉGIE de son client, jamais par une adresse.
    public var capacitesPieces: CapacitesPieces { client.pieces.capacites }
    /// La phrase de la démo avant la première image : tant qu'une image attend dans l'aperçu et qu'aucune n'est encore partie.
    public var avisImageAMontrer: Bool { capacitesPieces.avisAvantLaPremiereImage && !avisImageVu && pieces.contains { !$0.type.estUneVideo } }
    /// « Envoyer » : un texte, ou au moins une pièce, et rien en cours.
    public var peutEnvoyer: Bool {
        !appareilRevoque && ecran != .enCours && !preparationEnCours && (!saisie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pieces.isEmpty)
    }

    /// Ce qu'on met à la place d'un texte vide quand on signale une réponse retenue ou arrêtée avant son premier mot.
    public static let extraitDeSecours = "(réponse retenue ou vide)"

    public init(client: any ClientConversation, signalement: any SignalementConversation, ia: IATierce, accord: AccordIATierce, langues: [String],
                outils: OutilsDePieces = .parDefaut, quandRevoque: @escaping @MainActor () async -> Void = {}, accordRequis: Bool = true,
                signalementDisponible: Bool = true,
                identifiants: @escaping @Sendable () -> String = { DemandeConversation.identifiantNeuf() }) {
        self.client = client; self.signalementClient = signalement; self.ia = ia; self.accord = accord
        self.accordRequis = accordRequis; self.signalementDisponible = signalementDisponible
        self.langue = LangueConversation.choisir(preferees: langues)
        self.identifiants = identifiants
        self.outils = outils
        self.quandRevoque = quandRevoque
        self.identifiantConversation = identifiants()
        self.ecran = (!accordRequis || accord.estDonne(pour: ia)) ? .pret : .accordRequis
    }

    /// La conversation avec SON IA, sur son ordinateur, par le pont : le texte n'atteint aucune IA tierce, donc pas d'accord à demander ; et pas de signalement.
    public static func pourMonIA(client: any ClientConversation, langues: [String], outils: OutilsDePieces = .parDefaut) -> ModeleConversation {
        ModeleConversation(client: client, signalement: SansSignalement(), ia: .monOrdinateur, accord: AccordIATierce(stockage: AccordEnMemoireVolatile()), langues: langues,
                           outils: outils, accordRequis: false, signalementDisponible: false)
    }

    private struct SansSignalement: SignalementConversation {
        func signaler(_ demande: DemandeDeSignalement) async throws { throw ErreurConversation.signalementNonPrisEnCharge }
    }

    /// L'accord est-il en règle ? (toujours, quand il n'y a pas d'IA tierce)
    private var accordEnRegle: Bool { !accordRequis || accord.estDonne(pour: ia) }

    // MARK: - l'accord

    public func accepterLAccord() {
        accord.donner(pour: ia)
        if ecran == .accordRequis { ecran = .pret }
    }

    // MARK: - envoyer

    /// Le geste « Envoyer ». Rend la main quand la réponse est finie (ou arrêtée).
    public func envoyer() async {
        guard ecran != .enCours else { return }
        // révoqué : plus aucun envoi pour cet appareil, jamais de réessai
        guard !appareilRevoque else { ecran = .erreur(.appareilRevoque); return }
        guard !preparationEnCours else { return }
        guard accordEnRegle else { ecran = .accordRequis; return }
        let texte = saisie.trimmingCharacters(in: .whitespacesAndNewlines)
        // avec une pièce, le texte peut être vide ; sans pièce ni texte, rien
        if pieces.isEmpty {
            guard !texte.isEmpty else { return }
        }
        guard texte.utf16.count <= DemandeConversation.caracteresMax else { ecran = .messageTropLong; return }
        // la forme est vérifiée AVANT d'envoyer le moindre fichier : un identifiant d'essai par pièce
        let essai = pieces.indices.map { PieceDeMessage.reference("verification-\($0)") }
        let verifiee: DemandeConversation
        do {
            verifiee = try DemandeConversation(langue: langue, conversationId: identifiantConversation,
                                               messages: historique() + [MessageConversation(role: .personne, texte: texte, pieces: essai)])
        } catch DefautDemande.tropDeMessages {
            ecran = .conversationPleine; return
        } catch DefautDemande.corpsTropGros {
            ecran = .conversationPleine; return
        } catch {
            ecran = .messageTropLong; return
        }
        ecran = .enCours
        arretDemande = false
        refusDePiece = nil
        let jointes = pieces
        let flux: AsyncStream<ElementDeReponse>
        do {
            // rien n'est parti dans la conversation tant que ceci lève : le texte et les pièces restent ; « Arrêter » pendant l'envoi des pièces rend la main
            flux = try await ouvrirAvecLesPieces(verifiee, jointes)
        } catch let e as ErreurConversation {
            // rien n'est parti : le texte reste dans le champ, la conversation n'a pas bougé
            if e == .appareilRevoque { appareilRevoque = true; await quandRevoque() }
            if case .refuseeAvantEnvoi(let motifs) = e { ecran = .refuse(motifs) } else { ecran = .erreur(e) }
            return
        } catch {
            ecran = .pret; return
        }
        // la demande est partie : le message et la réponse qui arrive entrent dans la conversation
        saisie = ""
        rattacher(jointes, a: ajouter(.personne, texte, .envoye))
        let reponse = ajouter(.ia, "", .enCours)
        let tache = Task { for await element in flux { appliquer(element, a: reponse) } }
        lecture = tache
        // si la tâche qui attend est annulée (l'écran se ferme), la lecture de la réponse l'est aussi : la connexion est abandonnée
        await withTaskCancellationHandler { await tache.value } onCancel: { tache.cancel() }
        lecture = nil
        terminer(reponse)
        if ecran == .enCours { ecran = .pret }
    }

    /// Le geste « Arrêter » : la réponse reçue jusque-là reste à l'écran.
    public func arreter() {
        arretDemande = true
        lecture?.cancel()
        envoiTache?.cancel()
    }

    /// Le geste « Réessayer » après une réponse interrompue, arrêtée, retenue ou en erreur : une NOUVELLE demande (nouveau nonce), par la personne.
    public func reessayer() async {
        guard ecran != .enCours, let derniere = messages.last, derniere.role == .ia, derniere.etat != .complet, derniere.etat != .coupeParLaLongueur,
              derniere.etat != .enCours, messages.count >= 2, messages[messages.count - 2].role == .personne else { return }
        saisie = messages[messages.count - 2].texte
        // les pièces du message reviennent (leurs fichiers sont encore là ; un identifiant de moins de 23 h ne repart pas)
        let reprises = messages[messages.count - 2].pieces
        effacer(pieces.filter { p in !reprises.contains { $0.id == p.id } })
        pieces = reprises
        messages.removeLast(2)
        await envoyer()
    }

    // MARK: - les pièces jointes

    /// Le geste « Joindre » (galerie, appareil photo, Fichiers) : la pièce est préparée SUR L'APPAREIL, puis montrée en aperçu. RIEN ne part avant « Envoyer ».
    public func joindre(_ source: SourceDePiece, nom: String) async {
        guard ecran != .enCours, !preparationEnCours else { return }
        refusDePiece = nil
        let cap = capacitesPieces
        guard !cap.aucunePiece else { refusDePiece = .indisponible; return }
        guard pieces.count < cap.parMessage else { refusDePiece = .tropDePieces; return }
        preparationEnCours = true
        defer { preparationEnCours = false }
        do {
            pieces.append(try await outils.preparer(source, nom, cap, try outils.dossier()))
        } catch let e as ErreurPiece {
            refusDePiece = e
        } catch {
            refusDePiece = .illisible
        }
    }

    /// Ce que l'écran n'a pas pu prendre lui-même (la galerie n'a pas rendu le fichier…) : dit, jamais en silence.
    public func refuserLaPiece(_ e: ErreurPiece) { refusDePiece = e }

    /// Le geste « Retirer » sur un aperçu : la pièce et son fichier partent.
    public func retirer(_ id: UUID) {
        guard ecran != .enCours, let i = pieces.firstIndex(where: { $0.id == id }) else { return }
        effacer([pieces.remove(at: i)])
        refusDePiece = nil
    }

    /// L'écran se ferme : la réponse et l'envoi s'arrêtent, et rien ne reste sur le téléphone.
    public func fermer() {
        arreter()
        viderEtFermer()
    }

    /// Les pièces, puis la conversation. L'ordinateur ne connaît pas (ou plus) une pièce (400 `piece_inconnue` : inconnue, expirée, ou d'un autre
    /// appareil) : ses fichiers repartent UNE fois, puis on le dit.
    private func ouvrirAvecLesPieces(_ verifiee: DemandeConversation, _ jointes: [PieceJointe]) async throws -> AsyncStream<ElementDeReponse> {
        do {
            return try await client.converser(try await avecLesPieces(verifiee, jointes))
        } catch ErreurConversation.piece(.expiree) where !jointes.isEmpty && !arretDemande {
            for p in jointes { envoyees[p.id] = nil }
            return try await client.converser(try await avecLesPieces(verifiee, jointes))
        }
    }

    /// Chaque pièce part (ou reprend ce qu'elle est devenue il y a moins de 23 h), puis le dernier message les porte. Lève `ErreurConversation`, ou
    /// `CancellationError` après « Arrêter ».
    private func avecLesPieces(_ v: DemandeConversation, _ jointes: [PieceJointe]) async throws -> DemandeConversation {
        guard !jointes.isEmpty else { return v }
        envoiDesPiecesEnCours = true
        defer { envoiDesPiecesEnCours = false; envoiTache = nil }
        var parties: [PieceDeMessage] = []
        for p in jointes {
            if let d = envoyees[p.id], outils.maintenant().timeIntervalSince(d.le) < Self.dureeDUnePiece { parties.append(d.piece); continue }
            let envoi = client.pieces
            let tache = Task { try await envoi.expedier(p) }
            envoiTache = tache
            let partie = try await withTaskCancellationHandler { try await tache.value } onCancel: { tache.cancel() }
            envoyees[p.id] = (partie, outils.maintenant())
            parties.append(partie)
            if arretDemande { throw CancellationError() }
        }
        var liste = v.messages
        liste[liste.count - 1].pieces = parties
        do { return try DemandeConversation(langue: v.langue, conversationId: v.conversationId, messages: liste) }
        catch { throw ErreurConversation.piece(.tropGrandePourLaDemo) }
    }

    /// Les pièces parties vont avec leur message ; les fichiers des messages plus anciens sont effacés (seul le dernier message peut être renvoyé), leur
    /// aperçu reste.
    private func rattacher(_ jointes: [PieceJointe], a id: Int) {
        for i in messages.indices where messages[i].id != id { effacer(messages[i].pieces) }
        guard !jointes.isEmpty, let i = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[i].pieces = jointes
        pieces.removeAll { p in jointes.contains { $0.id == p.id } }
        if jointes.contains(where: { !$0.type.estUneVideo }) { avisImageVu = true }
    }

    /// Efface les fichiers (seulement ceux du dossier des pièces) et oublie ce qu'ils étaient devenus.
    private func effacer(_ liste: [PieceJointe]) {
        guard !liste.isEmpty, let d = try? outils.dossier() else { return }
        for p in liste { d.effacer(p.fichier); envoyees[p.id] = nil }
    }

    public func nouvelleConversation() {
        arreter()
        viderEtFermer()
        enAttente = nil
        ecran = accordEnRegle ? .pret : .accordRequis
    }

    // MARK: - arrêter et signaler

    /// « Arrêter cette conversation et signaler » : le signalement part (la dernière réponse reçue, par la personne), la conversation est effacée de l'écran,
    /// et plus rien ne part pour cet identifiant de conversation.
    public func arreterEtSignaler(motif: MotifSignalement) async {
        arreter()
        guard let derniere = messages.last(where: { $0.role == .ia && $0.identifiantReponse != nil }), let id = derniere.identifiantReponse else {
            viderEtFermer(); ecran = .rienASignaler; return
        }
        let extrait = derniere.texte.isEmpty ? Self.extraitDeSecours : DemandeDeSignalement.abreger(derniere.texte)
        guard let demande = try? DemandeDeSignalement(conversationId: identifiantConversation, messageId: id, motif: motif, extrait: extrait) else {
            viderEtFermer(); ecran = .rienASignaler; return
        }
        viderEtFermer()
        enAttente = demande
        await envoyerLeSignalement()
    }

    public func reessayerLeSignalement() async { await envoyerLeSignalement() }

    /// La personne renonce à envoyer le signalement : l'extrait est oublié.
    public func abandonnerLeSignalement() {
        enAttente = nil
        ecran = accordEnRegle ? .pret : .accordRequis
    }

    private func envoyerLeSignalement() async {
        guard let demande = enAttente else { return }
        guard !appareilRevoque else { ecran = .signalementEnEchec(.appareilRevoque); return }
        do {
            try await signalementClient.signaler(demande)
            enAttente = nil
            ecran = .signalementEnvoye
        } catch let e as ErreurConversation {
            ecran = .signalementEnEchec(e)
        } catch {
            ecran = .signalementEnEchec(.reseau(.injoignable))
        }
    }

    // MARK: - le détail

    private func historique() -> [MessageConversation] {
        // une pièce envoyée plus tôt ne repart JAMAIS : elle devient une courte phrase (contrat-ia-demo.md §10)
        let messages = self.messages.map { m -> MessageAffiche in
            var m = m
            if !m.pieces.isEmpty { m.texte = ([m.texte] + m.pieces.map { TextesPieces.envoyeePlusTot($0.type, langue) }).filter { !$0.isEmpty }.joined(separator: " ") }
            return m
        }
        // un message vide (une réponse retenue, arrêtée avant son premier mot) n'est jamais renvoyé
        return messages.filter { !$0.texte.isEmpty }.map { MessageConversation(role: $0.role, texte: $0.texte) }
    }

    private func ajouter(_ role: RoleMessage, _ texte: String, _ etat: MessageAffiche.Etat) -> Int {
        compteur += 1
        messages.append(MessageAffiche(id: compteur, role: role, texte: texte, etat: etat, identifiantReponse: nil))
        return compteur
    }

    private func appliquer(_ element: ElementDeReponse, a id: Int) {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
        switch element {
        case .identifiant(let v): messages[i].identifiantReponse = v
        case .texte(let t): messages[i].texte += t
        case .issue(let issue):
            switch issue {
            case .complete(let arret): messages[i].etat = arret == .longueur ? .coupeParLaLongueur : .complet
            case .interrompue: messages[i].etat = .interrompu
            case .quota(let apres): messages[i].etat = .limiteAtteinte(reessayerApres: apres)
            case .erreur(let code, let reessayer, let apres): messages[i].etat = .enErreur(code, reessayer: reessayer, reessayerApres: apres)
            case .reponseRetenue: messages[i].texte = ""; messages[i].etat = .retenu
            }
        }
    }

    /// Une réponse qui n'a reçu aucune issue : arrêtée par la personne, ou coupée.
    private func terminer(_ id: Int) {
        guard let i = messages.firstIndex(where: { $0.id == id }), messages[i].etat == .enCours else { return }
        messages[i].etat = arretDemande ? .arrete : .interrompu
    }

    private func viderEtFermer() {
        effacer(pieces + messages.flatMap(\.pieces))
        pieces = []
        envoyees = [:]
        refusDePiece = nil
        messages = []
        saisie = ""
        identifiantConversation = identifiants()
    }
}

extension LangueConversation {
    /// La première langue préférée que la conversation sait écrire (fr, en, ar) ; sinon le français.
    public static func choisir(preferees: [String]) -> LangueConversation {
        for p in preferees {
            let principale = String(p.lowercased().prefix { $0 != "-" && $0 != "_" })
            if let l = LangueConversation(rawValue: principale) { return l }
        }
        return .fr
    }
}
