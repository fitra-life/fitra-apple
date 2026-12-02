// Compilé SEULEMENT dans la variante Développeur (condition DEVELOPPEUR de l'appli) et dans les tests du paquet (SWIFT_PACKAGE) : jamais dans l'App Store
// (consigne du propriétaire : aucune voix en ligne à clé, aucun champ de clé, aucun guide vers une page de clés).
#if DEVELOPPEUR || SWIFT_PACKAGE
import Foundation
import FitraCore

/// Les PHRASES des voix en ligne, en français ; la traductrice les met dans Localizable.xcstrings pour les traductions (l'anglais et
/// l'arabe par la relectrice). Les mêmes, mot pour mot, qu'Android : un test les compare aux vecteurs (« phrases »). `{F}` : le nom du fournisseur ; `{DE_F}` : « d'OpenAI » ou
/// « de Google » ; `{DATE}` : une date en français. Aucun mot d'achat : la clé est à la personne, ce n'est pas un achat dans l'appli.
public enum TextesVoix {
    /// Les phrases VALIDÉES par le propriétaire : l'accord, le guide, le menu, « Oublier ma clé » et 3 erreurs. Leur texte est FIGÉ par une
    /// garde (VoixGardesTests) : en changer une demande une nouvelle validation. Les autres restent à relire.
    public static let valideesLe28_11: Set<String> = [
        "accordTitre", "accordTexte", "accepter", "refuser",
        "titre", "etape1", "etape2", "etape3", "etape4", "champCle", "tester", "phraseEssai",
        "ajouter", "oublier", "oublierQuestion", "oublierTexte",
        "cle_refusee", "credit_epuise", "reseau",
        // Azure, validées par le propriétaire
        "plusLong", "etape1_azure", "ouvrirPortail", "etape2_azure", "champRegion", "region_absente", "regionGardee"
    ]

