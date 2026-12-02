import Foundation

// Le chemin « personne » (contrat-appareil-ia-personne.md) : l'appli parle à SON IA, sur son ordinateur, par un pont réseau qui tourne DANS l'appli
// (le Fitramobile.xcframework de la session 3 : un nœud WireGuard sans VPN système, derrière un port 127.0.0.1). Ici, seulement ce que l'appli en sait :
// un PROTOCOLE, qu'un faux pont remplit dans les tests et que le vrai xcframework remplira quand il sera déposé.
// Le texte ne passe jamais chez Fitra : il va de ce téléphone à cet ordinateur, chiffré de bout en bout.

/// Ce que le pont dit de lui-même (`Etat()` : un JSON `{etat, chemin, detail}`). L'appli ne s'en sert que pour l'AFFICHER et pour dire pourquoi ça ne
/// marche pas : elle ne branche aucune décision sur des valeurs de `etat` ou de `chemin` que la session 3 n'a pas figées.
public struct EtatPont: Equatable, Sendable {
    public let etat: String
    public let chemin: String
    public let detail: String
    /// Ce que l'ORDINATEUR a dit de ce téléphone : `en_attente` (la personne n'a pas encore dit oui sur son Mac), `autorise`, `revoque` ; vide tant qu'il n'a rien dit.
    public let appareil: String

    public init(etat: String, chemin: String, detail: String, appareil: String = "") {
        self.etat = etat; self.chemin = chemin; self.detail = detail; self.appareil = appareil
    }

    /// Le pont n'a rien dit de lisible.
    public static let inconnu = EtatPont(etat: "inconnu", chemin: "", detail: "")

    /// Lit le JSON du pont. Une clé absente devient un texte vide ; un JSON illisible (ou qui n'est pas un objet) rend `nil`.
    public static func depuis(json texte: String) -> EtatPont? {
        guard let donnees = texte.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any] else { return nil }
        return EtatPont(etat: o["etat"] as? String ?? "", chemin: o["chemin"] as? String ?? "", detail: o["detail"] as? String ?? "", appareil: o["appareil"] as? String ?? "")
    }
}

/// Pourquoi le pont n'a pas démarré. Les cinq codes sont ceux du Fitramobile.xcframework (session 3) ; tout autre message est gardé tel quel.
public enum ErreurPont: Error, Equatable, Sendable {
    /// La clé d'association du code a expiré (elle dure 5 minutes, et ne sert qu'une fois).
    case cleExpiree
    /// Le service de liaison (Headscale) n'a pas répondu.
    case controleInjoignable
    /// L'ordinateur de la personne n'a pas répondu.
    case pairInjoignable
    /// L'empreinte de l'ordinateur n'est pas celle du code : on ne s'y relie pas.
    case empreinte
    /// Ce n'est pas un code Fitra lisible.
    case qrInvalide
    /// L'ordinateur a retiré ce téléphone de sa table (l'état du pont dit `revoque`) : il faut le relier de nouveau.
    case appareilRevoque
    /// `interne` du pont (dossier illisible, coffre absent…), ce pont n'est pas dans cette version de l'appli, ou un code que cette version ne connaît pas.
    case autre(String)

    /// Les codes du pont, dans l'ordre où on les cherche dans un message.
    static let codes: [(texte: String, erreur: ErreurPont)] = [
        ("cle_expiree", .cleExpiree), ("controle_injoignable", .controleInjoignable), ("pair_injoignable", .pairInjoignable),
        ("empreinte", .empreinte), ("qr_invalide", .qrInvalide)
    ]

    /// Le code ne vaut plus rien : la personne doit scanner un NOUVEAU code (expiré ou usé, autre ordinateur, code illisible). Les pannes de réseau, elles,
    /// se réessaient avec le même.
    public var exigeUnNouveauCode: Bool {
        switch self {
        case .cleExpiree, .empreinte, .qrInvalide, .appareilRevoque: true
        case .controleInjoignable, .pairInjoignable, .autre: false
        }
    }

    /// Reconnaît le code dans le message d'une erreur du pont (« qr_invalide », ou une phrase qui le contient) ; sinon `autre`.
    public static func depuis(message: String) -> ErreurPont {
        let bas = message.lowercased()
        return codes.first { bas.contains($0.texte) }?.erreur ?? .autre(message)
    }
}

/// Le pont réseau : un nœud privé dans l'appli, derrière un port local. Une seule instance à la fois ; `fermer` est RAPPELABLE (rien ne se passe la
/// deuxième fois).
public protocol PontReseau: Sendable {
    /// Le port 127.0.0.1 du pont tant qu'il tourne ; `nil` avant le démarrage et après `fermer`.
    var port: Int? { get }
    /// Démarre le pont. `qr` : le texte du code, TEL QUEL (le pont le lit lui-même), la MÊME chaîne à chaque ouverture de l'appli : la clé d'association ne
    /// sert qu'à la première inscription, ensuite l'état du nœud est dans `dossier` (ou le coffre). Bloquant côté pont (4 à 70 s) : jamais sur le fil
    /// principal. Rend le port 127.0.0.1. Lève `ErreurPont`.
    /// `portPrefere` (contrat du mandataire 1.0.3, d82fa14) : le port GARDÉ de l'installation, 0 au tout premier démarrage. Le pont le prend s'il est
    /// libre, sinon un autre (le repli), et rend le port PRIS : l'appli garde le port rendu, jamais celui qu'elle a demandé.
    func demarrer(qr: String, dossier: URL, portPrefere: Int) async throws -> Int
    /// L'adresse d'amorçage du mandataire (`AdresseAmorce(vers)` du contrat 1.0.3) : c'est le pont qui la BÂTIT, jamais l'appli (après un repli, le port
    /// gardé peut appartenir à une autre appli : lui envoyer l'amorçage, ce serait lui donner le jeton). `nil` sans pont démarré, si `vers` n'est pas un
    /// chemin sûr, ou si ce pont ne la connaît pas (le xcframework 1.0.1).
    func adresseAmorce(vers: String) -> String?
    /// Le jeton du pont (`FitramobileJeton()`, version 1.0.1) : 127.0.0.1 est partagé par TOUTES les applis du téléphone ; chaque requête vers le pont doit
    /// le porter (`X-Fitra-Pont`), sinon le pont répond 401 `jeton_pont`. LU À LA DEMANDE à chaque requête, jamais gardé ni écrit ni journalisé ; `nil`
    /// quand le pont ne tourne pas.
    func jeton() -> String?
    func etat() -> EtatPont
    func fermer()
}

public extension PontReseau {
    /// Sans port gardé (la première fois) : 0, le pont choisit.
    func demarrer(qr: String, dossier: URL) async throws -> Int { try await demarrer(qr: qr, dossier: dossier, portPrefere: 0) }
}

/// Le pont de cette version tant que le Fitramobile.xcframework n'est pas embarqué : il ne démarre rien et le dit.
public final class PontNonEmbarque: PontReseau {
    public static let code = "pont_non_embarque"
    public init() {}
    public var port: Int? { nil }
    public func demarrer(qr: String, dossier: URL, portPrefere: Int) async throws -> Int { throw ErreurPont.autre(Self.code) }
    public func adresseAmorce(vers: String) -> String? { nil }
    public func jeton() -> String? { nil }
    public func etat() -> EtatPont { EtatPont(etat: "absent", chemin: "", detail: Self.code) }
    public func fermer() {}
}
