import Foundation

// L'accord AVANT le premier message (règle 5.1.2(i) d'Apple : dire clairement À QUI les données sont envoyées, et obtenir la permission avant).
// La conversation de démonstration est tenue par une IA TIERCE : son nom, qui l'a faite et qui l'héberge sont dits dans l'accord, jamais cachés.

/// L'IA tierce de la conversation de démonstration.
public struct IATierce: Sendable, Equatable {
    public let nom: String
    public let auteur: String
    public let hebergeur: String

    public init(nom: String, auteur: String, hebergeur: String) { self.nom = nom; self.auteur = auteur; self.hebergeur = hebergeur }

    /// À CONFIRMER avec les sessions 2 et 3 avant l'envoi (contrat-ia-demo.md §6 : « Gemma 4 31B, proposé », chez Infomaniak AI Tools) : si le fournisseur
    /// change, le nom change ici, l'accord est redemandé, et rien d'autre n'est à toucher.
    // calculées à chaque lecture : l'hébergeur est un texte du catalogue, et la langue de l'appli peut changer en cours de route
    public static var demo: IATierce { IATierce(nom: "Gemma 4", auteur: "Google", hebergeur: Chaines["accord.infomaniak_suisse"]) }

    /// Le chemin « personne » : SON ordinateur. Ce n'est pas une IA tierce (aucun accord n'est demandé) ; ce nom ne sert qu'à tenir la place.
    public static var monOrdinateur: IATierce { IATierce(nom: Chaines["app.mon_ordinateur"], auteur: "toi", hebergeur: Chaines["accord.ordinateur"]) }
}

/// Où l'on retient QUEL accord a été donné (le nom de l'IA, jamais un texte de conversation). En vrai : les réglages de l'appli.
public protocol StockageAccord: Sendable {
    func nomAccepte() -> String?
    func memoriser(nom: String)
    func oublier()
}

/// L'accord donné à UNE IA : si l'IA change de nom, il est redemandé.
public struct AccordIATierce: Sendable {
    private let stockage: any StockageAccord
    public init(stockage: any StockageAccord) { self.stockage = stockage }

    public func estDonne(pour ia: IATierce) -> Bool { stockage.nomAccepte().map { Self.normaliser($0) == Self.normaliser(ia.nom) } ?? false }
    public func donner(pour ia: IATierce) { stockage.memoriser(nom: ia.nom) }
    public func retirer() { stockage.oublier() }

    static func normaliser(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
