import Foundation

// La montre parle à l'IA de la personne PAR L'IPHONE (contrat-appareil-ia-personne.md §5.3) : watchOS n'ouvre aucune connexion réseau « bas niveau », et le
// pont réseau ne tourne que dans l'appli de l'iPhone, appli ouverte. Les messages passent par WatchConnectivity ; ici, tout ce que l'hôte peut prouver,
// contre une FAUSSE passerelle : le codec des messages, le client de la montre, le relais de l'iPhone. Le texte va de la montre à l'iPhone à l'ordinateur de la
// personne : il ne passe par aucun service de Fitra.

/// L'un des deux bouts du lien montre ↔ iPhone (WatchConnectivity en vrai). Des messages de TEXTES seulement.
public protocol PasserelleMessages: Sendable {
    /// Le pair répond-il maintenant ? (côté montre : l'iPhone est joignable, donc Fitra y est ouvert)
    var pairAtteignable: Bool { get }
    /// Lève `ErreurPasserelle.nonAtteignable` quand le pair ne répond pas.
    func envoyer(_ message: [String: String]) async throws
    /// Les messages que le pair envoie, plus `MessageMontre.perdu` quand le lien se coupe.
    func recus() -> AsyncStream<[String: String]>
}

public enum ErreurPasserelle: Error, Equatable, Sendable { case nonAtteignable }

/// Les messages du lien. Types : `demande` et `arret` (montre → iPhone) ; `el` (un élément de la réponse) et `err` (la conversation n'a pas pu s'ouvrir)
/// (iPhone → montre) ; `perdu` (fabriqué par la passerelle quand le lien se coupe). Chaque message d'une conversation porte son identifiant de requête.
public enum MessageMontre {
    public static let type = "t", requete = "r", rang = "n", genre = "k", valeur = "v", corps = "d", code = "c"
    public static let tDemande = "demande", tArret = "arret", tElement = "el", tErreur = "err"

    /// Fabriqué par la passerelle, jamais envoyé : le lien s'est coupé.
    public static let perdu: [String: String] = [type: "perdu"]

    public static func demande(requete r: String, corps c: Data) -> [String: String] {
        [type: tDemande, requete: r, corps: String(decoding: c, as: UTF8.self)]
    }

    public static func arret(requete r: String) -> [String: String] { [type: tArret, requete: r] }

    public static func element(requete r: String, rang n: Int, _ e: ElementDeReponse) -> [String: String] {
        var m: [String: String] = [type: tElement, requete: r, rang: String(n)]
        switch e {
        case .identifiant(let id): m[genre] = "id"; m[valeur] = id
        case .texte(let t): m[genre] = "texte"; m[valeur] = t
        case .issue(let i): m[genre] = "issue"; m[valeur] = codeDe(i)
        }
        return m
    }

    /// Rend `(rang, élément)` ; `nil` si le message n'est pas un élément lisible.
    public static func decoderElement(_ m: [String: String]) -> (Int, ElementDeReponse)? {
        guard m[type] == tElement, let n = m[rang].flatMap({ Int($0) }), n >= 0, let v = m[valeur] else { return nil }
        switch m[genre] {
        case "id": return (n, .identifiant(v))
        case "texte": return (n, .texte(v))
        case "issue": return (n, .issue(decoderIssue(v)))
        default: return nil
        }
    }

    public static func erreur(requete r: String, _ e: ErreurConversation) -> [String: String] { [type: tErreur, requete: r, code: codeDe(e)] }

    // MARK: - les issues

    public static func codeDe(_ i: IssueConversation) -> String {
        switch i {
        case .complete(.fini): "complete:fini"
        case .complete(.longueur): "complete:longueur"
        case .interrompue: "interrompue"
        case .quota(let apres): "quota:\(apres.map(String.init) ?? "-")"
        case .erreur(let code, let reessayer, let apres):
            "erreur:\(reessayer ? 1 : 0):\(apres.map(String.init) ?? "-"):\(texteDe(code))"
        case .reponseRetenue: "retenue"
        }
    }

    /// Une issue illisible est une erreur de protocole : jamais une réponse « complète » inventée.
    public static func decoderIssue(_ s: String) -> IssueConversation {
        let p = s.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        switch (p.first, p.count) {
        case ("complete", 2) where p[1] == "fini": return .complete(.fini)
        case ("complete", 2) where p[1] == "longueur": return .complete(.longueur)
        case ("interrompue", 1): return .interrompue
        case ("retenue", 1): return .reponseRetenue
        case ("quota", 2): return .quota(reessayerApres: Int(p[1]))
        case ("erreur", 4) where p[1] == "0" || p[1] == "1": return .erreur(codeErreurDe(p[3]), reessayer: p[1] == "1", reessayerApres: Int(p[2]))
        default: return .erreur(.protocole, reessayer: false, reessayerApres: nil)
        }
    }

