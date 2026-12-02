// Compilé SEULEMENT dans la variante Développeur (condition DEVELOPPEUR de l'appli) et dans les tests du paquet (SWIFT_PACKAGE) : jamais dans l'App Store
// (consigne du propriétaire : aucune voix en ligne à clé, aucun champ de clé, aucun guide vers une page de clés).
#if DEVELOPPEUR || SWIFT_PACKAGE
import Foundation
import FitraCore

/// Le transport des voix en ligne : HTTPS vers EXACTEMENT l'API d'un fournisseur du catalogue (`Fournisseur.toutesLesBases`), et nulle part ailleurs (ni Fitra, ni un autre
/// hôte, ni un port, ni le clair). C'est `TransportFluxURLSession` (sans cookie, sans cache, sans redirection suivie, éphémère). Rien n'est journalisé.
public enum TransportsVoix {
    public enum Refus: Error, Equatable { case adresseRefusee }

    public static func baseAutorisee(_ base: String) -> Bool { Fournisseur.toutesLesBases.contains(base) }

    /// Le transport de production vers cette adresse (celle du fournisseur, ou de sa région), vérifiée.
    public static func production(_ base: String) throws -> any TransportFlux { try https(base) }

    /// `configuration` : pour les essais seulement (un faux protocole) ; l'adresse, elle, reste vérifiée.
    static func https(_ base: String, configuration: URLSessionConfiguration = .ephemeral) throws -> TransportFluxURLSession {
        guard baseAutorisee(base), let u = URL(string: base) else { throw Refus.adresseRefusee }
        return try TransportFluxURLSession(base: u, configuration: configuration)
    }
}

/// Où va le son, pendant qu'il arrive : du PCM 16 bits mono, petit-boutiste, à la fréquence annoncée par `debut`.
public protocol SortieSon: Sendable {
    func debut(frequence: Int)
    func jouer(_ pcm: Data)
    func fin()
}

public enum ResultatListe: Sendable, Equatable {
    /// `gardee` : la liste vient du secours (pas de réseau pour la relire) ; l'écran le dit.
    case voix([VoixEnLigne], gardee: Bool)
    case echec(ErreurVoix)
}

public enum ResultatLectureVoix: Sendable, Equatable { case finie, arretee, echec(ErreurVoix) }

/// Les voix en ligne, de bout en bout, sans interface (l'écran de l'iPhone l'appelle). Rien ne part chez un fournisseur sans son ACCORD (qui le nomme), sans la CLÉ
/// de la personne, ou après l'arrêt annoncé de son service. La clé ne va que dans l'en-tête de SON fournisseur.
public struct ServiceVoixEnLigne: Sendable {
    private let cles: any CoffreDeClesVoix
    private let accords: any StockageAccordsVoix
    private let listes: any StockageListesVoix
    private let horloge: @Sendable () -> Int64
    private let transport: @Sendable (String) throws -> any TransportFlux

    public init(cles: any CoffreDeClesVoix, accords: any StockageAccordsVoix, listes: any StockageListesVoix,
                horloge: @escaping @Sendable () -> Int64 = { Int64((Date().timeIntervalSince1970 * 1000).rounded()) },
                transport: @escaping @Sendable (String) throws -> any TransportFlux = { try TransportsVoix.production($0) }) {
        self.cles = cles; self.accords = accords; self.listes = listes; self.horloge = horloge; self.transport = transport
    }

    /// Le service de l'appli : tout au Trousseau, le vrai transport.
    public static func duTelephone() -> ServiceVoixEnLigne {
        let r = RangementVoixTrousseau()
        return ServiceVoixEnLigne(cles: r, accords: r, listes: r)
    }

    public func accordDonne(_ f: Fournisseur) -> Bool { accords.accord(f) == AccordVoix.valeur(f) }
    @discardableResult public func accepter(_ f: Fournisseur) -> Bool { (try? accords.garderAccord(f, AccordVoix.valeur(f))) != nil }
    @discardableResult public func refuser(_ f: Fournisseur) -> Bool { (try? accords.garderAccord(f, nil)) != nil }
    public func aUneCle(_ f: Fournisseur) -> Bool { cles.cle(f) != nil }
    public func region(_ f: Fournisseur) -> String? { cles.region(f) }

