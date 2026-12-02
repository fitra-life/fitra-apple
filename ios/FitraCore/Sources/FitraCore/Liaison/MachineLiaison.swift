import Foundation

// LA MACHINE de la liaison, en Swift pur : le portage fidèle de `Liaison.kt` (Android). Aucune horloge, aucun hasard, aucun réseau :
// (état, événement) -> (nouvel état, requêtes à signer et envoyer, ce que l'écran dit, ce qu'il faut ranger ou effacer).
// Les MÊMES règles sont écrites en scénarios (`scenarios-association.json`) que les deux plateformes rejouent : si Swift et Kotlin
// divergent sur un scénario, c'est la machine (donc le contrat) qu'il faut regarder, pas un test.
//
// Les règles : 1. POST /v1/liens signé par la clé qu'il enregistre ; 2. sondage de GET /v1/liens/{id} toutes les 5 s JUSQU'À `expire_le`, puis UN
// dernier sondage (jusqu'à 3 envois s'il échoue), recul sur un 429 selon Retry-After, jamais plus d'un par seconde ; la durée du lien est
// `expire_le` moins l'en-tête `Date` de la MÊME réponse 201 (deux heures du serveur), arrondie vers le bas, plafonnée à une heure, 10 minutes
// sans `Date`, comptée sur l'horloge monotone (c'est le `maintenant` des événements) ; 3. « en attente de confirmation » enregistré et repris à l'ouverture,
// et AVANT le oui seulement les quatre routes permises ; 4. la question, puis oui = POST …/confirmer, non = POST …/delier ;
// 5. renouvellement : au plus 3 essais dans les 45 s (45 s incluse), un nonce neuf à chaque fois, jamais après 60 s, sinon « liaison à
// vérifier » sans rien effacer ; 6. rejeu = appareil révoqué, puis « Relier de nouveau » sur confirmation ; 7. codes : 400 sans réessai,
// 401 un seul réessai avec l'heure du serveur (en-tête Date), 403 liaison_non_confirmee JAMAIS une révocation, 404 appareil_inconnu, 429 ;
// 8. pierre tombale (champs à null) affichée « appareil retiré » ; 9. la création du lien qui échoue (panne réseau, 429, panne du serveur) :
// retour à SANS_LIEN, aucun réessai tout seul ; sur un 429, « Relier » n'est pas permis avant Retry-After (`pasAvant`, jamais repris au redémarrage) ;
// 10. (iOS seulement, hors des scénarios partagés) le code de revue des boutiques : POST /v1/liens/{lien_id}/revue, signé par le LIEN comme son sondage,
// tant qu'un code est affiché (voir « 2 bis »).

public enum PhaseLiaison: String, Sendable, CaseIterable {
    case sansLien = "SANS_LIEN", demandeEnCours = "DEMANDE_EN_COURS", codeAffiche = "CODE_AFFICHE", lienExpire = "LIEN_EXPIRE"
    case enAttenteDeConfirmation = "EN_ATTENTE_DE_CONFIRMATION", reliee = "RELIEE", deliee = "DELIEE", aVerifier = "A_VERIFIER", revoquee = "REVOQUEE"
}

/// Ce que la machine a envoyé et dont elle attend la réponse (jamais enregistré : il peut porter un jeton).
public struct EnvoiMachine: Sendable, Equatable {
    public var id: String, methode: String, chemin: String, corps: String
    public var avecJeton: Bool
    public var reessaye401 = false
    /// Le dernier sondage (à partir de `expire_le`) : s'il n'est pas approuvé, le lien est fini.
    public var dernier = false
}

/// La requête que l'appli doit SIGNER (FITRA-SIG-V1) et envoyer : le nonce est neuf, l'horodatage est l'heure estimée du serveur.
public struct RequeteMachine: Sendable, Equatable {
    public var id: String, methode: String, chemin: String, corps: String, nonce: String
    public var horodatage: Int64
    public var audience = "compte"
    public var avecJeton: Bool
    public var signeParLaCleEnregistree: Bool
    /// La valeur de l'en-tête `X-Fitra-Appareil` à envoyer ; **nil = l'en-tête est ABSENT**. Il l'est pour le sondage d'un lien (`GET /v1/liens/{id}` :
    /// le serveur ne le lit jamais, l'identifiant du lien, dans le CHEMIN, fait foi) et pour la création du lien (pas encore d'appareil : la clé qui
    /// s'enregistre signe). Ailleurs : l'identifiant de l'appareil. Le pilote l'envoie tel quel.
    public var enteteAppareil: String?
}

