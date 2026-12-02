import Foundation

// Le filtre d'identité, côté appli : un DÉCORATEUR du client de conversation (`ClientConversationFiltre`). Il passe AVANT l'envoi (et, plus tard,
// APRÈS la réponse, pour remettre en clair), en ÉCHEC FERMÉ : si le filtre refuse, plante ou n'existe pas, RIEN n'est envoyé.
// Le choix du filtre se fait d'après la STRATÉGIE de transport injectée, jamais d'après une adresse (`PolitiqueDeFiltre`).

/// Comment la conversation est transportée et authentifiée : c'est ELLE qui décide du filtre, pas l'adresse du serveur.
public enum StrategieDeTransport: Sendable, Equatable {
    /// La conversation de démonstration de la revue (requête signée par l'appareil, route `/v1/ia/conversation` du service de démo).
    case demo
    /// Un serveur hébergé, ou tout serveur qui n'est pas la démo : FERMÉ jusqu'au port fidèle du filtre (obligatoire avant le droit `heberge`).
    case hebergeOuTiers
    /// Le cockpit de la personne, joint par le pont réseau (contrat-appareil-ia-personne.md) : le filtre y est fait par le cockpit, il est coupé ici et
    /// SEULEMENT ici. Cette stratégie n'est bâtie que par `AuthentificationPersonne`, qui n'existe qu'avec un pont : jamais d'après une adresse tapée.
    case personne
}

/// Ce qui revient du modèle, remis en clair morceau par morceau (le filtre fidèle y remplacera ses alias, même coupés entre deux morceaux).
public protocol FiltreDeRetour: Sendable {
    /// Rend ce qui peut être montré maintenant (le reste, un début d'alias peut-être, est gardé jusqu'au morceau suivant).
    mutating func traiter(_ morceau: String) -> String
    /// La fin de la réponse : rend ce qui était gardé.
    mutating func finir() -> String
}

/// Un retour qui ne change rien (le refus de la démo ne masque rien : il refuse ou il laisse passer).
public struct RetourInchange: FiltreDeRetour {
    public init() {}
    public mutating func traiter(_ morceau: String) -> String { morceau }
    public mutating func finir() -> String { "" }
}

public struct PreparationEnvoi: Sendable {
    public var demande: DemandeConversation
    public var retour: any FiltreDeRetour
    public init(demande: DemandeConversation, retour: any FiltreDeRetour) { self.demande = demande; self.retour = retour }
}

public protocol FiltreIdentite: Sendable {
    /// Examine ce qui va partir : le rend (masqué ou tel quel) avec le filtre de retour, ou LÈVE `ErreurConversation` (rien ne part).
    func preparer(_ demande: DemandeConversation) throws -> PreparationEnvoi
}

/// Le filtre FERMÉ : tout est refusé. C'est celui de tout ce qui n'a pas de filtre.
public struct FiltreFerme: FiltreIdentite {
    public init() {}
    public func preparer(_ demande: DemandeConversation) throws -> PreparationEnvoi { throw ErreurConversation.filtreFerme }
}

/// Le garde-fou TEMPORAIRE de la démonstration : il REFUSE (voir `RefusDemo`). Le dictionnaire de noms reste vide et marqué démo.
public struct FiltreRefusDemo: FiltreIdentite {
    /// Marque du dictionnaire : il est vide, pour la démonstration seulement.
    public static let dictionnaireDemo = (noms: [String](), marque: "demo")

    public init() {}
    public func preparer(_ demande: DemandeConversation) throws -> PreparationEnvoi {
        let motifs = RefusDemo.motifs(dans: demande)
        guard motifs.isEmpty else { throw ErreurConversation.refuseeAvantEnvoi(motifs: motifs.sorted()) }
        return PreparationEnvoi(demande: demande, retour: RetourInchange())
    }
}

