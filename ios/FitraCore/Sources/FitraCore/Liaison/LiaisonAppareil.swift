import Foundation

/// Le PILOTE de la liaison d'un appareil. Il ne décide RIEN : toutes les règles (rythme du sondage, essais de renouvellement,
/// routes permises avant le « oui », codes 400/401/403/404/429, révocation, nonces et horodatages) vivent dans `MachineLiaison`,
/// qui est la même qu'Android (`Liaison.kt`) et que les 25 scénarios rejouent. Ici, seulement : donner un événement à la machine,
/// SIGNER et envoyer EXACTEMENT les requêtes qu'elle demande, lui rendre la réponse, ranger ce qu'elle dit de ranger, et attendre.
///
/// Les trois seuls choix du pilote sont des choix d'appli, pas de contrat : dormir 1 s entre deux « tic » pendant le sondage,
/// 10 s entre deux « tic » pendant un renouvellement (la machine n'impose aucune pause : c'est l'appli qui espace ses tic),
/// et la clé de l'appareil (Trousseau). Une seule opération à la fois : l'écran n'en lance pas deux ensemble.
public actor LiaisonAppareil {
    private static let veilleDuSondage = 1.0         // entre deux tic du sondage
    private static let espacementDesEssais = 10.0    // entre deux tic d'un renouvellement
    private static let toursMax = 8                  // une requête, sa réponse, le réessai d'un 401 : jamais de boucle

    private let transport: any Transport
    public nonisolated let horloge: any Horloge
    private let etatStockage: any StockageLiaison
    private let jetons: any StockageJetons
    private let cle: any StockageGraine
    private let plateforme: String
    private let nom: String
    private let journal: @Sendable (String) -> Void
    private let machine: MachineLiaison

    private var signataire: SignataireCryptoKit
    private var etatCourant: EtatMachine
    private var requetesDeLaMachine: [RequeteMachine] = []
    private var dernierTexte: String?
    /// Les requêtes de la liaison EN VOL sur le réseau, et les envois au compte qui ATTENDENT leur fin (`attendreLeReseauLibre`).
    private var requetesEnVol = 0
    private var envoisEnAttente: [CheckedContinuation<Void, Never>] = []

    public init(transport: any Transport, horloge: any Horloge, etat: any StockageLiaison, jetons: any StockageJetons,
                cle: any StockageGraine, plateforme: String, nom: String,
                nonces: @escaping @Sendable () -> String = { Nonce.generer() },
                journal: @escaping @Sendable (String) -> Void = { _ in }) throws {
        self.transport = transport; self.horloge = horloge; self.etatStockage = etat; self.jetons = jetons; self.cle = cle
        self.plateforme = plateforme; self.nom = nom; self.journal = journal
        self.machine = MachineLiaison(nonces: nonces)
        self.signataire = try CleAppareil.chargerOuCreer(dans: cle)
        self.etatCourant = MachineLiaison.reprendre(try etat.lire())
    }

    // MARK: - lecture

    public func etat() -> EtatMachine { etatCourant }

    /// La question « Relié au compte …, à ton IA … : c'est bien toi ? » tant que la personne n'a pas répondu.
    public func question() -> String? {
        etatCourant.phase == .enAttenteDeConfirmation ? MachineLiaison.question(etatCourant) : nil
    }

    /// Le dernier texte que la machine a dit d'afficher (« Appareil relié », « Liaison à vérifier », …) : le pilote ne l'écrit pas.
    public func texteAffiche() -> String? { dernierTexte }

    /// Les requêtes que la machine a demandées (les 100 dernières) : le test compare ce journal à ce qui est PARTI sur le réseau.
    public func requetesDemandeesParLaMachine() -> [RequeteMachine] { requetesDeLaMachine }

    // MARK: - ouvrir, relier

    /// À l'ouverture de l'appli : l'état enregistré est repris (`MachineLiaison.reprendre`), puis la machine voit l'ouverture
    /// (la question revient si elle attend une réponse). Aucune requête ne part de cette seule ouverture.
    public func ouvrir() async throws -> EtatMachine {
        etatCourant = MachineLiaison.reprendre(try etatStockage.lire())
        _ = try await donner(.ouverture(maintenant: horloge.maintenant()))
        return etatCourant
    }

    /// Demande un code (POST /v1/liens). Avec la clé de l'appareil, ou une neuve si le Trousseau n'en a plus (après un `delier`).
    public func demanderCode() async throws -> CodeAffiche {
        let neuve: SignataireCryptoKit? = try cle.lire() == nil ? SignataireCryptoKit() : nil
        return try await relier(candidat: neuve, confirme: true)
    }

    /// « Relier de nouveau » : une NOUVELLE paire de clés, SEULEMENT si la machine accepte (elle exige la confirmation de la personne).
    /// La nouvelle graine n'est rangée au Trousseau que lorsque la machine demande le `POST /v1/liens` qui l'enregistre.
    public func relierDeNouveau(confirme: Bool) async throws -> CodeAffiche? {
        do { return try await relier(candidat: SignataireCryptoKit(), confirme: confirme) }
        catch ErreurLiaison.etatIncompatible { return nil }      // la machine a refusé : rien n'est parti, rien n'a changé
    }

    private func relier(candidat: SignataireCryptoKit?, confirme: Bool) async throws -> CodeAffiche {
        let publique = (candidat ?? signataire).clePublique()
        let maintenant = horloge.maintenant()
        let s = try await donner(.relier(maintenant: maintenant, plateforme: plateforme, nom: nom,
                                         clePublique: Encodage.b64u(publique), confirme: confirme), candidat: candidat)
        if etatCourant.phase == .codeAffiche, let code = etatCourant.codeCourt {
            return CodeAffiche(code: code, expireA: etatCourant.lienFin)      // la fin du lien est celle que la machine a calculée
        }
        // Pas de code : on dit pourquoi (un fait rapporté). L'état est CELUI QUE LA MACHINE A RENDU (SANS_LIEN après un échec de la
        // création) : le pilote n'y touche pas. Le recul d'un 429 est lu dans l'état de la machine (`pasAvant`), pas gardé par le pilote.
        let recul = Int(max(0, etatCourant.pasAvant - horloge.maintenant()))
        if s.envoyees == 0 {
            if etatCourant.phase == .sansLien && recul > 0 { throw ErreurLiaison.attendre(secondes: recul) }
            throw ErreurLiaison.etatIncompatible
        }
        if s.panneReseau { throw ErreurLiaison.indisponible }
        switch s.dernierStatut {
        case 400: throw ErreurLiaison.requeteInvalide
        case 401: throw ErreurLiaison.refuse
        case 429: throw ErreurLiaison.attendre(secondes: recul)
        default: throw ErreurLiaison.indisponible
        }
    }

    // MARK: - sonder : la machine dit quand ; le pilote donne un tic par seconde

    public func attendreApprobation() async throws -> EtatMachine {
        guard etatCourant.phase == .codeAffiche else { throw ErreurLiaison.etatIncompatible }
        while etatCourant.phase == .codeAffiche {
            try Task.checkCancellation()    // l'écran se ferme : le sondage s'arrête
            _ = try await donner(.tic(maintenant: horloge.maintenant()))
            if etatCourant.phase == .codeAffiche { await horloge.dormir(secondes: Self.veilleDuSondage) }
        }
        return etatCourant
    }

    // MARK: - la question : oui ou non

    public func repondre(oui: Bool) async throws -> EtatMachine {
        let s = try await donner(oui ? .oui(maintenant: horloge.maintenant()) : .non(maintenant: horloge.maintenant()))
        if s.envoyees == 0 { throw ErreurLiaison.etatIncompatible }
        if etatCourant.phase == .enAttenteDeConfirmation { throw ErreurLiaison.indisponible }   // pas de réponse : la question reviendra
        return etatCourant
    }

    // MARK: - le code de revue des boutiques

    /// « J'ai un code de revue » : `POST /v1/liens/{lien_id}/revue`, signé par le LIEN. La requête ATTEND la fin de celle qui est en vol (le sondage du
    /// code affiché partage cette machine : la refuser comme « déjà en vol » ferait échouer le geste). Au 200, rien ne change ici : le sondage habituel
    /// reçoit `approuve` et mène à la question. Chaque autre réponse est dite par `ErreurRevue` ; la machine a déjà décidé de ce que devient l'état.
    public func envoyerRevue(code: String) async throws {
        await attendreLeReseauLibre()
        let s = try await donner(.envoyerRevue(maintenant: horloge.maintenant(), code: code))
        let recul = Int(max(0, etatCourant.revuePasAvant - horloge.maintenant()))
        if s.envoyees == 0 {
            if etatCourant.phase == .codeAffiche && recul > 0 { throw ErreurRevue.attendre(secondes: recul) }
            throw ErreurRevue.etatIncompatible
        }
        if s.panneReseau { throw ErreurRevue.indisponible }
        switch s.dernierStatut {
        case let statut? where (200...299).contains(statut): return
        case 400?: throw ErreurRevue.requeteRefusee
        case 403?:
            // un autre 403 (la machine l'a lu comme « liaison à vérifier ») n'est pas un refus du code
            let refus = s.derniereReponse.flatMap { Self.objet($0)["code"] as? String }
            throw refus == "code_revue_refuse" ? ErreurRevue.codeRefuse : ErreurRevue.indisponible
        case 409?: throw ErreurRevue.dejaApprouve
        case 410?: throw ErreurRevue.lienExpire
        case 429?: throw ErreurRevue.attendre(secondes: recul)
        default: throw ErreurRevue.indisponible
        }
    }

    // MARK: - lire son état, envoyer une requête libre, renouveler

    public func verifierEtat() async throws -> EtatMachine {
        await attendreLeReseauLibre()
        let s = try await donner(.lireEtat(maintenant: horloge.maintenant()))
        if s.envoyees == 0 { throw ErreurLiaison.etatIncompatible }
        return etatCourant
    }

    /// Une requête au compte, SI la machine la permet (avant le « oui » : quatre routes ; révoqué : aucune).
    public func envoyerAuCompte(methode: String, chemin: String, corps: Data) async throws -> ReponseHttp {
        await attendreLeReseauLibre()
        let s = try await donner(.demandeEnvoi(maintenant: horloge.maintenant(), methode: methode, chemin: chemin,
                                               corps: String(decoding: corps, as: UTF8.self)))
        guard s.envoyees > 0, let reponse = s.derniereReponse else {
            if s.envoyees > 0 { throw ErreurLiaison.indisponible }
            switch etatCourant.phase {
            case .enAttenteDeConfirmation: throw ErreurLiaison.nonConfirmee
            case .revoquee: throw ErreurLiaison.revoque
            default: throw ErreurLiaison.etatIncompatible
            }
        }
        return reponse
    }

    /// Le renouvellement : la machine envoie, réessaie, compte les essais, ferme la fenêtre ; le pilote lui donne un tic toutes les
    /// 10 s (la machine n'impose aucune pause) jusqu'à ce qu'elle ait fini.
    public func renouveler() async throws -> ResultatRenouvellement {
        guard let j = try jetons.lire() else { throw ErreurLiaison.etatIncompatible }
        var s = try await donner(.renouveler(maintenant: horloge.maintenant(), jetonRenouvellement: j.renouvellement))
        if s.envoyees == 0 { throw ErreurLiaison.etatIncompatible }
        var renouvele = s.jetonsRanges
        while etatCourant.phase == .reliee && etatCourant.renouvellementDebut != nil {
            try Task.checkCancellation()
            await horloge.dormir(secondes: Self.espacementDesEssais)
            s = try await donner(.tic(maintenant: horloge.maintenant()))
            renouvele = renouvele || s.jetonsRanges
        }
        if renouvele { return .renouvele }
        switch etatCourant.phase {
        case .revoquee: return .revoque
        case .enAttenteDeConfirmation: return .confirmationRequise
        default: return .aVerifier
        }
    }

    // MARK: - se délier (point 23 du contrat des applis)

    /// « Délier cet appareil » : `POST /v1/appareils/{id}/delier`, signée, corps vide, aucun jeton. Au 204, la MACHINE dit d'effacer la clé, les jetons et
    /// l'état local ; sans réponse, rien n'est effacé et la personne peut réessayer (la route est idempotente). Le pilote ne décide que de ce qu'il dit.
    public func delierCetAppareil() async -> ResultatDeliaison {
        let sortie: Sortie
        do {
            sortie = try await donner(.delier(maintenant: horloge.maintenant()))
        } catch is CancellationError {
            return .horsLigne       // l'écran s'est fermé pendant l'envoi : aucune réponse, rien n'est effacé
        } catch {
            // Le rangement local a refusé APRÈS le 204 : l'état enregistré n'a pas bougé. On le reprend tel qu'il est : la personne réessaie (idempotent).
            etatCourant = MachineLiaison.reprendre((try? etatStockage.lire()) ?? [:])
            return .echecLocal
        }
        let recul = Int(max(0, etatCourant.pasAvant - horloge.maintenant()))
        if sortie.envoyees == 0 {
            if MachineLiaison.phasesQuiPeuventSeDelier.contains(etatCourant.phase) && recul > 0 { return .attendre(secondes: recul) }
            return .nonPermis       // rien n'est parti : une liaison déjà défaite n'est pas « délier » une seconde fois
        }
        if etatCourant.phase == .deliee { return .delie }
        if sortie.panneReseau { return .horsLigne }
        switch sortie.dernierStatut {
        case 429?: return .attendre(secondes: recul)
        case let statut? where statut >= 500: return .panneDuService(statut: statut)
        default: return .refuse
        }
    }

    /// « Effacer quand même sur cet appareil » : la clé, les jetons et l'état local partent d'ici, SANS requête (la machine l'ordonne). Le service n'est pas
    /// prévenu : la personne doit retirer l'appareil sur le site. Lève si le Trousseau ou le fichier refusent.
    public func effacerLocalement() throws {
        var sortie = Sortie()
        let r = machine.traiter(etatCourant, .effacerIci(maintenant: horloge.maintenant()))
        do { try appliquer(r, &sortie) } catch {
            etatCourant = MachineLiaison.reprendre((try? etatStockage.lire()) ?? [:])
            throw error
        }
    }

    // MARK: - la pompe : un événement, des requêtes, des réponses

    private struct Sortie {
        var envoyees = 0
        var dernierStatut: Int?
        var derniereReponse: ReponseHttp?
        var panneReseau = false
        var jetonsRanges = false
    }

    /// Donne `evenement` à la machine ; tant qu'elle demande une requête, la signe, l'envoie, et lui rend la réponse (ou la panne
    /// du réseau : c'est la MACHINE qui dit quoi en faire). Au plus 8 tours : une requête et le réessai d'un 401, pas de boucle.
    private func donner(_ evenement: EvenementMachine, candidat: SignataireCryptoKit? = nil) async throws -> Sortie {
        var sortie = Sortie()
        var r = machine.traiter(etatCourant, evenement)
        try appliquer(r, &sortie)
        var tours = 0
        while let requete = r.requetes.first, tours < Self.toursMax {
            tours += 1
            requetesDeLaMachine.append(requete)
            if requetesDeLaMachine.count > 100 { requetesDeLaMachine.removeFirst() }
            let suite: EvenementMachine
            do {
                let reponse = try await surLeReseau(try construire(requete, candidat: candidat))
                sortie.envoyees += 1
                sortie.dernierStatut = reponse.statut
                sortie.derniereReponse = reponse
                suite = .reponse(maintenant: horloge.maintenant(), statut: reponse.statut, entetes: reponse.enTetes, corps: Self.objet(reponse))
            } catch is ErreurReseau {
                sortie.envoyees += 1
                sortie.panneReseau = true
                suite = .erreurReseau(maintenant: horloge.maintenant())
            } catch {
                // Annulation (l'écran se ferme) ou panne inattendue : la requête n'a pas de réponse, la machine le sait (plus rien
                // « en vol »), puis l'erreur remonte telle quelle. Le pilote ne réessaie pas, il ne dit pas non plus « réseau ».
                try appliquer(machine.traiter(r.etat, .erreurReseau(maintenant: horloge.maintenant())), &sortie)
                throw error
            }
            r = machine.traiter(r.etat, suite)
            try appliquer(r, &sortie)
        }
        return sortie
    }

    /// Une requête part sur le réseau ; à sa fin (réponse, panne ou annulation), les envois au compte qui attendaient sont réveillés.
    private func surLeReseau(_ requete: RequeteHttp) async throws -> ReponseHttp {
        requetesEnVol += 1
        defer {
            requetesEnVol -= 1
            if requetesEnVol == 0 {
                let reveilles = envoisEnAttente
                envoisEnAttente = []
                reveilles.forEach { $0.resume() }
            }
        }
        return try await transport.envoyer(requete)
    }

    /// Un envoi au compte (la charte, la relecture de l'état) ATTEND la fin de la requête en vol (la sonde de l'ouverture, un renouvellement) au
    /// lieu d'être refusé par la machine (« une requête est déjà en vol ») : sinon la charte, chargée pendant la sonde, tombait en erreur à
    /// chaque ouverture, et l'écran « relié » perdait « Parler à mon IA » (captures de l'App Store).
    private func attendreLeReseauLibre() async {
        while requetesEnVol > 0 { await withCheckedContinuation { envoisEnAttente.append($0) } }
    }

    /// Range ce que la machine dit de ranger, et l'état (sans jeton). Rien d'autre.
    private func appliquer(_ r: ResultatMachine, _ sortie: inout Sortie) throws {
        etatCourant = r.etat
        if let j = r.stocker { try jetons.ecrire(j); sortie.jetonsRanges = true }
        if r.effacerJetons { try jetons.effacer(); try cle.effacer() }
        if let ligne = r.journal { journal(ligne) }
        if let texte = r.texte { dernierTexte = texte }
        try etatStockage.ecrire(MachineLiaison.enregistrer(r.etat))
    }

    /// Signe (FITRA-SIG-V1) la requête que la machine demande, avec les nonce et horodatage qu'ELLE a choisis.
    private func construire(_ requete: RequeteMachine, candidat: SignataireCryptoKit?) throws -> RequeteHttp {
        // La nouvelle clé n'est rangée qu'ici : quand la machine demande le POST /v1/liens qui l'enregistre.
        if requete.signeParLaCleEnregistree, let candidat {
            try cle.effacer()
            try cle.ranger(candidat.graine())
            signataire = candidat
        }
        let corps = Data(requete.corps.utf8)
        let jeton = requete.avecJeton ? (try jetons.lire()?.acces ?? "") : ""
        let id = etatCourant.appareilId
        var enTetes: [String: String] = [:]
        if !corps.isEmpty { enTetes["Content-Type"] = "application/json" }
        // L'en-tête d'appareil est celui que la MACHINE dit (absent sur le sondage d'un lien et sur la création : le chemin fait foi, le message signé
        // ne contient aucun identifiant) ; le pilote ne le décide pas.
        if let appareil = requete.enteteAppareil { enTetes["X-Fitra-Appareil"] = appareil }
        if !jeton.isEmpty { enTetes["Authorization"] = "Bearer \(jeton)" }
        // Le nonce et l'horodatage sont ceux de la MACHINE (nonce neuf, heure estimée du serveur) : le pilote n'en choisit aucun.
        let nonce = requete.nonce
        let horodatage = requete.horodatage
        let signee = try Canonique.signer(signataire, audience: requete.audience, methode: requete.methode, chemin: requete.chemin,
                                          horodatage: horodatage, nonce: nonce, corps: corps, appareilId: id ?? "", jeton: jeton)
        enTetes["X-Fitra-Horodatage"] = String(horodatage)
        enTetes["X-Fitra-Nonce"] = nonce
        enTetes["X-Fitra-Signature"] = signee.signatureB64
        return RequeteHttp(methode: requete.methode, chemin: requete.chemin, enTetes: enTetes, corps: corps)
    }

    private static func objet(_ r: ReponseHttp) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: r.corps)) as? [String: Any]) ?? [:]
    }
}