public struct EtatMachine: Sendable, Equatable {
    public var phase: PhaseLiaison = .sansLien
    public var lienId: String?
    public var codeCourt: String?
    public var lienDebut: Int64 = 0
    /// Heure LOCALE (horloge monotone) à laquelle le lien expire : début + durée restante donnée par le serveur.
    public var lienFin: Int64 = Int64.max
    /// Combien de sondages « de fin » (à partir de `expire_le`) sont partis : au plus 3.
    public var sondagesFinaux = 0
    public var dernierSondage: Int64?
    /// Aucun envoi avant cette heure (horloge monotone) : le recul d'un 429. En SANS_LIEN, c'est ce que l'écran lit pour griser « Relier ».
    public var pasAvant: Int64 = 0
    public var appareilId: String?
    public var compteIndice: String?
    public var iaNom: String?
    /// Heure du serveur moins heure locale, lue dans l'en-tête `Date` d'un 401.
    public var decalageHorloge: Int64 = 0
    public var motif: String?
    public var appareilRetire = false
    /// Le droit `demo` de l'appareil (GET /v1/appareils/{id}) : vrai SEULEMENT pour un compte de revue quand la démo est ouverte. Absent, d'un autre type
    /// qu'un booléen, ou appareil révoqué : faux. Il n'est pas gardé sur le disque : à chaque ouverture, faux jusqu'à la relecture du compte.
    public var demo = false
    // ---- jamais enregistré
    public var enVol: EnvoiMachine?
    /// Aucun code de revue avant cette heure (horloge monotone) : le recul d'un 429 du code de revue. À part de `pasAvant`, qui arrêterait le sondage.
    public var revuePasAvant: Int64 = 0
    public var renouvellementDebut: Int64?
    public var essaisRenouvellement = 0
    public var renouvellementEnvoi: EnvoiMachine?
    public init() {}
}

public enum EvenementMachine {
    case relier(maintenant: Int64, plateforme: String, nom: String, clePublique: String, confirme: Bool)
    case tic(maintenant: Int64)
    case reponse(maintenant: Int64, statut: Int, entetes: [String: String], corps: [String: Any])
    case erreurReseau(maintenant: Int64)
    case oui(maintenant: Int64)
    case non(maintenant: Int64)
    case ouverture(maintenant: Int64)
    case renouveler(maintenant: Int64, jetonRenouvellement: String)
    case demandeEnvoi(maintenant: Int64, methode: String, chemin: String, corps: String)
    case lireEtat(maintenant: Int64)
    /// « J'ai un code de revue » : `POST /v1/liens/{lien_id}/revue`, signé par le LIEN comme son sondage. Seulement quand un code est affiché ; le sondage habituel conclut.
    case envoyerRevue(maintenant: Int64, code: String)
    /// « Délier cet appareil » (point 23 du contrat des applis) : `POST /v1/appareils/{id}/delier`, signée par l'appareil, corps vide, aucun jeton.
    /// Ce n'est pas le « Non » de la question (qui a son propre corps) : la personne le demande depuis l'écran « relié », « à vérifier » ou « révoqué ».
    case delier(maintenant: Int64)
    /// « Effacer quand même sur cet appareil » : le service n'a pas répondu ; la clé, les jetons et l'état local partent d'ici, SANS requête.
    case effacerIci(maintenant: Int64)
}

public struct JetonsMachine: Sendable, Equatable {
    public var acces: String, renouvellement: String, appareilId: String
}

public struct ResultatMachine {
    public var etat: EtatMachine
    public var requetes: [RequeteMachine] = []
    /// La question « Relié au compte …, à ton IA … : c'est bien toi ? » (à reposer à chaque ouverture tant qu'il n'y a pas de réponse).
    public var question: String?
    public var texte: String?
    public var stocker: JetonsMachine?
    public var effacerJetons = false
    public var verrouiller = false
    public var journal: String?
}

public struct MachineLiaison {
    public static let rythmeSondage: Int64 = 5
    /// La durée d'un lien quand le serveur ne la dit pas (pas d'en-tête `Date`, ou `expire_le` illisible) : 10 minutes.
    public static let vieDuLien: Int64 = 600
    /// Garde-fou : on ne suit pas un `expire_le` qui promettrait plus d'une heure.
    public static let vieMaxDuLien: Int64 = 3600
    public static let sondagesFinauxMax = 3
    public static let essaisRenouvellement = 3
    public static let fenetreEssais: Int64 = 45
    public static let grace: Int64 = 60
    /// Les seuls états où « Délier cet appareil » existe : il y a une liaison (ou ce qu'il en reste) à défaire.
    public static let phasesQuiPeuventSeDelier: [PhaseLiaison] = [.reliee, .aVerifier, .revoquee]

    private let nonces: () -> String
    public init(nonces: @escaping () -> String) { self.nonces = nonces }