    /// Garde la région de la ressource (Azure) si elle est l'une des siennes ; la liste gardée est effacée (une autre région, d'autres voix). Faux sinon.
    @discardableResult public func garderRegion(_ f: Fournisseur, _ region: String) -> Bool {
        guard f.demandeRegion, f.base(region: region) != nil else { return false }
        do { try cles.garderRegion(f, region); try listes.garderListe(f, nil); return true } catch { return false }
    }

    /// Garde la clé collée si elle est valable (et efface la liste gardée : elle était peut-être celle d'une autre clé).
    public func garderCle(_ f: Fournisseur, _ saisie: String) -> SaisieCle {
        let s = Cles.normaliser(saisie)
        if case .valide(let c) = s {
            do { try cles.garderCle(f, c.valeur); try listes.garderListe(f, nil) } catch { return .refusee("coffre") }
        }
        return s
    }

    /// « Oublier ma clé » : la clé, la liste gardée ET l'accord. Les trois sont toujours tentées ; faux si l'une n'a pas pu être effacée.
    @discardableResult public func oublier(_ f: Fournisseur) -> Bool {
        let a = (try? cles.oublierCle(f)) != nil
        let b = (try? listes.garderListe(f, nil)) != nil
        let c = (try? accords.garderAccord(f, nil)) != nil
        let d = (try? cles.garderRegion(f, nil)) != nil
        return a && b && c && d
    }
    @discardableResult public func oublierTout() -> Bool { Fournisseur.allCases.map { oublier($0) }.allSatisfy { $0 } }

    /// Nil si le fournisseur peut servir maintenant ; sinon, pourquoi pas.
    public func pret(_ f: Fournisseur) -> ErreurVoix? {
        if !f.actif(horloge()) { return .serviceArrete }
        if !accordDonne(f) { return .accordManquant }
        if !aUneCle(f) { return .cleAbsente }
        if f.demandeRegion && f.base(region: cles.region(f)) == nil { return .regionAbsente }
        return nil
    }
    public func prets() -> [Fournisseur] { Fournisseur.allCases.filter { pret($0) == nil } }

    /// La liste des voix du fournisseur, relue à l'ouverture du menu (voir `PolitiqueCache`). `forcer` : relire même une liste fraîche.
    public func voix(_ f: Fournisseur, forcer: Bool = false) async -> ResultatListe {
        if let e = pret(f) { return .echec(e) }
        guard f.listeParLApi else { return .voix(ListesVoix.documentees(f), gardee: false) }
        let gardee = listes.liste(f)
        let maintenant = horloge()
        if !forcer, let gardee, PolitiqueCache.decider(lueLeMs: gardee.lueLeMs, maintenantMs: maintenant) == .frais { return .voix(gardee.voix, gardee: false) }
        guard let cle = cles.cle(f) else { return .echec(.cleAbsente) }
        guard let base = f.base(region: cles.region(f)) else { return .echec(.regionAbsente) }
        var toutes: [VoixEnLigne] = []
        var vus = Set<String>()
        var page: String? = nil
        var n = 0
        do {
            repeat {
                guard let r = RequetesVoix.liste(f, cle: cle, page: page) else { break }
                let rep = try await transport(base).ouvrir(r)
                let corps = try await Self.lireBorne(rep, max: 4 * 1024 * 1024)
                guard (200...299).contains(rep.statut) else {
                    return echecDeListe(f, ClasserErreur.classer(f, statut: rep.statut, corps: corps.map { String(decoding: $0, as: UTF8.self) }), gardee)
                }
                guard let corps, let p = ListesVoix.page(f, String(decoding: corps, as: UTF8.self)) else { return echecDeListe(f, .reponseIllisible, gardee) }
                for v in p.voix where vus.insert(v.id).inserted { toutes.append(v) }
                page = p.suivant
                n += 1
            } while page != nil && n < ReglagesVoix.pagesMax
        } catch {
            return echecDeListe(f, .reseau, gardee)
        }
        try? listes.garderListe(f, ListeGardee(lueLeMs: maintenant, voix: toutes))
        return .voix(toutes, gardee: false)
    }