    private static func texteDe(_ c: CodeErreurReponse) -> String {
        switch c {
        case .indisponible: "indisponible"
        case .protocole: "protocole"
        case .autre(let x): "autre=\(x)"
        }
    }

    private static func codeErreurDe(_ s: String) -> CodeErreurReponse {
        if s == "indisponible" { return .indisponible }
        if s == "protocole" { return .protocole }
        if s.hasPrefix("autre=") { return .autre(String(s.dropFirst("autre=".count))) }
        return .protocole
    }

    // MARK: - les erreurs d'avant le flux

    public static func codeDe(_ e: ErreurConversation) -> String {
        func n(_ v: Int?) -> String { v.map(String.init) ?? "-" }
        switch e {
        case .nonRelie: return "non_relie"
        case .nonAutorise: return "non_autorise"
        case .demandeRefusee: return "demande_refusee"
        case .appareilRevoque: return "appareil_revoque"
        case .liaisonNonConfirmee: return "liaison_non_confirmee"
        case .refuse(let c): return "refuse:\(c ?? "-")"
        case .nonOuverte: return "non_ouverte"
        case .conversationTropLongue: return "trop_longue"
        case .formatRefuse: return "format_refuse"
        case .tropDEssais(let s): return "essais:\(n(s))"
        case .quotaAtteint(let s): return "quota:\(n(s))"
        case .indisponible(let s): return "indisponible:\(n(s))"
        case .reseau: return "reseau"
        case .reponseInattendue(let s): return "inattendue:\(s)"
        case .refuseeAvantEnvoi: return "refusee_avant_envoi"
        case .filtreFerme: return "filtre_ferme"
        case .signalementNonPrisEnCharge: return "signalement_non_pris"
        case .iPhoneNonPret: return "iphone_non_pret"
        case .piece(let p): return "piece:\(p.code)"
        }
    }

    /// Un code que cette version ne connaît pas : « le service n'a pas accepté la demande », jamais une réussite.
    public static func decoderErreur(_ s: String) -> ErreurConversation {
        let p = s.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let arg = p.count == 2 ? p[1] : nil
        let nombre = arg.flatMap { Int($0) }
        switch p[0] {
        case "non_relie": return .nonRelie
        case "non_autorise": return .nonAutorise
        case "demande_refusee": return .demandeRefusee
        case "appareil_revoque": return .appareilRevoque
        case "liaison_non_confirmee": return .liaisonNonConfirmee
        case "refuse": return .refuse(code: arg == "-" ? nil : arg)
        case "non_ouverte": return .nonOuverte
        case "trop_longue": return .conversationTropLongue
        case "format_refuse": return .formatRefuse
        case "essais": return .tropDEssais(attendreSecondes: nombre)
        case "quota": return .quotaAtteint(attendreSecondes: nombre)
        case "indisponible": return .indisponible(attendreSecondes: nombre)
        case "reseau": return .reseau(.injoignable)
        case "inattendue": return .reponseInattendue(statut: nombre ?? 0)
        case "filtre_ferme": return .filtreFerme
        case "signalement_non_pris": return .signalementNonPrisEnCharge
        case "iphone_non_pret": return .iPhoneNonPret
        default: return .reponseInattendue(statut: 0)
        }
    }
}

extension DemandeConversation {
    /// Relit une demande reçue de la montre (le JSON de `corps`) : les MÊMES bornes que celles de la montre, vérifiées de nouveau ici.
    public static func depuis(json donnees: Data) throws -> DemandeConversation {
        guard let o = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any],
              let langue = (o["langue"] as? String).flatMap({ LangueConversation(rawValue: $0) }),
              let identifiant = o["conversation_id"] as? String,
              let liste = o["messages"] as? [[String: Any]]
        else { throw DefautDemande.aucunMessage }
        var messages: [MessageConversation] = []
        for m in liste {
            guard let r = (m["role"] as? String).flatMap({ RoleMessage(rawValue: $0) }), let t = m["texte"] as? String else { throw DefautDemande.aucunMessage }
            // la montre n'a pas de pièces jointes : une demande qui en porte est refusée, jamais relayée sans elles
            guard m["pieces"] == nil else { throw DefautDemande.pieceInvalide }
            messages.append(MessageConversation(role: r, texte: t))
        }
        return try DemandeConversation(langue: langue, conversationId: identifiant, messages: messages)
    }
}
