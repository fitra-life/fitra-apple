import Foundation

// Modèle de capacités de l'appli Fitra pour iPhone, iPad et Apple Watch.
// Même forme que le modèle Kotlin (Android et Wear OS) : mêmes capteurs, mêmes quatre sorties
// (proposer, demander, griser avec la raison, cacher), même `capacites.json`.
// Rien de propre à une marque d'appareil : on ne connaît que les API du système (HealthKit,
// CoreMotion, notifications, micro, position).

public enum FormeAppareil: String, Sendable, CaseIterable {
    case telephone = "TELEPHONE", pliable = "PLIABLE", tablette = "TABLETTE", montre = "MONTRE"
}

/// Santé = HealthKit. Il n'y a pas d'« à installer » sur Apple : le système l'a, ou pas.
public enum EtatSante: Sendable { case absent, disponible }

public enum Capteur: String, Sendable, CaseIterable {
    case micro = "MICRO", pas = "PAS", frequenceCardiaque = "FREQUENCE_CARDIAQUE", coeurRepos = "COEUR_REPOS"
    case oxygene = "OXYGENE", sommeil = "SOMMEIL", accelerometre = "ACCELEROMETRE", poignetPorte = "POIGNET_PORTE"
    case lumiere = "LUMIERE", pression = "PRESSION", position = "POSITION", camera = "CAMERA"
}

/// Famille d'autorisation demandée à la personne (une par groupe, jamais par avance).
/// `mouvement` = « Mouvement et forme » d'iOS (CoreMotion) ; le reste comme sur Android.
public enum Autorisation: String, Sendable, CaseIterable {
    case micro = "MICRO", activite = "ACTIVITE", coeur = "COEUR", coeurRepos = "COEUR_REPOS", oxygene = "OXYGENE"
    case sommeil = "SOMMEIL", position = "POSITION", camera = "CAMERA", notifications = "NOTIFICATIONS", mouvement = "MOUVEMENT"
}

public enum Source: String, Sendable {
    case healthKit = "HEALTHKIT", capteurStandard = "CAPTEUR_STANDARD", apiStandard = "API_STANDARD", aucune = "AUCUNE"
}

public enum Action: String, Sendable { case proposer = "PROPOSER", demander = "DEMANDER", griser = "GRISER", cacher = "CACHER" }

public enum Support: String, Sendable { case ok = "OK", versionTropAncienne = "VERSION_TROP_ANCIENNE" }

public enum ModeNotifications: String, Sendable {
    case pushSysteme = "PUSH_SYSTEME", relaiTelephone = "RELAI_TELEPHONE", aucun = "AUCUN"
}

public enum MiseEnPage: String, Sendable { case compacte = "COMPACTE", deuxVolets = "DEUX_VOLETS", rond = "ROND" }

/// Là où la proposition du propriétaire est attendue : versions minimales de l'appli (iOS et iPadOS 17, watchOS 10).
public enum Versions {
    public static let minTelephone = 17
    public static let minMontre = 10
}

/// Ce que le système dit d'une autorisation. Sur Apple, c'est plus riche que « accordée ou non » :
/// - `refusee` : la personne a dit non ; l'appli ne peut PLUS redemander, seulement renvoyer vers les Réglages.
/// - `restreinte` : contrôle parental ou gestion d'appareil.
/// - `nonVerifiable` : pour la LECTURE de données Santé, iOS cache volontairement si elle est accordée
///   (une lecture refusée ressemble à une absence de données). On ne le sait qu'en lisant.
public enum EtatAutorisation: String, Sendable { case nonDemandee, accordee, refusee, restreinte, nonVerifiable }

/// Résultat de la dernière lecture d'un type de données Santé.
public enum ResultatLecture: String, Sendable { case jamaisLue, donnees, vide }

/// Ce que l'appareil dit de lui-même. Rempli par `LecteurApple` (système), ou simulé dans les tests.
public struct ProfilAppareil: Sendable, Equatable {
    public var nom: String
    public var forme: FormeAppareil
    /// Version majeure du système (iOS, iPadOS ou watchOS).
    public var versionMajeure: Int
    public var sante: EtatSante
    /// Capteurs que le système confirme ET donne aux applis (micro, mouvement, baromètre, position, caméra, pas).
    /// Les types Santé n'y figurent pas : leur présence se lit dans `lectures`.
    public var capteursMateriel: Set<Capteur>
    public var autorisations: [Autorisation: EtatAutorisation]
    public var lectures: [Capteur: ResultatLecture]
    /// Nil = pas lu (WatchConnectivity n'est pas activé).
    public var montreJumelee: Bool?

    public init(
        nom: String, forme: FormeAppareil, versionMajeure: Int, sante: EtatSante, capteursMateriel: Set<Capteur>,
        autorisations: [Autorisation: EtatAutorisation] = [:], lectures: [Capteur: ResultatLecture] = [:],
        montreJumelee: Bool? = nil
    ) {
        self.nom = nom; self.forme = forme; self.versionMajeure = versionMajeure; self.sante = sante
        self.capteursMateriel = capteursMateriel; self.autorisations = autorisations; self.lectures = lectures
        self.montreJumelee = montreJumelee
    }

