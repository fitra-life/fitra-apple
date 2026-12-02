import Foundation

// L'implémentation du client de conversation qui parle SSE : `POST <chemin>` avec le corps JSON de la demande, la réponse en flux
// (`texte`, `fin`, `quota`, `erreur`). Elle ne sait RIEN de la façon de s'authentifier : c'est une STRATÉGIE injectée
// (`AuthentificationDeRequete`). Pour la démonstration, la requête est signée par l'appareil (FITRA-SIG-V1, audience `ia`) ; pour le cockpit de la
// personne, ce sera le réseau qui authentifie (contrat-appareil-ia-personne.md §3), sans signature.

/// Comment une requête prouve qui l'envoie.
public protocol AuthentificationDeRequete: Sendable {
    /// La STRATÉGIE de transport que cette authentification sert : c'est elle, jamais l'adresse du serveur, qui décide du filtre d'identité.
    var strategie: StrategieDeTransport { get }
    /// Rend la requête prête à partir (en-têtes posés). Appelée à CHAQUE envoi : un nonce neuf à chaque tour.
    func authentifier(_ requete: RequeteHttp) async throws -> RequeteHttp
    /// Après un 401 : la stratégie peut-elle corriger quelque chose avec ce que la réponse apprend (l'heure du serveur) ? Vrai = un réessai, UN SEUL.
    func apprendreDuRefus401(enTetes: [String: String]) async -> Bool
}

extension AuthentificationDeRequete {
    public func apprendreDuRefus401(enTetes: [String: String]) async -> Bool { false }
}

/// Ce qu'il faut pour signer au nom de l'appareil : son identifiant, sa clé, et l'écart d'horloge que la liaison a appris.
public struct IdentiteSignante: Sendable {
    public let appareilId: String
    public let signataire: any Signataire
    public let decalageHorloge: Int64
    public init(appareilId: String, signataire: any Signataire, decalageHorloge: Int64) {
        self.appareilId = appareilId; self.signataire = signataire; self.decalageHorloge = decalageHorloge
    }
}

public protocol FournisseurIdentite: Sendable {
    /// L'identité de l'appareil RELIÉ ET CONFIRMÉ. Lève `ErreurLiaison` s'il ne l'est pas (non confirmé, révoqué, jamais relié).
    func identiteSignante() async throws -> IdentiteSignante
}

/// La stratégie de la démonstration : la requête est signée par la clé de l'appareil (FITRA-SIG-V1), avec l'audience donnée (`ia`). Aucun jeton :
/// la preuve est la signature, plus l'état de l'appareil lu au compte par le service.
public final class AuthentificationSigneeParAppareil: AuthentificationDeRequete, @unchecked Sendable {
    /// Au-delà de cet écart (secondes) entre notre heure signée et la `Date` du serveur, un 401 vaut la peine d'un réessai.
    public static let toleranceHorloge: Int64 = 2

    public let strategie = StrategieDeTransport.demo

    private let audience: String
    private let fournisseur: any FournisseurIdentite
    private let horloge: any Horloge
    private let nonces: @Sendable () -> String
    private let verrou = NSLock()
    private var appris: Int64 = 0
    private var dernierHorodatage: Int64?

    public init(audience: String, fournisseur: any FournisseurIdentite, horloge: any Horloge, nonces: @escaping @Sendable () -> String = { Nonce.generer() }) {
        self.audience = audience; self.fournisseur = fournisseur; self.horloge = horloge; self.nonces = nonces
    }

    public func authentifier(_ r: RequeteHttp) async throws -> RequeteHttp {
        let identite = try await fournisseur.identiteSignante()
        let horodatage = verrou.withLock { () -> Int64 in
            let t = horloge.maintenant() + identite.decalageHorloge + appris
            dernierHorodatage = t
            return t
        }
        let nonce = nonces()
        let signee = try Canonique.signer(identite.signataire, audience: audience, methode: r.methode, chemin: r.chemin, horodatage: horodatage,
                                          nonce: nonce, corps: r.corps, appareilId: identite.appareilId)
        var sortie = r
        sortie.enTetes["X-Fitra-Appareil"] = identite.appareilId
        sortie.enTetes["X-Fitra-Horodatage"] = String(horodatage)
        sortie.enTetes["X-Fitra-Nonce"] = nonce
        sortie.enTetes["X-Fitra-Signature"] = signee.signatureB64
        return sortie
    }

    public func apprendreDuRefus401(enTetes: [String: String]) async -> Bool {
        guard let texte = enTetes.first(where: { $0.key.lowercased() == "date" })?.value, let date = Self.lireDateHttp(texte) else { return false }
        let serveur = Int64(date.timeIntervalSince1970)
        return verrou.withLock {
            guard let envoye = dernierHorodatage else { return false }
            let ecart = serveur - envoye
            guard abs(ecart) > Self.toleranceHorloge else { return false }
            appris += ecart
            return true
        }
    }