/// Le filtre du chemin « personne » : il laisse tout passer, TEL QUEL. Le texte va de ce téléphone à SON ordinateur par le pont (chiffré de bout en bout) et
/// n'atteint aucun tiers ; son cockpit EST la porte qui filtre avant tout modèle extérieur (contrat-appareil-ia-personne.md §6, réponse de la session 3).
/// Filtrer aussi ici abîmerait SA mémoire, qui recevrait des alias à la place des vrais noms. Il n'est coupé que sur la stratégie « personne ».
public struct FiltreCoupePourLaPersonne: FiltreIdentite {
    public init() {}
    public func preparer(_ demande: DemandeConversation) throws -> PreparationEnvoi { PreparationEnvoi(demande: demande, retour: RetourInchange()) }
}

/// L'ENDROIT du choix : le filtre dépend de la stratégie, jamais d'une adresse. La démo a son refus, le chemin « personne » n'a pas de filtre (son cockpit filtre), tout le reste est fermé.
public enum PolitiqueDeFiltre {
    public static func filtre(pour strategie: StrategieDeTransport) -> any FiltreIdentite {
        switch strategie {
        case .demo: return FiltreRefusDemo()
        case .hebergeOuTiers: return FiltreFerme()
        case .personne: return FiltreCoupePourLaPersonne()
        }
    }
}

/// Le décorateur : il applique le filtre de la stratégie avant l'envoi et remet la réponse en clair au retour. Il ne sait rien de la route.
public struct ClientConversationFiltre: ClientConversation, SignalementConversation {
    private let sous: any ClientConversation
    private let filtre: any FiltreIdentite
    /// La stratégie qui a choisi le filtre ET les pièces ; `nil` pour un filtre posé à la main (essais) : alors aucune pièce.
    private let strategie: StrategieDeTransport?
    /// Ce que ce client sait joindre : choisi par la STRATÉGIE (`EnvoiDePieces.pour`), jamais par l'adresse.
    public let pieces: EnvoiDePieces

    /// Le filtre est celui de la STRATÉGIE.
    public init(sous: any ClientConversation, strategie: StrategieDeTransport) {
        self.init(sous: sous, filtre: PolitiqueDeFiltre.filtre(pour: strategie), strategie: strategie, fichiers: nil)
    }

    init(sous: any ClientConversation, filtre: any FiltreIdentite) { self.init(sous: sous, filtre: filtre, strategie: nil, fichiers: nil) }

    private init(sous: any ClientConversation, filtre: any FiltreIdentite, strategie: StrategieDeTransport?, fichiers: (any ExpediteurDePieces)?) {
        self.sous = sous; self.filtre = filtre; self.strategie = strategie
        self.pieces = EnvoiDePieces.pour(strategie: strategie, fichiers: fichiers)
    }

    /// Le même client, avec le client des fichiers du chemin « personne ». Les pièces restent choisies par la STRATÉGIE : la démo garde son image en
    /// ligne (le client des fichiers est ignoré), une stratégie fermée n'en a pas.
    public func avecFichiers(_ fichiers: any ExpediteurDePieces) -> ClientConversationFiltre {
        ClientConversationFiltre(sous: sous, filtre: filtre, strategie: strategie, fichiers: fichiers)
    }

    /// Le signalement passe tel quel : c'est le texte que la PERSONNE choisit d'envoyer, par un geste.
    public func signaler(_ demande: DemandeDeSignalement) async throws {
        guard let s = sous as? any SignalementConversation else { throw ErreurConversation.signalementNonPrisEnCharge }
        try await s.signaler(demande)
    }

    public func converser(_ demande: DemandeConversation) async throws -> AsyncStream<ElementDeReponse> {
        // échec fermé : si le filtre lève, la demande n'est JAMAIS donnée au client
        let preparation = try filtre.preparer(demande)
        let flux = try await sous.converser(preparation.demande)
        return AsyncStream(bufferingPolicy: .unbounded) { c in
            let tache = Task {
                var retour = preparation.retour
                for await element in flux {
                    switch element {
                    case .texte(let t):
                        let s = retour.traiter(t)
                        if !s.isEmpty { c.yield(.texte(s)) }
                    case .issue:
                        // la fin de la réponse : ce que le retour gardait sort AVANT l'issue
                        let reste = retour.finir()
                        if !reste.isEmpty { c.yield(.texte(reste)) }
                        c.yield(element)
                    case .identifiant:
                        c.yield(element)
                    }
                }
                c.finish()
            }
            c.onTermination = { _ in tache.cancel() }
        }
    }
}