    public var estMontre: Bool { forme == .montre }

    /// Une autorisation jamais mentionnée n'a jamais été demandée.
    public func etat(_ a: Autorisation) -> EtatAutorisation { autorisations[a] ?? .nonDemandee }
}

public struct Ligne: Sendable, Equatable {
    public var capteur: Capteur
    public var action: Action
    public var source: Source
    public var autorisation: Autorisation?
    /// Dans `capacites.json`, champ « permission » : l'identifiant du type Santé ou la clé d'Info.plist.
    public var permission: String?
    public var raison: String?
    /// Règle de conception : rien n'est allumé par défaut.
    public var activeParDefaut: Bool

    public init(capteur: Capteur, action: Action, source: Source, autorisation: Autorisation?, permission: String?,
                raison: String?, activeParDefaut: Bool = false) {
        self.capteur = capteur; self.action = action; self.source = source; self.autorisation = autorisation
        self.permission = permission; self.raison = raison; self.activeParDefaut = activeParDefaut
    }
}

public struct Rapport: Sendable, Equatable {
    public var profil: String
    public var support: Support
    public var miseEnPage: MiseEnPage
    public var lignes: [Ligne]
    public var notifications: ModeNotifications
    public var notificationsAction: Action
    public var lienMontre: Action
    public var avertissements: [String]

    public func ligne(_ c: Capteur) -> Ligne? { lignes.first { $0.capteur == c } }
    public func proposes() -> Set<Capteur> { Set(lignes.filter { $0.action == .proposer }.map(\.capteur)) }
    public func demandes() -> Set<Capteur> { Set(lignes.filter { $0.action == .demander }.map(\.capteur)) }
    public func grises() -> Set<Capteur> { Set(lignes.filter { $0.action == .griser }.map(\.capteur)) }
    public func caches() -> Set<Capteur> { Set(lignes.filter { $0.action == .cacher }.map(\.capteur)) }
}

/// Choix d'interface qui ne sont PAS des gardes techniques (en attente de la validation du propriétaire).
public struct Politique: Sendable {
    public var cameraCachee: Bool
    /// v1 : la position est exclue (décision de la session du compte : « v2 avec décision du propriétaire »).
    public var positionCachee: Bool
    /// v1 : le mouvement est exclu, c'est-à-dire tout ce qui passe par CoreMotion : accéléromètre, « montre portée »,
    /// baromètre, podomètre de secours. Interprétation à confirmer (question 1 du rapport).
    public var mouvementCache: Bool

    public init(cameraCachee: Bool = true, positionCachee: Bool = true, mouvementCache: Bool = true) {
        self.cameraCachee = cameraCachee; self.positionCachee = positionCachee; self.mouvementCache = mouvementCache
    }

    /// La politique d'une v2 où position et mouvement reviennent (caméra toujours cachée) : pour les tests et l'aperçu.
    public static let avecPositionEtMouvement = Politique(cameraCachee: true, positionCachee: false, mouvementCache: false)
}

/// Chaque garde peut être coupée dans les tests (test témoin : couper la garde doit donner le mauvais résultat).
/// En production, toutes sont vraies.
public struct Gardes: Sendable {
    /// Un système trop ancien : l'appli le dit et ne propose rien.
    public var versionMinimale: Bool
    /// Pas de capteur confirmé par le système, pas de ligne proposée.
    public var materielRequis: Bool
    /// Rien n'est proposé avant que la personne ait autorisé.
    public var autorisationAvantUsage: Bool
    /// Pas de HealthKit, pas de ligne Santé.
    public var santeRequise: Bool
    /// Une autorisation refusée ou restreinte n'est jamais redemandée ni proposée.
    public var refusRespecte: Bool
    /// Une lecture Santé qui revient vide n'est pas présentée comme disponible.
    public var lectureVideAnnoncee: Bool
    /// Quand iOS ne dit pas si la lecture est accordée, l'appli le dit aussi (pas de fausse certitude).
    public var incertitudeDite: Bool
    public var rienAllumeParDefaut: Bool

    public init(versionMinimale: Bool = true, materielRequis: Bool = true, autorisationAvantUsage: Bool = true,
                santeRequise: Bool = true, refusRespecte: Bool = true, lectureVideAnnoncee: Bool = true,
                incertitudeDite: Bool = true, rienAllumeParDefaut: Bool = true) {
        self.versionMinimale = versionMinimale; self.materielRequis = materielRequis
        self.autorisationAvantUsage = autorisationAvantUsage; self.santeRequise = santeRequise
        self.refusRespecte = refusRespecte; self.lectureVideAnnoncee = lectureVideAnnoncee
        self.incertitudeDite = incertitudeDite; self.rienAllumeParDefaut = rienAllumeParDefaut
    }
}