    public static let phrases: [String: String] = [
        "titre": "Ma voix en ligne",
        "intro": "Une voix en ligne lit les réponses de ton IA avec une voix plus naturelle. Elle marche avec TA clé, chez le fournisseur que tu choisis. Les voix de ton téléphone restent là, sans réseau.",
        "ajouter": "Ajouter une voix en ligne…",
        "choisir": "Choisis un fournisseur",
        "facile": "{F} : simple, une clé dans ton profil.",
        "arret": "{F} arrête ce service de voix le {DATE}.",
        "etape1": "1. Ouvre la page des clés {DE_F}. Crée ton compte si tu n'en as pas.",
        "ouvrirPage": "Ouvrir la page des clés {DE_F}",
        "etape2": "2. Crée une clé, puis copie-la.",
        "etape3": "3. Colle ta clé ici. Elle reste sur ce téléphone, dans son coffre.",
        "champCle": "Clé API",
        "garderCle": "Garder ma clé",
        "cleGardee": "Ta clé {F} est gardée sur ce téléphone.",
        "etape4": "4. Essaie une phrase.",
        "tester": "Tester la voix",
        "phraseEssai": "Bonjour, je suis la voix que tu as choisie.",
        "essaiReussi": "La voix marche. Tu la retrouves dans le menu des voix.",
        "lectureEnCours": "Lecture par {F}…",
        "arreter": "Arrêter",
        "oublier": "Oublier ma clé",
        "oublierQuestion": "Oublier ta clé {F} ?",
        "oublierTexte": "Elle est effacée de ce téléphone, et les voix {F} quittent le menu.",
        "oublierConfirmer": "Oublier",
        "annuler": "Annuler",
        "cleOubliee": "Ta clé {F} est oubliée.",
        "accordTitre": "Avant d'utiliser {F}",
        "accordTexte": "Pour lire les réponses de ton IA avec une voix {F}, ce téléphone envoie leur texte à {F}, avec ta clé, selon les conditions {DE_F}. {F} renvoie le son, et l'usage est compté sur ton compte {F}. Fitra ne voit ni ta clé ni le texte.",
        "accepter": "J'accepte",
        "refuser": "Non merci",
        "listeGardee": "Liste des voix {F} gardée : pas de réseau pour la relire.",
        "cle_vide": "Ta clé est vide : colle-la de nouveau.",
        "cle_caracteres": "Ta clé contient des espaces ou des caractères inattendus : copie-la de nouveau.",
        "cle_courte": "Ta clé est trop courte : copie-la en entier.",
        "cle_longue": "Ta clé est trop longue : copie seulement la clé.",
        "cle_coffre": "Ta clé n'a pas pu être gardée dans le coffre de ce téléphone : réessaie.",
        "oublierEchec": "Ta clé n'a pas pu être effacée de ce téléphone : réessaie.",
        "cle_refusee": "{F} a refusé ta clé. Vérifie-la, ou colles-en une nouvelle dans « Ma voix en ligne ».",
        "credit_epuise": "Ton crédit chez {F} est épuisé. En attendant, choisis une voix de ton téléphone.",
        "trop_de_demandes": "{F} reçoit trop de demandes avec ta clé : réessaie dans un instant.",
        "region_refusee": "{F} n'est pas disponible depuis ton pays.",
        "voix_inconnue": "Cette voix n'existe plus chez {F} : choisis-en une autre.",
        "requete_refusee": "{F} a refusé la demande : réessaie, ou choisis une autre voix.",
        "fournisseur_indisponible": "{F} ne répond pas pour l'instant : réessaie dans un instant.",
        "reseau": "Pas de réseau : une voix en ligne a besoin d'internet. Les voix de ton téléphone marchent sans réseau.",
        "reponse_illisible": "La réponse de {F} est illisible : réessaie dans un instant.",
        "service_arrete": "{F} a arrêté ce service de voix : choisis une autre voix.",
        "accord_manquant": "Accepte d'abord l'envoi du texte à {F}.",
        "cle_absente": "Colle d'abord ta clé {F} dans « Ma voix en ligne ».",
        "voix_refusee": "Cette voix n'est pas une voix {DE_F}.",
        "lireReponse": "Lire la réponse",
        "plusLong": "{F} : plus long, il faut un compte {F} et une ressource Speech, puis sa clé et sa région.",
        "etape1_azure": "1. Ouvre le portail {F} et crée une ressource Speech (ou Foundry). Crée ton compte si tu n'en as pas.",
        "ouvrirPortail": "Ouvrir le portail {F}",
        "etape2_azure": "2. Dans la ressource, ouvre « Clés et point de terminaison » (Keys and Endpoint) : copie la clé 1, et note la région.",
        "champRegion": "Région",
        "region_absente": "Choisis d'abord la région de ta ressource {F}.",
        "regionGardee": "Région gardée : {REGION}."
    ]

    public static func texte(_ cle: String, _ f: Fournisseur? = nil) -> String {
        let t = phrases[cle] ?? cle
        guard let f else { return t }
        return t.replacingOccurrences(of: "{DE_F}", with: deF(f)).replacingOccurrences(of: "{F}", with: f.nom)
    }

    /// « d' » devant une voyelle (« d'OpenAI », « d'ElevenLabs »), sinon « de » (« de Google »).
    public static func deF(_ f: Fournisseur) -> String {
        guard let p = f.nom.first.map({ String($0).lowercased() }), "aeiouyéèêà".contains(p) else { return "de \(f.nom)" }
        return "d'\(f.nom)"
    }

    public static func erreur(_ e: ErreurVoix, _ f: Fournisseur) -> String { texte(e.code, f) }
    public static func cleRefusee(_ raison: String) -> String { texte("cle_" + raison) }
    /// « Région gardée : Switzerland North. »
    public static func regionGardee(_ r: RegionVoix) -> String { texte("regionGardee").replacingOccurrences(of: "{REGION}", with: r.nom) }
    /// « OpenAI arrête ce service de voix le <date>. » ; nil s'il n'y a pas d'arrêt annoncé.
    public static func arret(_ f: Fournisseur) -> String? { f.finDuServiceMs.map { texte("arret", f).replacingOccurrences(of: "{DATE}", with: DateFr.jour($0)) } }
}
#endif