    static func lireDateHttp(_ texte: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: texte)
    }
}

/// Le client de conversation en flux SSE.
public final class ClientConversationSSE: ClientConversation, SignalementConversation, @unchecked Sendable {
    /// Un flux qui envoie plus d'octets que cela est abandonné (une réponse fait 600 jetons au plus : quelques Ko).
    public static let fluxMax = 1_048_576
    /// On ne lit jamais plus que cela du corps d'une erreur.
    static let corpsErreurMax = 8_192

    private let transport: any TransportFlux
    private let chemin: String
    private let cheminSignalement: String?
    private let authentification: any AuthentificationDeRequete
    private let identifiantObligatoire: Bool

    public init(transport: any TransportFlux, chemin: String, cheminSignalement: String? = nil, authentification: any AuthentificationDeRequete,
                identifiantObligatoire: Bool = true) {
        self.transport = transport; self.chemin = chemin; self.cheminSignalement = cheminSignalement
        self.authentification = authentification; self.identifiantObligatoire = identifiantObligatoire
    }

    /// La stratégie de transport de ce client (celle de son authentification).
    public var strategie: StrategieDeTransport { authentification.strategie }

    /// Ce client, PRÉCÉDÉ du filtre d'identité de sa stratégie (échec fermé). C'est ce client-là que l'appli utilise.
    public func filtre() -> ClientConversationFiltre { ClientConversationFiltre(sous: self, strategie: strategie) }

    public func converser(_ demande: DemandeConversation) async throws -> AsyncStream<ElementDeReponse> {
        let modele = RequeteHttp(methode: "POST", chemin: chemin, enTetes: ["Content-Type": "application/json", "Accept": "text/event-stream"], corps: demande.corps)
        let reponse = try await ouvrir(modele)
        guard reponse.statut == 200 else { throw await Self.erreurAvantLeFlux(reponse) }
        guard reponse.enTete("content-type")?.lowercased().hasPrefix("text/event-stream") == true else {
            throw ErreurConversation.reponseInattendue(statut: 200)
        }
        return Self.flux(de: reponse, interprete: InterpreteFluxIA(identifiantObligatoire: identifiantObligatoire))
    }

    /// Le signalement d'une réponse : `POST` signé comme la conversation, `202` quand il est reçu.
    public func signaler(_ demande: DemandeDeSignalement) async throws {
        guard let chemin = cheminSignalement else { throw ErreurConversation.signalementNonPrisEnCharge }
        let modele = RequeteHttp(methode: "POST", chemin: chemin, enTetes: ["Content-Type": "application/json", "Accept": "application/json"], corps: demande.corps)
        let reponse = try await ouvrir(modele)
        guard reponse.statut == 202 else { throw await Self.erreurAvantLeFlux(reponse) }
    }

    /// Authentifie et envoie ; après un 401 que l'authentification sait expliquer (l'heure du serveur), réessaie UNE fois, avec un nonce neuf.
    private func ouvrir(_ modele: RequeteHttp) async throws -> ReponseEnFlux {
        var reessaye = false
        while true {
            let prete: RequeteHttp
            do { prete = try await authentification.authentifier(modele) }
            catch let e as ErreurLiaison { throw Self.depuisLiaison(e) }
            catch is CancellationError { throw CancellationError() }
            catch let e as ErreurConversation { throw e }
            catch { throw ErreurConversation.nonRelie }
            let reponse: ReponseEnFlux
            do { reponse = try await transport.ouvrir(prete) }
            catch let e as ErreurReseau { throw ErreurConversation.reseau(e) }
            if reponse.statut == 401, !reessaye, await authentification.apprendreDuRefus401(enTetes: reponse.enTetes) {
                reessaye = true
                continue
            }
            return reponse
        }
    }

    static func depuisLiaison(_ e: ErreurLiaison) -> ErreurConversation {
        switch e {
        case .nonConfirmee: return .liaisonNonConfirmee
        case .revoque: return .appareilRevoque
        default: return .nonRelie
        }
    }

    // MARK: - avant le flux

