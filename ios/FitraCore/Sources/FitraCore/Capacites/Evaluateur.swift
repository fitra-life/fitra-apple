import Foundation

/// Transforme ce que l'appareil dit de lui (`ProfilAppareil`) en ce que l'appli montre (`Rapport`).
/// Toute la décision est ici, sans toucher au système : c'est ce qui se teste.
public enum Evaluateur {

    public static func evaluer(_ p: ProfilAppareil, politique: Politique = Politique(), gardes: Gardes = Gardes()) -> Rapport {
        let minimum = p.estMontre ? Versions.minMontre : Versions.minTelephone
        let mise: MiseEnPage = switch p.forme {
        case .montre: .rond
        case .pliable, .tablette: .deuxVolets
        case .telephone: .compacte
        }
        if gardes.versionMinimale && p.versionMajeure < minimum {
            return Rapport(
                profil: p.nom, support: .versionTropAncienne, miseEnPage: mise, lignes: [], notifications: .aucun,
                notificationsAction: .cacher, lienMontre: .cacher,
                avertissements: ["\(nomDuSysteme(p)) \(p.versionMajeure) < \(minimum) : l'appli ne s'installe pas ici"])
        }

        let lignes = Capteur.allCases.map { c -> Ligne in
            var l = ligneDe(c, p, politique, gardes)
            if !gardes.rienAllumeParDefaut { l.activeParDefaut = l.action == .proposer }
            return l
        }
        let notifications: ModeNotifications = p.estMontre ? .relaiTelephone : .pushSysteme
        let action = actionNotifications(p, gardes)
        let lien = actionLienMontre(p)

        var avertissements: [String] = []
        if p.sante == .absent && gardes.santeRequise {
            avertissements.append("Santé indisponible sur cet appareil : aucune donnée de santé ne sera lue")
        }
        if gardes.incertitudeDite && lignes.contains(where: { l in
            l.source == .healthKit && l.autorisation.map { p.etat($0) == .nonVerifiable } == true
                && (p.lectures[l.capteur] ?? .jamaisLue) != .donnees
        }) {
            avertissements.append("iOS ne dit pas si la lecture des données Santé est autorisée : une absence de données ne prouve rien")
        }
        if p.estMontre {
            avertissements.append("Montre : la fréquence cardiaque arrive par échantillons déposés dans Santé, pas en continu hors séance")
        }
        if !p.estMontre && (action == .griser) {
            avertissements.append("Notifications refusées ou restreintes : à rouvrir dans les Réglages du système")
        }
        if lien == .griser {
            avertissements.append("Aucune montre jumelée à cet appareil : l'appli montre s'installe après le jumelage")
        }
        return Rapport(
            profil: p.nom, support: .ok, miseEnPage: mise, lignes: lignes, notifications: notifications,
            notificationsAction: action, lienMontre: lien, avertissements: avertissements)
    }

    /// L'identifiant lu par le système dans Info.plist, ou le type Santé, pour chaque famille d'autorisation.
    public static func permission(_ a: Autorisation) -> String? {
        switch a {
        case .micro: "NSMicrophoneUsageDescription"
        case .activite: "HKQuantityTypeIdentifierStepCount"
        case .coeur: "HKQuantityTypeIdentifierHeartRate"
        case .coeurRepos: "HKQuantityTypeIdentifierRestingHeartRate"
        case .oxygene: "HKQuantityTypeIdentifierOxygenSaturation"
        case .sommeil: "HKCategoryTypeIdentifierSleepAnalysis"
        case .position: "NSLocationWhenInUseUsageDescription"
        case .camera: "NSCameraUsageDescription"
        case .notifications: nil   // pas de clé Info.plist : une simple demande au système
        case .mouvement: "NSMotionUsageDescription"
        }
    }

    // MARK: - Notifications et lien avec la montre

    private static func actionNotifications(_ p: ProfilAppareil, _ g: Gardes) -> Action {
        if p.estMontre { return .proposer }   // relayées par le téléphone : la montre n'a pas son propre canal
        switch p.etat(.notifications) {
        case .accordee, .nonVerifiable: return .proposer
        case .nonDemandee: return g.autorisationAvantUsage ? .demander : .proposer
        case .refusee, .restreinte: return g.refusRespecte ? .griser : .demander
        }
    }

    private static func actionLienMontre(_ p: ProfilAppareil) -> Action {
        switch p.forme {
        case .montre, .tablette: return .cacher     // une tablette ne se jumelle pas à une montre
        case .telephone, .pliable: return p.montreJumelee == false ? .griser : .proposer
        }
    }

    private static func nomDuSysteme(_ p: ProfilAppareil) -> String {
        switch p.forme {
        case .montre: "watchOS"
        case .tablette: "iPadOS"
        case .telephone, .pliable: "iOS"
        }
    }

    // MARK: - Une ligne par capteur