/// Le pilote prête son identité à la conversation : la clé de l'appareil et son identifiant, SEULEMENT s'il est relié ET confirmé (jamais en attente
/// de la question, jamais révoqué). La conversation signe elle-même ses requêtes (audience `ia`) : la machine de liaison n'en connaît pas la route.
extension LiaisonAppareil: FournisseurIdentite {
    public func identiteSignante() throws -> IdentiteSignante {
        switch etatCourant.phase {
        case .reliee:
            guard let id = etatCourant.appareilId else { throw ErreurLiaison.etatIncompatible }
            return IdentiteSignante(appareilId: id, signataire: signataire, decalageHorloge: etatCourant.decalageHorloge)
        case .enAttenteDeConfirmation: throw ErreurLiaison.nonConfirmee
        case .revoquee: throw ErreurLiaison.revoque
        default: throw ErreurLiaison.etatIncompatible
        }
    }
}

/// Ce que dit « Délier cet appareil » : des FAITS pour l'écran, jamais des décisions (la machine a déjà décidé).
public enum ResultatDeliaison: Sendable, Equatable {
    /// 204 : la clé, les jetons et l'état local sont effacés.
    case delie
    /// Pas de réseau (ou délai dépassé) : rien n'est effacé, « Réessayer ».
    case horsLigne
    /// 429 : pas avant ce délai.
    case attendre(secondes: Int)
    /// 401 après le seul réessai permis, 404, ou toute autre réponse refusée : rien n'est effacé.
    case refuse
    /// 5xx : la panne est celle du service, rien n'est effacé, « Réessayer ».
    case panneDuService(statut: Int)
    /// La machine n'a rien envoyé : l'appareil n'a pas (ou plus) de liaison à défaire.
    case nonPermis
    /// Le service a répondu 204 mais le Trousseau ou le fichier refusent d'effacer : « Réessayer » est permis.
    case echecLocal
}