    static func erreurAvantLeFlux(_ r: ReponseEnFlux) async -> ErreurConversation {
        let code = await codeDuCorps(r)
        let attente = r.enTete("retry-after").flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0 >= 0 ? $0 : nil }
        if let refus = Self.refusDePiece(statut: r.statut, code: code) { return refus }
        switch r.statut {
        case 400: return .demandeRefusee
        case 401: return code == "jeton_pont" ? .refuse(code: code) : .nonAutorise      // le pont refuse le jeton (il vient de se renouveler)
        case 403:
            switch code {
            case "appareil_revoque": return .appareilRevoque
            case "liaison_non_confirmee": return .liaisonNonConfirmee
            default: return .refuse(code: code)
            }
        case 404: return .nonOuverte
        case 413: return .conversationTropLongue
        case 415: return .formatRefuse
        case 429: return code == "quota_atteint" ? .quotaAtteint(attendreSecondes: attente) : .tropDEssais(attendreSecondes: attente)
        case 502:
            // le pont ne peut pas joindre l'ordinateur de la personne (chemin « personne »)
            switch code {
            case "empreinte": return .refuse(code: code)
            case "pair_injoignable": return .indisponible(attendreSecondes: nil)
            default: return .reponseInattendue(statut: 502)
            }
        case 503: return .indisponible(attendreSecondes: attente)
        default: return .reponseInattendue(statut: r.statut)
        }
    }

    /// Les refus d'une pièce : par la démo (contrat-ia-demo.md §10) 400 `piece_refusee`, 413 `piece_trop_grande` ; par l'ordinateur 400 `piece_inconnue`.
    /// Les autres 400 et 413 gardent leur lecture.
    public static func refusDePiece(statut: Int, code: String?) -> ErreurConversation? {
        switch (statut, code) {
        case (400, "piece_refusee"): return .piece(.refusee(code: code))
        case (413, "piece_trop_grande"): return .piece(.tropGrandePourLaDemo)
        // le chemin « personne » : l'ordinateur ne connaît pas (ou plus) une pièce (inconnue, expirée, ou d'un autre appareil)
        case (400, "piece_inconnue"): return .piece(.expiree)
        default: return nil
        }
    }

    /// Le `code` du corps JSON d'une erreur ; le corps est lu sur 8 Kio au plus.
    private static func codeDuCorps(_ r: ReponseEnFlux) async -> String? {
        var d = Data()
        do { for try await m in r.corps { d.append(m); if d.count >= corpsErreurMax { break } } } catch { }
        return ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["code"] as? String
    }

    // MARK: - le flux

    static func flux(de reponse: ReponseEnFlux, interprete depart: InterpreteFluxIA) -> AsyncStream<ElementDeReponse> {
        AsyncStream(bufferingPolicy: .unbounded) { c in
            let tache = Task {
                var decodeur = DecodeurSSE()
                var interprete = depart
                var issue = false
                var octets = 0
                do {
                    lecture: for try await morceau in reponse.corps {
                        octets += morceau.count
                        if octets > fluxMax {
                            c.yield(.issue(.erreur(.protocole, reessayer: false, reessayerApres: nil))); issue = true
                            break lecture
                        }
                        for e in try decodeur.ajouter(morceau) {
                            for element in interprete.interpreter(e) {
                                c.yield(element)
                                if case .issue = element { issue = true }
                            }
                            if issue { break lecture }
                        }
                    }
                } catch is ErreurSSE {
                    c.yield(.issue(.erreur(.protocole, reessayer: false, reessayerApres: nil))); issue = true
                } catch {
                    // une panne du réseau en route, ou l'annulation : pas d'issue du service, la réponse est interrompue
                }
                if !issue { c.yield(.issue(.interrompue)) }
                c.finish()
            }
            c.onTermination = { _ in tache.cancel() }
        }
    }
}

/// La stratégie « démo » : l'adresse, l'audience et les chemins du contrat-ia-demo.md v2.
public enum ClientIADemo {
    /// À CONFIRMER avec la session 2 : l'option A du contrat place la route sur coeur.fitra.life (le texte ne passe pas par le compte).
    public static var base: URL { LiensFitra.baseConversation }
    public static let audience = "ia"
    public static let chemin = "/v1/ia/conversation"
    public static let cheminSignalement = "/v1/ia/signalement"

    /// Le client de la démonstration : requête signée par l'appareil, flux en HTTPS, PRÉCÉDÉ du filtre de la stratégie « démo » (le refus).
    public static func creer(fournisseur: any FournisseurIdentite, horloge: any Horloge, transport: (any TransportFlux)? = nil,
                             nonces: @escaping @Sendable () -> String = { Nonce.generer() }) throws -> ClientConversationFiltre {
        try brut(fournisseur: fournisseur, horloge: horloge, transport: transport, nonces: nonces).filtre()
    }

    /// Le client SANS filtre : pour les essais seulement (l'appli n'emploie que `creer`).
    static func brut(fournisseur: any FournisseurIdentite, horloge: any Horloge, transport: (any TransportFlux)? = nil,
                     nonces: @escaping @Sendable () -> String = { Nonce.generer() }) throws -> ClientConversationSSE {
        let t: any TransportFlux = try transport ?? TransportFluxURLSession(base: base)
        let auth = AuthentificationSigneeParAppareil(audience: audience, fournisseur: fournisseur, horloge: horloge, nonces: nonces)
        return ClientConversationSSE(transport: t, chemin: chemin, cheminSignalement: cheminSignalement, authentification: auth)
    }
}