    private static func ligneDe(_ c: Capteur, _ p: ProfilAppareil, _ pol: Politique, _ g: Gardes) -> Ligne {
        let materiel = p.capteursMateriel.contains(c) || !g.materielRequis
        switch c {
        case .micro:
            return materiel ? avecAutorisation(c, .micro, .apiStandard, p, g) : absent(c, "Pas de micro")

        case .pas:
            if p.sante == .disponible || !g.santeRequise { return ligneSante(c, .activite, p, g) }
            // Sans Santé, le podomètre du système (CoreMotion) reste une source, avec « Mouvement et forme » :
            // pas en v1 (le mouvement est exclu).
            if !pol.mouvementCache && p.capteursMateriel.contains(.pas) { return avecAutorisation(c, .mouvement, .capteurStandard, p, g) }
            return absent(c, "Santé indisponible sur cet appareil", .activite)

        case .frequenceCardiaque, .coeurRepos, .oxygene, .sommeil:
            let a: Autorisation = switch c {
            case .frequenceCardiaque: .coeur
            case .coeurRepos: .coeurRepos
            case .oxygene: .oxygene
            default: .sommeil
            }
            if p.sante == .disponible || !g.santeRequise { return ligneSante(c, a, p, g) }
            return absent(c, "Santé indisponible sur cet appareil", a)

        case .accelerometre, .pression, .lumiere:
            if c != .lumiere && pol.mouvementCache { return cache(c, "Le mouvement n'est pas dans la première version") }
            return materiel ? disponible(c, nil, .capteurStandard, p, g) : absent(c, "Capteur non disponible pour une appli sur cet appareil")

        case .poignetPorte:
            if !p.estMontre { return cache(c, "Sans objet sur un téléphone") }
            if pol.mouvementCache { return cache(c, "Le mouvement n'est pas dans la première version") }
            return materiel ? disponible(c, nil, .capteurStandard, p, g) : absent(c, "Détecteur de port non disponible pour une appli")

        case .position:
            if pol.positionCachee { return cache(c, "La position n'est pas dans la première version") }
            if p.estMontre { return cache(c, "Position de la montre : séances seulement") }
            return materiel ? avecAutorisation(c, .position, .apiStandard, p, g) : absent(c, "Pas de position")

        case .camera:
            if pol.cameraCachee { return cache(c, "Caché dans cette version") }
            if p.estMontre { return cache(c, "Sans objet sur une montre") }
            return materiel ? avecAutorisation(c, .camera, .apiStandard, p, g) : absent(c, "Pas de caméra")
        }
    }

    /// Un capteur présent, sans autorisation à demander.
    private static func disponible(_ c: Capteur, _ a: Autorisation?, _ s: Source, _ p: ProfilAppareil, _ g: Gardes) -> Ligne {
        Ligne(capteur: c, action: .proposer, source: s, autorisation: a, permission: a.flatMap(permission), raison: nil)
    }

    /// Un capteur dont l'état d'autorisation est connu avec certitude du système (micro, position, notifications...).
    private static func avecAutorisation(_ c: Capteur, _ a: Autorisation, _ s: Source, _ p: ProfilAppareil, _ g: Gardes) -> Ligne {
        let base = Ligne(capteur: c, action: .proposer, source: s, autorisation: a, permission: permission(a), raison: nil)
        switch p.etat(a) {
        case .accordee:
            return base
        case .nonDemandee:
            return g.autorisationAvantUsage ? demander(base) : base
        case .refusee:
            return g.refusRespecte ? griser(base, "Refusé dans les Réglages du système : à rouvrir là-bas") : demander(base)
        case .restreinte:
            return g.refusRespecte ? griser(base, "Restreint par le contrôle parental ou la gestion de l'appareil") : demander(base)
        case .nonVerifiable:
            return incertain(base, g)
        }
    }

    /// Un type Santé. En lecture, iOS cache si l'accès est accordé : seules les données le prouvent.
    private static func ligneSante(_ c: Capteur, _ a: Autorisation, _ p: ProfilAppareil, _ g: Gardes) -> Ligne {
        let base = Ligne(capteur: c, action: .proposer, source: .healthKit, autorisation: a, permission: permission(a), raison: nil)
        let etat = p.etat(a)
        switch etat {
        case .nonDemandee:
            return g.autorisationAvantUsage ? demander(base) : base
        case .refusee:
            return g.refusRespecte ? griser(base, "Refusé dans les Réglages du système : à rouvrir là-bas") : demander(base)
        case .restreinte:
            return g.refusRespecte ? griser(base, "Restreint par le contrôle parental ou la gestion de l'appareil") : demander(base)
        case .accordee, .nonVerifiable:
            switch p.lectures[c] ?? .jamaisLue {
            case .donnees:
                return base
            case .vide:
                guard g.lectureVideAnnoncee else { return base }
                return griser(base, etat == .accordee
                    ? "Autorisé, mais aucune donnée reçue : rien ne mesure ceci sur cet appareil"
                    : "Aucune donnée reçue : accès refusé dans Santé, ou rien ne mesure ceci (iOS ne distingue pas)")
            case .jamaisLue:
                return etat == .nonVerifiable ? incertain(base, g) : base
            }
        }
    }

    private static func demander(_ l: Ligne) -> Ligne { var x = l; x.action = .demander; return x }

    private static func griser(_ l: Ligne, _ raison: String) -> Ligne {
        var x = l; x.action = .griser; x.raison = raison; return x
    }

    /// Proposé, mais iOS ne dit pas si l'accès est accordé : on le dit (raison sur une ligne proposée).
    private static func incertain(_ l: Ligne, _ g: Gardes) -> Ligne {
        var x = l
        if g.incertitudeDite { x.raison = "iOS ne dit pas si l'accès en lecture est accordé : on le saura à la première lecture" }
        return x
    }

    private static func absent(_ c: Capteur, _ raison: String, _ a: Autorisation? = nil) -> Ligne {
        Ligne(capteur: c, action: .griser, source: .aucune, autorisation: a, permission: nil, raison: raison)
    }

    private static func cache(_ c: Capteur, _ raison: String) -> Ligne {
        Ligne(capteur: c, action: .cacher, source: .aucune, autorisation: nil, permission: nil, raison: raison)
    }
}