    private func echecDeListe(_ f: Fournisseur, _ e: ErreurVoix, _ gardee: ListeGardee?) -> ResultatListe {
        switch PolitiqueCache.apresEchec(e, lueLeMs: gardee?.lueLeMs, maintenantMs: horloge()) {
        case .secours: return .voix(gardee?.voix ?? [], gardee: true)
        case .purger: try? listes.garderListe(f, nil); return .echec(e)
        case .erreur: return .echec(e)
        }
    }

    /// Lit `texte` à voix haute par la voix `voix` du fournisseur, EN FLUX : chaque morceau de son est joué dès qu'il arrive. Un long texte part en plusieurs
    /// demandes. `arreter` (et l'annulation de la tâche) est relu entre chaque morceau : « Arrêter » coupe la connexion.
    public func lire(_ f: Fournisseur, voix: String, texte: String, langue: String, sortie: any SortieSon,
                     arreter: @escaping @Sendable () -> Bool = { false }) async -> ResultatLectureVoix {
        if let e = pret(f) { return .echec(e) }
        guard RequetesVoix.idValable(f, voix) else { return .echec(.voixRefusee) }
        guard let cle = cles.cle(f) else { return .echec(.cleAbsente) }
        guard let base = f.base(region: cles.region(f)) else { return .echec(.regionAbsente) }
        let segments = DecoupeTexte.decouper(texte, max: min(ReglagesVoix.segmentMax, f.maxCaracteres))
        guard !segments.isEmpty else { return .finie }
        sortie.debut(frequence: f.frequence)
        defer { sortie.fin() }
        do {
            for s in segments {
                if arreter() || Task.isCancelled { return .arretee }
                guard let r = RequetesVoix.synthese(f, cle: cle, voix: voix, texte: s, langue: langue) else { return .echec(.voixRefusee) }
                let rep = try await transport(base).ouvrir(r)
                guard (200...299).contains(rep.statut) else {
                    let corps = try await Self.lireBorne(rep, max: 64 * 1024)
                    return .echec(ClasserErreur.classer(f, statut: rep.statut, corps: corps.map { String(decoding: $0, as: UTF8.self) }))
                }
                if f.sonEnJson {
                    // le son en entier (Google) : lu, extrait, puis joué par tranches (l'arrêt reste possible entre deux tranches)
                    guard let corps = try await Self.lireBorne(rep, max: 16 * 1024 * 1024), let son = ListesVoix.sonGoogle(String(decoding: corps, as: UTF8.self)) else {
                        return .echec(.reponseIllisible)
                    }
                    var pcm = AssembleurPcm()
                    var i = 0
                    while i < son.count {
                        if arreter() || Task.isCancelled { return .arretee }
                        let n = min(9_600, son.count - i)
                        let b = pcm.ajouter(son.subdata(in: (son.startIndex + i)..<(son.startIndex + i + n)))
                        if !b.isEmpty { sortie.jouer(b) }
                        i += n
                    }
                    _ = pcm.finir()
                    continue
                }
                var pcm = AssembleurPcm()
                for try await morceau in rep.corps {
                    if arreter() || Task.isCancelled { return .arretee }
                    let b = pcm.ajouter(morceau)
                    if !b.isEmpty { sortie.jouer(b) }
                }
                _ = pcm.finir()
            }
        } catch is CancellationError {
            return .arretee
        } catch {
            return .echec(.reseau)
        }
        return .finie
    }

    /// « Tester la voix » : la phrase d'essai, par cette voix.
    public func essayer(_ f: Fournisseur, voix: String, langue: String, sortie: any SortieSon, arreter: @escaping @Sendable () -> Bool = { false }) async -> ResultatLectureVoix {
        await lire(f, voix: voix, texte: TextesVoix.texte("phraseEssai"), langue: langue, sortie: sortie, arreter: arreter)
    }

    /// Le corps entier, ou nil s'il dépasse `max`.
    static func lireBorne(_ rep: ReponseEnFlux, max: Int) async throws -> Data? {
        var d = Data()
        for try await m in rep.corps {
            if d.count + m.count > max { return nil }
            d.append(m)
        }
        return d
    }
}
#endif
