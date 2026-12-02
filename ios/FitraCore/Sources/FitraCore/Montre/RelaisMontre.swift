import Foundation

// Les deux bouts du lien montre ↔ iPhone pour parler à l'IA de la personne : le CLIENT de la montre (il envoie la demande à l'iPhone et rend la réponse
// comme n'importe quel client de conversation) et le RELAIS de l'iPhone (il passe la demande au client du chemin « personne », celui du pont réseau, et
// renvoie chaque élément de la réponse). Une seule conversation à la fois. Rien n'est gardé, aucune relance toute seule.

/// Le client de la MONTRE : « Ouvre Fitra sur ton iPhone » quand l'iPhone ne répond pas ou que son pont est fermé. Il ne touche à AUCUN réseau : tout passe par
/// la passerelle (WatchConnectivity). Le filtre d'identité est celui du chemin « personne », posé sur l'iPhone : le texte ne quitte jamais les appareils de la personne.
public final class ClientConversationViaIPhone: ClientConversation, @unchecked Sendable {
    private let passerelle: any PasserelleMessages
    private let identifiants: @Sendable () -> String

    public init(passerelle: any PasserelleMessages, identifiants: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() }) {
        self.passerelle = passerelle; self.identifiants = identifiants
    }

    public func converser(_ demande: DemandeConversation) async throws -> AsyncStream<ElementDeReponse> {
        guard passerelle.pairAtteignable else { throw ErreurConversation.iPhoneNonPret }
        let requete = identifiants()
        let recus = passerelle.recus()      // AVANT d'envoyer : aucune réponse ne se perd
        let (flux, sortie) = AsyncStream<ElementDeReponse>.makeStream(bufferingPolicy: .unbounded)
        let passerelle = self.passerelle
        let porte = PorteUnique()
        let tache = Task {
            var attendu = 0
            var tampon: [Int: ElementDeReponse] = [:]
            var issue = false
            var ouvert = false
            lecture: for await m in recus {
                if m[MessageMontre.type] == "perdu" { break lecture }                    // le lien s'est coupé
                guard m[MessageMontre.requete] == requete else { continue }              // une autre conversation : pas la nôtre
                if m[MessageMontre.type] == MessageMontre.tErreur {
                    if !ouvert { await porte.echec(MessageMontre.decoderErreur(m[MessageMontre.code] ?? "")); sortie.finish(); return }   // avant le flux : l'appel lève
                    break lecture                                                        // en route : la réponse est interrompue
                }
                guard let (rang, element) = MessageMontre.decoderElement(m), rang >= attendu, tampon[rang] == nil else { continue }       // doublon ou illisible
                tampon[rang] = element
                while let suivant = tampon.removeValue(forKey: attendu) {                // dans l'ordre, même si le lien les a mélangés
                    if !ouvert { ouvert = true; await porte.ouvert() }
                    sortie.yield(suivant)
                    attendu += 1
                    if case .issue = suivant { issue = true }
                }
                if issue { break lecture }
            }
            if !ouvert { await porte.echec(.iPhoneNonPret); sortie.finish(); return }    // rien n'est venu : l'iPhone n'a pas répondu
            if !issue { sortie.yield(.issue(.interrompue)) }                             // coupée en route : ce qui est arrivé reste, jamais relancée seule
            sortie.finish()
        }
        sortie.onTermination = { _ in
            // la personne arrête, ou l'écran se ferme : l'iPhone cesse, et on n'écoute plus
            tache.cancel()
            Task { try? await passerelle.envoyer(MessageMontre.arret(requete: requete)) }
        }
        do {
            try await passerelle.envoyer(MessageMontre.demande(requete: requete, corps: demande.corps))
        } catch {
            tache.cancel(); sortie.onTermination = nil; sortie.finish()
            throw ErreurConversation.iPhoneNonPret
        }
        try await withTaskCancellationHandler { try await porte.attendre() } onCancel: {
            Task { await porte.annuler(); tache.cancel() }
        }
        return flux
    }
}

/// Une porte à usage unique : le premier mot (un élément, ou une erreur) décide si `converser` rend le flux ou lève. Un second mot est ignoré.
private actor PorteUnique {
    private var continuation: CheckedContinuation<Void, any Error>?
    private var resultat: Result<Void, any Error>?

    func ouvert() { rendre(.success(())) }
    func echec(_ e: ErreurConversation) { rendre(.failure(e)) }
    func annuler() { rendre(.failure(CancellationError())) }

    private func rendre(_ r: Result<Void, any Error>) {
        guard resultat == nil else { return }
        resultat = r
        if let c = continuation { continuation = nil; c.resume(with: r) }
    }

    func attendre() async throws {
        if let r = resultat { return try r.get() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in continuation = c }
    }
}

/// Le RELAIS de l'iPhone : il écoute la montre. `client` rend le client du chemin « personne » SI le pont tourne (Fitra ouvert, ordinateur relié), sinon `nil`.
public final class RelaisMontre: @unchecked Sendable {
    private let passerelle: any PasserelleMessages
    private let client: @Sendable () async -> (any ClientConversation)?
    private let verrou = NSLock()
    private var boucle: Task<Void, Never>?
    private var courante: (requete: String, tache: Task<Void, Never>)?

    public init(passerelle: any PasserelleMessages, client: @escaping @Sendable () async -> (any ClientConversation)?) {
        self.passerelle = passerelle; self.client = client
    }

    /// Commence à écouter. Rappelable : une seule écoute.
    public func demarrer() {
        verrou.withLock {
            guard boucle == nil else { return }
            let recus = passerelle.recus()
            boucle = Task { [weak self] in
                for await m in recus { self?.traiter(m) }
            }
        }
    }

    public func arreter() {
        verrou.withLock {
            boucle?.cancel(); boucle = nil
            courante?.tache.cancel(); courante = nil
        }
    }

    private func traiter(_ m: [String: String]) {
        switch m[MessageMontre.type] {
        case MessageMontre.tDemande:
            guard let requete = m[MessageMontre.requete], let corps = m[MessageMontre.corps] else { return }
            verrou.withLock {
                courante?.tache.cancel()        // une seule conversation à la fois : la nouvelle remplace l'ancienne
                courante = (requete, Task { [self] in await servir(requete: requete, corps: corps) })
            }
        case MessageMontre.tArret:
            guard let requete = m[MessageMontre.requete] else { return }
            verrou.withLock { if courante?.requete == requete { courante?.tache.cancel(); courante = nil } }
        default:
            break
        }
    }

    private func servir(requete: String, corps: String) async {
        func refuser(_ e: ErreurConversation) async { try? await passerelle.envoyer(MessageMontre.erreur(requete: requete, e)) }
        guard let client = await client() else { await refuser(.iPhoneNonPret); return }
        let demande: DemandeConversation
        do { demande = try DemandeConversation.depuis(json: Data(corps.utf8)) } catch { await refuser(.demandeRefusee); return }
        let flux: AsyncStream<ElementDeReponse>
        do { flux = try await client.converser(demande) }
        catch let e as ErreurConversation { await refuser(e); return }
        catch { await refuser(.reseau(.injoignable)); return }
        var rang = 0
        for await element in flux {
            if Task.isCancelled { return }
            do { try await passerelle.envoyer(MessageMontre.element(requete: requete, rang: rang, element)) } catch { return }       // la montre est partie
            rang += 1
        }
    }
}