    /// « Relié au compte …, à ton IA … : c'est bien toi ? ». Un morceau qui manque (absent, vide) est RETIRÉ, jamais remplacé par un mot
    /// technique : le compte de la revue d'Apple n'a pas de nom d'IA (capture 03).
    public static func question(_ e: EtatMachine) -> String {
        let plein = { (s: String?) -> String? in s.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } }
        // une phrase ENTIÈRE par cas (des morceaux collés ne se traduisent pas)
        switch (plein(e.compteIndice), plein(e.iaNom)) {
        case let (compte?, ia?): return Chaines.format("liaison.question_compte_ia", ["compte": compte, "nom_ia": ia])
        case let (compte?, nil): return Chaines.format("liaison.question_compte", ["compte": compte])
        case let (nil, ia?): return Chaines.format("liaison.question_ia", ["nom_ia": ia])
        case (nil, nil): return Chaines["liaison.relie_bien_toi"]
        }
    }

    /// Une date HTTP (« jour, jj mmm aaaa hh:mm:ss GMT ») -> secondes Unix ; nil si illisible.
    public static func lireDateHttp(_ texte: String) -> Int64? { parserDateHttp(texte.trimmingCharacters(in: .whitespaces)) }

    /// `expire_le` : heure ISO 8601 du serveur (« aaaa-mm-jjThh:mm:ssZ », millisecondes possibles : « …:00.750Z »), en secondes avec fraction ;
    /// un nombre est lu comme des secondes Unix. Nil si illisible.
    public static func lireExpireLe(_ valeur: Any?) -> Double? {
        if let n = valeur as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.doubleValue }
        guard let texte = (valeur as? String)?.trimmingCharacters(in: .whitespaces), !texte.isEmpty else { return nil }
        let avecFraction = ISO8601DateFormatter(); avecFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let sansFraction = ISO8601DateFormatter(); sansFraction.formatOptions = [.withInternetDateTime]
        guard let d = avecFraction.date(from: texte) ?? sansFraction.date(from: texte) else { return nil }
        return d.timeIntervalSince1970
    }

    /// La durée restante du lien : `expire_le` moins l'en-tête `Date` de la MÊME réponse 201 (deux heures du serveur), arrondie vers le BAS
    /// à la seconde (`Date` est à la seconde, `expire_le` peut porter des millisecondes : le dernier sondage couvre la marge). Sans `Date`
    /// (ou sans `expire_le` lisible) : 10 minutes. Plafonnée à une heure.
    public static func dureeRestante(expireLe: Any?, entetes: [String: String]) -> Int64 {
        guard let date = entetes.first(where: { $0.key.lowercased() == "date" }).flatMap({ lireDateHttp($0.value) }) else { return vieDuLien }
        guard let expire = lireExpireLe(expireLe) else { return vieDuLien }
        return min(max(Int64((expire - Double(date)).rounded(.down)), 0), vieMaxDuLien)
    }

    /// Ce qu'on range entre deux ouvertures (jamais un jeton, jamais une requête en vol).
    public static func enregistrer(_ e: EtatMachine) -> [String: String] {
        var m: [String: String] = [
            "phase": e.phase.rawValue, "lien_debut": String(e.lienDebut), "pas_avant": String(e.pasAvant),
            "lien_fin": String(e.lienFin), "sondages_finaux": String(e.sondagesFinaux),
            "decalage_horloge": String(e.decalageHorloge), "appareil_retire": String(e.appareilRetire)
        ]
        if let v = e.lienId { m["lien_id"] = v }
        if let v = e.codeCourt { m["code_court"] = v }
        if let v = e.dernierSondage { m["dernier_sondage"] = String(v) }
        if let v = e.appareilId { m["appareil_id"] = v }
        if let v = e.compteIndice { m["compte_indice"] = v }
        if let v = e.iaNom { m["ia_nom"] = v }
        if let v = e.motif { m["motif"] = v }
        return m
    }

    public static func reprendre(_ m: [String: String]) -> EtatMachine {
        var e = EtatMachine()
        let phase = m["phase"].flatMap { p in PhaseLiaison.allCases.first { $0.rawValue == p } } ?? .sansLien
        // une demande de lien dont la réponse n'est jamais arrivée ne se reprend pas
        e.phase = phase == .demandeEnCours ? .sansLien : phase
        e.lienId = m["lien_id"]; e.codeCourt = m["code_court"]; e.lienDebut = m["lien_debut"].flatMap { Int64($0) } ?? 0
        e.lienFin = m["lien_fin"].flatMap { Int64($0) } ?? (e.lienDebut + vieDuLien); e.sondagesFinaux = m["sondages_finaux"].flatMap { Int($0) } ?? 0
        e.dernierSondage = m["dernier_sondage"].flatMap { Int64($0) }
        // le recul d'un 429 sur la création ne se reprend pas : l'horloge monotone repart de zéro au redémarrage (le serveur redira 429 si c'est encore trop tôt)
        e.pasAvant = e.phase == .sansLien ? 0 : (m["pas_avant"].flatMap { Int64($0) } ?? 0)
        e.appareilId = m["appareil_id"]; e.compteIndice = m["compte_indice"]; e.iaNom = m["ia_nom"]
        e.decalageHorloge = m["decalage_horloge"].flatMap { Int64($0) } ?? 0; e.motif = m["motif"]; e.appareilRetire = m["appareil_retire"] == "true"
        return e
    }

    private func q(_ s: String) -> String { RapportJson.echapper(s) }

    private func construire(_ etat: EtatMachine, _ envoi: EnvoiMachine, _ maintenant: Int64) -> RequeteMachine {
        RequeteMachine(id: envoi.id, methode: envoi.methode, chemin: envoi.chemin, corps: envoi.corps, nonce: nonces(),
                       horodatage: maintenant + etat.decalageHorloge, avecJeton: envoi.avecJeton, signeParLaCleEnregistree: envoi.id == "creer_lien",
                       enteteAppareil: enteteAppareil(etat, envoi))
    }

    /// L'en-tête `X-Fitra-Appareil` : ABSENT sur la création du lien (l'appli n'a pas encore d'appareil : la clé qui s'enregistre signe) et sur TOUTE requête
    /// `GET /v1/liens/{id}`, même « libre » (le lien signe, son identifiant est dans le chemin : jamais l'identifiant d'un appareil) ; ailleurs, l'appareil.
    private func enteteAppareil(_ etat: EtatMachine, _ envoi: EnvoiMachine) -> String? {
        if envoi.id == "sonder" || envoi.id == "creer_lien" { return nil }
        if RoutesPermises.lienDuChemin(methode: envoi.methode, chemin: envoi.chemin) != nil { return nil }
        return etat.appareilId
    }

    private func envoyer(_ etat: EtatMachine, _ envoi: EnvoiMachine, _ maintenant: Int64, journal: String? = nil) -> ResultatMachine {
        var n = etat; n.enVol = envoi
        return ResultatMachine(etat: n, requetes: [construire(n, envoi, maintenant)], journal: journal)
    }

    public func traiter(_ etat: EtatMachine, _ e: EvenementMachine) -> ResultatMachine {
        switch e {
        case .relier(let t, let plateforme, let nom, let cle, let confirme): return relier(etat, t, plateforme, nom, cle, confirme)
        case .tic(let t): return tic(etat, t)
        case .reponse(let t, let statut, let entetes, let corps): return reponse(etat, t, statut, entetes, corps)
        case .erreurReseau:
            // la création du lien n'a pas de réponse : rien n'est créé de notre côté (un lien orphelin du serveur expire seul) ; retour à SANS_LIEN,
            // la personne retouche « Relier », aucun réessai tout seul
            var n = etat
            if etat.enVol?.id == "creer_lien" {
                n.phase = .sansLien; n.enVol = nil
                return ResultatMachine(etat: n, journal: "pas de réponse à la création du lien : retour à SANS_LIEN, aucun réessai")
            }
            n.enVol = nil
            return ResultatMachine(etat: n, journal: "pas de réponse")
        case .oui(let t): return repondre(etat, t, "confirmer")
        case .non(let t): return repondre(etat, t, "delier")
        case .ouverture:
            if etat.phase == .enAttenteDeConfirmation { return ResultatMachine(etat: etat, question: Self.question(etat), journal: "la question revient") }
            return ResultatMachine(etat: etat)
        case .renouveler(let t, let jeton): return renouveler(etat, t, jeton)
        case .demandeEnvoi(let t, let m, let c, let corps): return demande(etat, t, m, c, corps)
        case .lireEtat(let t):
            if let id = etat.appareilId, etat.enVol == nil { return envoyer(etat, EnvoiMachine(id: "etat_appareil", methode: "GET", chemin: "/v1/appareils/\(id)", corps: "", avecJeton: true), t) }
            return ResultatMachine(etat: etat, journal: "rien à lire")
        case .delier(let t): return delierAppareil(etat, t)
        case .effacerIci: return effacerIci(etat)
        case .envoyerRevue(let t, let code): return revue(etat, t, code)
        }
    }

    // ---- 1. créer le lien : POST /v1/liens, signé par la clé qu'il enregistre
    private func relier(_ etat: EtatMachine, _ t: Int64, _ plateforme: String, _ nom: String, _ cle: String, _ confirme: Bool) -> ResultatMachine {
        // après un 429 sur la création : pas avant `Retry-After` (l'écran grise le bouton jusque-là ; la machine le refuse aussi)
        if etat.phase == .sansLien && t < etat.pasAvant { return ResultatMachine(etat: etat, journal: "« Relier » attend Retry-After (429)") }
        let neuf = [PhaseLiaison.sansLien, .deliee, .lienExpire].contains(etat.phase)
        let aReprendre = [PhaseLiaison.revoquee, .aVerifier].contains(etat.phase)
        if !(neuf || (aReprendre && confirme)) { return ResultatMachine(etat: etat, journal: "« Relier de nouveau » attend la confirmation de la personne") }
        let corps = "{\"plateforme\":\(q(plateforme)),\"nom\":\(q(nom)),\"cle_publique\":\(q(cle))}"
        var depart = EtatMachine(); depart.phase = .demandeEnCours; depart.lienDebut = t; depart.decalageHorloge = etat.decalageHorloge
        return envoyer(depart, EnvoiMachine(id: "creer_lien", methode: "POST", chemin: "/v1/liens", corps: corps, avecJeton: false), t)
    }

    // ---- 2. le sondage, et le renouvellement qui réessaie
    private func tic(_ etat: EtatMachine, _ maintenant: Int64) -> ResultatMachine {
        if etat.enVol != nil { return ResultatMachine(etat: etat) }
        if etat.phase == .codeAffiche {
            // jusqu'à `expire_le` : un sondage toutes les 5 s ; À PARTIR de `expire_le` : UN dernier sondage (jusqu'à 3 envois s'il échoue), puis plus rien
            let finie = maintenant >= etat.lienFin
            if finie && etat.sondagesFinaux >= Self.sondagesFinauxMax {
                var n = etat; n.phase = .lienExpire
                return ResultatMachine(etat: n, texte: Chaines["liaison.code_expire_recommence"])
            }
            if maintenant < etat.pasAvant { return ResultatMachine(etat: etat) }
            if let dernier = etat.dernierSondage, maintenant - dernier < Self.rythmeSondage { return ResultatMachine(etat: etat) }
            var n = etat; n.dernierSondage = maintenant
            if finie { n.sondagesFinaux += 1 }
            return envoyer(n, EnvoiMachine(id: "sonder", methode: "GET", chemin: "/v1/liens/\(etat.lienId ?? "null")", corps: "", avecJeton: false, dernier: finie), maintenant)
        }
        if etat.phase == .reliee, let debut = etat.renouvellementDebut {
            let depuis = maintenant - debut
            let envoi = etat.renouvellementEnvoi
            if depuis >= Self.grace || envoi == nil {
                var n = etat; n.phase = .aVerifier; n.renouvellementDebut = nil; n.renouvellementEnvoi = nil
                return ResultatMachine(etat: n, texte: Chaines["liaison.liaison_verifier"], journal: "renouvellement abandonné : on n'envoie plus l'ancien jeton après 60 s")
            }
            if etat.essaisRenouvellement < Self.essaisRenouvellement && depuis <= Self.fenetreEssais, let envoi {
                var n = etat; n.essaisRenouvellement += 1
                return envoyer(n, envoi, maintenant)
            }
            return ResultatMachine(etat: etat)
        }
        return ResultatMachine(etat: etat)
    }

    // ---- 2 bis. le code de revue des boutiques : POST /v1/liens/{lien_id}/revue, signé par le LIEN (comme son sondage), corps {"code_revue": …} et rien d'autre.
    // Seulement tant qu'un code est affiché ; une seule requête en vol (le pilote ATTEND la requête en vol, il ne la fait jamais refuser). La réponse n'est
    // jamais lue comme une approbation : le sondage habituel reçoit `approuve`, et lui seul fait avancer la machine.
    private func revue(_ etat: EtatMachine, _ t: Int64, _ code: String) -> ResultatMachine {
        guard etat.phase == .codeAffiche, let lien = etat.lienId, etat.enVol == nil else {
            return ResultatMachine(etat: etat, journal: "pas de code de revue hors d'un code affiché, ou une requête est déjà en vol")
        }
        // après un 429 : pas avant Retry-After (l'écran dit combien de secondes ; la machine le refuse aussi)
        if t < etat.revuePasAvant { return ResultatMachine(etat: etat, journal: "« code de revue » attend Retry-After (429)") }
        return envoyer(etat, EnvoiMachine(id: "revue", methode: "POST", chemin: "/v1/liens/\(lien)/revue", corps: "{\"code_revue\":\(q(code))}", avecJeton: false), t)
    }

    // ---- 3 et 4. la confirmation
    private func repondre(_ etat: EtatMachine, _ maintenant: Int64, _ quoi: String) -> ResultatMachine {
        guard etat.phase == .enAttenteDeConfirmation, etat.enVol == nil, let id = etat.appareilId else {
            return ResultatMachine(etat: etat, journal: "rien à confirmer")
        }
        return envoyer(etat, EnvoiMachine(id: quoi, methode: "POST", chemin: "/v1/appareils/\(id)/\(quoi)", corps: "{}", avecJeton: true), maintenant)
    }

    /// Avant le « oui », l'appli n'envoie QUE les quatre routes permises ; une fois reliée, tout passe ; sinon rien.
    private func demande(_ etat: EtatMachine, _ t: Int64, _ methode: String, _ chemin: String, _ corps: String) -> ResultatMachine {
        if etat.enVol != nil { return ResultatMachine(etat: etat, journal: "une requête est déjà en vol") }
        let permis: Bool
        switch etat.phase {
        case .reliee: permis = true
        case .enAttenteDeConfirmation: permis = RoutesPermises.avantConfirmation(methode: methode, chemin: chemin, appareilId: etat.appareilId ?? "")
        default: permis = false
        }
        return permis ? envoyer(etat, EnvoiMachine(id: "libre", methode: methode, chemin: chemin, corps: corps, avecJeton: true), t)
                      : ResultatMachine(etat: etat, journal: "refusé : \(methode) \(chemin) avant le oui")
    }

    // ---- 4 bis. se délier soi-même (point 23) : signée par l'appareil, corps VIDE, AUCUN jeton ; 204 idempotent
    private func delierAppareil(_ etat: EtatMachine, _ t: Int64) -> ResultatMachine {
        guard Self.phasesQuiPeuventSeDelier.contains(etat.phase), etat.enVol == nil, let id = etat.appareilId else {
            return ResultatMachine(etat: etat, journal: "rien à délier")
        }
        // après un 429 : pas avant Retry-After (l'écran dit combien de secondes ; la machine le refuse aussi)
        if t < etat.pasAvant { return ResultatMachine(etat: etat, journal: "« Délier » attend Retry-After (429)") }
        return envoyer(etat, EnvoiMachine(id: "delier_appareil", methode: "POST", chemin: "/v1/appareils/\(id)/delier", corps: "", avecJeton: false), t)
    }

    /// Le service n'est pas joignable et la personne efface quand même : on repart d'un état neuf (SANS_LIEN), sans rien envoyer.
    private func effacerIci(_ etat: EtatMachine) -> ResultatMachine {
        guard Self.phasesQuiPeuventSeDelier.contains(etat.phase) else { return ResultatMachine(etat: etat, journal: "rien à effacer") }
        var neuf = EtatMachine(); neuf.decalageHorloge = etat.decalageHorloge
        return ResultatMachine(etat: neuf, texte: Chaines["liaison.appareil_efface_ici"], effacerJetons: true, journal: "effacé sur l'appareil sans prévenir le service")
    }

    // ---- 5. le renouvellement du jeton
    private func renouveler(_ etat: EtatMachine, _ t: Int64, _ jeton: String) -> ResultatMachine {
        guard etat.phase == .reliee else { return ResultatMachine(etat: etat, journal: "pas reliée") }
        if let debut = etat.renouvellementDebut {
            if t - debut >= Self.grace {
                var n = etat; n.phase = .aVerifier; n.renouvellementDebut = nil; n.renouvellementEnvoi = nil
                return ResultatMachine(etat: n, texte: Chaines["liaison.liaison_verifier"], journal: "jamais l'ancien jeton après 60 s")
            }
            return ResultatMachine(etat: etat, journal: "un renouvellement est déjà en cours")
        }
        let envoi = EnvoiMachine(id: "renouveler", methode: "POST", chemin: "/v1/jetons/renouveler", corps: "{\"jeton_renouvellement\":\(q(jeton))}", avecJeton: true)
        var n = etat; n.renouvellementDebut = t; n.essaisRenouvellement = 1; n.renouvellementEnvoi = envoi
        return envoyer(n, envoi, t)
    }

    /// Un VRAI booléen JSON et vrai : `1` ou `"true"` ne le sont pas (JSONSerialization rend un NSNumber, que Swift convertirait en Bool).
    static func booleenVrai(_ v: Any?) -> Bool {
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return false }
        return n.boolValue
    }

    // ---- 7. les réponses et les codes
    private func reponse(_ etat: EtatMachine, _ t: Int64, _ statut: Int, _ entetes: [String: String], _ corps: [String: Any]) -> ResultatMachine {
        guard let envoi = etat.enVol else { return ResultatMachine(etat: etat, journal: "réponse sans requête en vol") }
        var libre = etat; libre.enVol = nil
        let code = corps["code"] as? String
        if envoi.id == "revue", let r = reponseRevue(libre, t, statut, entetes, code) { return r }
        switch statut {
        case 200...299:
            return succes(libre, envoi, t, corps, entetes)
        case 400:
            var n = libre
            if envoi.id == "creer_lien" { n.phase = .sansLien }
            return ResultatMachine(etat: n, journal: "400 requete_refusee : défaut de l'appli, aucun réessai")
        case 401:
            return repli401(libre, envoi, t, entetes)
        case 403 where code == "liaison_non_confirmee":
            var n = libre; n.phase = .enAttenteDeConfirmation
            return ResultatMachine(etat: n, question: Self.question(libre), journal: "403 liaison_non_confirmee : pas une révocation, la question revient")
        case 403 where code == "appareil_revoque":
            var n = libre; n.phase = .revoquee; n.motif = corps["motif"] as? String; n.renouvellementDebut = nil; n.renouvellementEnvoi = nil
            return ResultatMachine(etat: n, texte: Chaines["liaison.appareil_plus_relie"], verrouiller: true)
        case 403:
            var n = libre; n.phase = .aVerifier
            return ResultatMachine(etat: n, texte: Chaines["liaison.liaison_verifier"], journal: "403 \(code ?? "null")")
        case 404:
            var n = libre; n.phase = .aVerifier
            return ResultatMachine(etat: n, texte: Chaines["liaison.liaison_verifier"], journal: "404 appareil_inconnu : l'identifiant n'est pas celui qui signe")
        case 429:
            let attente = entetes.first { $0.key.lowercased() == "retry-after" }.flatMap { Int64($0.value.trimmingCharacters(in: .whitespaces)) } ?? Self.rythmeSondage
            if envoi.id == "creer_lien" {
                // la création est refusée : retour à SANS_LIEN, « Relier » grisé jusqu'à Retry-After, aucun réessai tout seul
                var n = libre; n.phase = .sansLien; n.pasAvant = t + attente
                return ResultatMachine(etat: n, journal: "429 sur la création du lien : retour à SANS_LIEN, pas avant Retry-After")
            }
            let prochain = max(t + attente, (etat.dernierSondage ?? 0) + Self.rythmeSondage)
            var n = libre; n.pasAvant = max(libre.pasAvant, prochain)
            return ResultatMachine(etat: n, journal: "429 : on attend Retry-After")
        default:
            // une panne du serveur (500, 502, 503…) : un sondage ou un renouvellement repart au tic suivant ; la création du lien, elle, ne repart pas seule
            if envoi.id == "creer_lien" {
                var n = libre; n.phase = .sansLien
                return ResultatMachine(etat: n, journal: "statut \(statut) à la création du lien : retour à SANS_LIEN, aucun réessai")
            }
            return ResultatMachine(etat: libre, journal: "statut \(statut) : on réessaiera")
        }
    }

    /// Les réponses du code de revue que la machine lit à part (200 est dans `succes`, 401 et le reste suivent la règle commune). Aucune ne défait le code
    /// affiché ni ne fait approuver le lien (c'est le sondage qui le dit), sauf 410 : le lien est fini. Rend nil pour les autres statuts.
    private func reponseRevue(_ libre: EtatMachine, _ t: Int64, _ statut: Int, _ entetes: [String: String], _ code: String?) -> ResultatMachine? {
        var n = libre
        switch statut {
        case 400:
            return ResultatMachine(etat: n, journal: "400 requete_refusee sur le code de revue : le code reste affiché, aucun réessai")
        case 403 where code == "code_revue_refuse":
            return ResultatMachine(etat: n, journal: "403 code_revue_refuse : le code reste affiché")
        case 409:
            n.dernierSondage = nil       // déjà approuvé : le sondage le lit tout de suite
            return ResultatMachine(etat: n, journal: "409 deja_approuve : le sondage conclut")
        case 410:
            n.phase = .lienExpire
            return ResultatMachine(etat: n, texte: Chaines["liaison.code_expire_recommence"], journal: "410 lien_expire sur le code de revue")
        case 429:
            let attente = entetes.first { $0.key.lowercased() == "retry-after" }.flatMap { Int64($0.value.trimmingCharacters(in: .whitespaces)) } ?? Self.rythmeSondage
            n.revuePasAvant = t + attente
            return ResultatMachine(etat: n, journal: "429 trop_d_essais sur le code de revue : pas avant Retry-After, le sondage continue")
        default:
            return nil
        }
    }

    /// 401 : un SEUL réessai, avec l'heure du serveur prise dans l'en-tête `Date` ; au second, « liaison à vérifier », sans rien effacer.
    private func repli401(_ libre: EtatMachine, _ envoi: EnvoiMachine, _ t: Int64, _ entetes: [String: String]) -> ResultatMachine {
        let serveur = entetes.first { $0.key.lowercased() == "date" }.flatMap { Self.lireDateHttp($0.value) }
        let essaiPossible = envoi.id != "renouveler" || libre.essaisRenouvellement < Self.essaisRenouvellement
        if !envoi.reessaye401, let serveur, essaiPossible {
            var n = libre
            n.decalageHorloge = serveur - t
            if envoi.id == "renouveler" { n.essaisRenouvellement = libre.essaisRenouvellement + 1 }
            var reessai = envoi; reessai.reessaye401 = true
            return envoyer(n, reessai, t, journal: "401 : un réessai avec l'heure du serveur")
        }
        var n = libre; n.phase = .aVerifier; n.renouvellementDebut = nil; n.renouvellementEnvoi = nil
        return ResultatMachine(etat: n, texte: Chaines["liaison.liaison_verifier"], journal: "401 : liaison à vérifier, rien n'est effacé")
    }

    private func succes(_ libre: EtatMachine, _ envoi: EnvoiMachine, _ t: Int64, _ corps: [String: Any], _ entetes: [String: String]) -> ResultatMachine {
        var n = libre
        switch envoi.id {
        case "creer_lien":
            guard let id = corps["lien_id"] as? String, let code = corps["code_court"] as? String else {
                n.phase = .aVerifier
                return ResultatMachine(etat: n, journal: "réponse de création illisible")
            }
            n.phase = .codeAffiche; n.lienId = id; n.codeCourt = code; n.lienDebut = t; n.dernierSondage = t; n.pasAvant = 0
            n.lienFin = t + Self.dureeRestante(expireLe: corps["expire_le"], entetes: entetes); n.sondagesFinaux = 0
            return ResultatMachine(etat: n, texte: CodeCourt.afficher(code))
        case "sonder":
            switch corps["etat"] as? String {
            case "approuve":
                guard let acces = corps["jeton_acces"] as? String, let renouv = corps["jeton_renouvellement"] as? String, let appareil = corps["appareil_id"] as? String else {
                    n.phase = .aVerifier
                    return ResultatMachine(etat: n, journal: "réponse approuvée illisible")
                }
                n.phase = .enAttenteDeConfirmation; n.appareilId = appareil; n.compteIndice = corps["compte_indice"] as? String; n.iaNom = corps["ia_nom"] as? String
                return ResultatMachine(etat: n, question: Self.question(n), stocker: JetonsMachine(acces: acces, renouvellement: renouv, appareilId: appareil))
            case "expire":
                n.phase = .lienExpire
                return ResultatMachine(etat: n, texte: Chaines["liaison.code_expire_recommence"])
            default:
                // la réponse au DERNIER sondage : s'il n'est pas approuvé, le lien est fini et plus aucune requête ne part
                if envoi.dernier {
                    n.phase = .lienExpire
                    return ResultatMachine(etat: n, texte: Chaines["liaison.code_expire_recommence"])
                }
                return ResultatMachine(etat: n)
            }
        case "revue":          // 200 {nom, plateforme} : le lien est approuvé pour le compte de revue ; le sondage le lit au prochain tic (tout de suite)
            n.dernierSondage = nil
            return ResultatMachine(etat: n)
        case "confirmer":      // 204 sans corps (contrat) : on ne lit rien
            n.phase = .reliee
            return ResultatMachine(etat: n, texte: Chaines["liaison.appareil_relie"])
        case "delier":         // 204 sans corps : on ne lit rien
            n.phase = .deliee
            return ResultatMachine(etat: n, texte: Chaines["liaison.appareil_delie"], effacerJetons: true)
        case "delier_appareil":     // 204 sans corps : l'appareil n'existe plus pour le service, tout ce qu'il savait d'elle s'efface ici aussi
            var neuf = EtatMachine(); neuf.phase = .deliee; neuf.decalageHorloge = libre.decalageHorloge
            return ResultatMachine(etat: neuf, texte: Chaines["liaison.appareil_delie"], effacerJetons: true)
        case "renouveler":
            let appareil = libre.appareilId ?? ""
            n.renouvellementDebut = nil; n.renouvellementEnvoi = nil; n.essaisRenouvellement = 0
            guard let acces = corps["jeton_acces"] as? String, let renouv = corps["jeton_renouvellement"] as? String else {
                n.phase = .aVerifier
                return ResultatMachine(etat: n, journal: "réponse de renouvellement illisible")
            }
            return ResultatMachine(etat: n, stocker: JetonsMachine(acces: acces, renouvellement: renouv, appareilId: appareil))
        case "etat_appareil":
            switch corps["etat"] as? String {
            case "revoque", "perdu":
                let nom = corps["nom"] as? String
                n.phase = .revoquee; n.motif = corps["motif"] as? String; n.appareilRetire = nom == nil; n.demo = false
                return ResultatMachine(etat: n, texte: nom == nil ? Chaines["liaison.appareil_retire"] : Chaines.format("liaison.appareil_delie_2", ["nom": nom!]), verrouiller: true)
            default:
                n.demo = Self.booleenVrai(corps["demo"])
                return ResultatMachine(etat: n)
            }
        default:
            return ResultatMachine(etat: n)
        }
    }
}
