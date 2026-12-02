import Foundation

// Les adresses web que l'appli connaît. Plan A (décision de la coordination) : l'appli est gratuite, connexion seulement, et ne
// mène vers AUCUNE page d'achat. La politique de confidentialité s'ouvre sur une page SANS menu, ni tarifs, ni paiement,
// préparée par la session du site. La liste est EXACTE : un test refuse toute autre adresse dans les sources de l'appli.

public enum LiensFitra {
    /// LA liste, en un seul endroit : les trois pages de confidentialité, confirmées par la session du site,
    /// barre finale comprise. Figée. Elles renvoient la 404 du site tant que la page n'est pas publiée (aucun test réseau).
    private static let pages: [String: String] = [
        "fr": "https://fitra.life/app/confidentialite/",
        "en": "https://fitra.life/en/app/confidentialite/",
        "ar": "https://fitra.life/ar/app/confidentialite/"
    ]

    /// L'adresse du service de compte (l'API) : pas une page, mais l'endroit où partent les requêtes signées. Une entrée à part de la liste.
    private static let adresseApi = "https://api.fitra.life"

    /// L'adresse de la conversation (le service de l'IA de démonstration, contrat-ia-demo.md v2 : le texte ne passe pas par le compte). Comme l'API :
    /// pas une page, mais l'endroit où partent les requêtes signées de la conversation. À CONFIRMER avec la session 2 (option A du contrat).
    private static let adresseConversation = "https://coeur.fitra.life"

    /// Le lien DIRECT vers la page du site où la suppression du compte se termine (règle 5.1.1(v) d'Apple : « a link directly to the page on your
    /// website where they can complete the process »). C'est le SEUL chemin de « Mon espace » que l'appli connaît : tout le reste de /espace/
    /// reste interdit (garde anti-achat). Ancre stable de la session du site (point 21 du contrat des applis).
    private static let suppression: [String: String] = [
        "fr": "https://fitra.life/espace/#supprimer",
        "en": "https://fitra.life/en/espace/#supprimer",
        "ar": "https://fitra.life/ar/espace/#supprimer"
    ]

    /// Les trois pages de confidentialité.
    public static var pagesConfidentialite: Set<String> { Set(pages.values) }

    /// Les trois liens directs de suppression.
    public static var pagesSuppression: Set<String> { Set(suppression.values) }

    /// `fr` -> français, `ar` -> arabe, toute autre langue -> anglais.
    public static func suppressionDuCompte(langue: String) -> URL {
        let principale = langue.lowercased().prefix { $0 != "-" && $0 != "_" }
        let cle = principale == "fr" ? "fr" : (principale == "ar" ? "ar" : "en")
        guard let texte = suppression[cle], let url = URL(string: texte) else { preconditionFailure("adresse de suppression illisible : \(cle)") }
        return url
    }

    public static func suppressionDuCompte(preferees: [String]) -> URL { suppressionDuCompte(langue: preferees.first ?? "en") }

    /// La liste exacte des adresses permises dans l'appli : les trois pages de confidentialité, les trois liens de suppression, l'adresse du service.
    public static var adressesAutorisees: Set<String> { pagesConfidentialite.union(pagesSuppression).union([adresseApi, adresseConversation, adresseSite]) }

    /// Où l'appli envoie ses requêtes (HTTPS seulement).
    public static var baseApi: URL {
        guard let url = URL(string: adresseApi) else { preconditionFailure("adresse du service illisible") }
        return url
    }

    /// Où l'appli envoie la conversation (HTTPS seulement).
    public static var baseConversation: URL {
        guard let url = URL(string: adresseConversation) else { preconditionFailure("adresse de la conversation illisible") }
        return url
    }

    public static var confidentialiteFr: URL { adresse("fr") }
    public static var confidentialiteEn: URL { adresse("en") }
    public static var confidentialiteAr: URL { adresse("ar") }

    private static func adresse(_ langue: String) -> URL {
        guard let texte = pages[langue], let url = URL(string: texte) else { preconditionFailure("adresse absente ou illisible : \(langue)") }
        return url
    }

    /// `fr` -> français, `ar` -> arabe, toute autre langue -> anglais (le même choix que sur Android).
    /// `langue` est un code de langue du système : « fr », « fr-CH », « ar_SA », « en-US »...
    public static func confidentialite(langue: String) -> URL {
        let principale = langue.lowercased().prefix { $0 != "-" && $0 != "_" }
        switch principale {
        case "fr": return confidentialiteFr
        case "ar": return confidentialiteAr
        default: return confidentialiteEn
        }
    }

    /// La page de confidentialité pour la première langue préférée de la personne (anglais si le système n'en dit aucune).
    public static func confidentialite(preferees: [String]) -> URL {
        confidentialite(langue: preferees.first ?? "en")
    }

    /// Le SITE (comme Android : SITE) : l'appli y lit le texte de la charte, `/charte/<version>/<langue>.md` (les octets exacts de la session 1),
    /// au lieu d'en embarquer une copie. Pas une page qu'on ouvre : l'endroit d'où vient ce texte. Une entrée à part de la liste.
    private static let adresseSite = "https://fitra.life"

    public static var baseSite: URL {
        guard let url = URL(string: adresseSite) else { preconditionFailure("adresse du site illisible") }
        return url
    }

    /// `/charte/<version>/<langue>.md`, ou `nil` pour une version ou une langue douteuse (rien d'autre qu'un chemin de charte ne sort de là).
    public static func cheminCharte(version: String, langue: String) -> String? {
        guard ["fr", "en", "ar"].contains(langue), !version.isEmpty, version.count <= 32, !version.contains(".."),
              let premier = version.first, premier.isASCII, premier.isNumber,
              version.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isLowercase || $0 == "." || $0 == "-") }) else { return nil }
        return "/charte/\(version)/\(langue).md"
    }

    /// L'adresse entière du texte de la charte (https://fitra.life/charte/<version>/<langue>.md), ou `nil`.
    public static func texteCharte(version: String, langue: String) -> String? { cheminCharte(version: version, langue: langue).map { adresseSite + $0 } }
}
