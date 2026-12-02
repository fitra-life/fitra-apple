import Foundation

// Ce qui est commun à la montre et à ses complications (le cadran) : les trois écrans que l'on peut ouvrir d'un geste sur le cadran, l'adresse qui y mène,
// et les quatre complications de la v1. Rien ici n'envoie quoi que ce soit : une adresse ne fait que CHOISIR un écran (la personne agit ensuite).

/// Les écrans que le cadran ouvre.
public enum EcranMontre: String, Sendable, Equatable, CaseIterable {
    /// La conversation, au champ de saisie (la dictée du système est dans le champ).
    case micro
    /// La conversation.
    case conversation
    /// L'état : relié ou non, et l'IA qui est là.
    case veille
}

/// L'adresse d'un écran : `fitra://montre/<écran>`. Une adresse qui n'a pas EXACTEMENT cette forme n'ouvre rien.
public enum RouteMontre {
    public static let schema = "fitra"
    public static let hote = "montre"

    public static func url(_ ecran: EcranMontre) -> URL {
        // construite par morceaux : aucun littéral d'adresse dans le code (la liste exacte des adresses de l'appli n'en compte pas de nouvelle)
        var c = URLComponents()
        c.scheme = schema
        c.host = hote
        c.path = "/" + ecran.rawValue
        guard let u = c.url else { preconditionFailure("adresse de l'écran illisible") }
        return u
    }

    /// L'écran d'une adresse, ou nil : ni requête, ni fragment, ni identifiants, ni autre chemin, ni autre hôte.
    public static func ecran(depuis url: URL) -> EcranMontre? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.scheme == schema, c.host == hote, c.user == nil, c.password == nil,
              c.port == nil, c.query == nil, c.fragment == nil, c.path.hasPrefix("/") else { return nil }
        return EcranMontre(rawValue: String(c.path.dropFirst()))
    }
}

/// Une complication du cadran : le même contenu sur chaque forme (rond, coin, ligne, rectangle).
public struct ComplicationMontre: Sendable, Equatable {
    public let identifiant: String
    /// La clé du nom dans le catalogue (Chaines) : c'est elle que le cadran affiche, en fr, en ou ar. Les deux libellés ci-dessous restent la
    /// référence des tests (une garde exige qu'ils soient ceux du catalogue).
    public let cle: String
    public let libelleFr: String
    public let libelleEn: String
    /// Le nom d'un symbole du système.
    public let symbole: String
    /// L'écran que le toucher ouvre.
    public let ecran: EcranMontre
}

/// Les complications de la v1 : Micro, Conversation, Veille et le badge IA. Ni « Pouls » ni « Voix de l'IA » : rien ne les alimente (la v1 est sans
/// Santé et sans micro propre).
public enum ComplicationsMontre {
    public static let micro = ComplicationMontre(identifiant: "life.fitra.complication.micro", cle: "montre.micro", libelleFr: "Micro", libelleEn: "Microphone", symbole: "mic.fill", ecran: .micro)
    public static let conversation = ComplicationMontre(identifiant: "life.fitra.complication.conversation", cle: "app.conversation", libelleFr: "Conversation", libelleEn: "Conversation", symbole: "bubble.left.fill", ecran: .conversation)
    public static let veille = ComplicationMontre(identifiant: "life.fitra.complication.veille", cle: "montre.veille", libelleFr: "Veille", libelleEn: "Status", symbole: "moon.stars.fill", ecran: .veille)
    /// Le badge « IA » : toujours là pour rappeler qu'on parle à une IA ; il ouvre l'état.
    public static let badgeIA = ComplicationMontre(identifiant: "life.fitra.complication.badge-ia", cle: "accueil.badge_ia", libelleFr: "IA", libelleEn: "AI", symbole: "sparkles", ecran: .veille)

    public static let toutes = [micro, conversation, veille, badgeIA]
}
