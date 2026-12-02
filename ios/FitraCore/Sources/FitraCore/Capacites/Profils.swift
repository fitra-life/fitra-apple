import Foundation

/// Profils d'appareils simulés (aucune marque : seulement des formes, des versions et des états du système).
/// Ils servent aux tests, et à l'aperçu des écrans sans appareil.
public enum Profils {
    private static let base: Set<Capteur> = [.micro, .accelerometre]
    private static let toutNonDemande: [Autorisation: EtatAutorisation] = [:]

    /// Un téléphone récent, rien n'a encore été demandé.
    public static let telephoneRecent = ProfilAppareil(
        nom: "telephone_recent", forme: .telephone, versionMajeure: 27, sante: .disponible,
        capteursMateriel: base.union([.pas, .pression, .position, .camera]), autorisations: toutNonDemande)

    /// Un téléphone jumelé à une montre, les autorisations données et les données qui arrivent.
    public static let telephoneAvecMontre = ProfilAppareil(
        nom: "telephone_avec_montre", forme: .telephone, versionMajeure: 26, sante: .disponible,
        capteursMateriel: base.union([.pas, .pression, .position, .camera]),
        autorisations: [
            .micro: .accordee, .notifications: .accordee, .position: .accordee,
            .activite: .nonVerifiable, .coeur: .nonVerifiable, .coeurRepos: .nonVerifiable,
            .oxygene: .nonVerifiable, .sommeil: .nonVerifiable
        ],
        lectures: [.pas: .donnees, .frequenceCardiaque: .donnees, .coeurRepos: .donnees, .oxygene: .donnees, .sommeil: .donnees],
        montreJumelee: true)

    /// Le plus ancien système accepté, sans baromètre.
    public static let telephoneAncien = ProfilAppareil(
        nom: "telephone_ancien", forme: .telephone, versionMajeure: 17, sante: .disponible,
        capteursMateriel: base.union([.pas, .position, .camera]), montreJumelee: false)

    /// Une tablette où Santé n'est pas disponible (par exemple bloquée par la gestion d'appareil).
    public static let tabletteSansSante = ProfilAppareil(
        nom: "tablette_sans_sante", forme: .tablette, versionMajeure: 26, sante: .absent,
        capteursMateriel: base.union([.camera]))

    /// Une tablette où Santé est disponible : « tablette » ne veut pas dire « pas de santé ».
    public static let tabletteAvecSante = ProfilAppareil(
        nom: "tablette_avec_sante", forme: .tablette, versionMajeure: 26, sante: .disponible,
        capteursMateriel: base.union([.camera, .position]))

    /// Santé refusée puis révoquée dans les Réglages : iOS ne le dit pas, mais les lectures reviennent vides.
    /// Micro et notifications refusés, position restreinte : cela, le système le dit.
    public static let santeRevoquee = ProfilAppareil(
        nom: "sante_refusee_puis_revoquee", forme: .telephone, versionMajeure: 27, sante: .disponible,
        capteursMateriel: base.union([.pas, .pression, .position, .camera]),
        autorisations: [
            .activite: .nonVerifiable, .coeur: .nonVerifiable, .coeurRepos: .nonVerifiable,
            .oxygene: .nonVerifiable, .sommeil: .nonVerifiable,
            .micro: .refusee, .notifications: .refusee, .position: .restreinte
        ],
        lectures: [.pas: .vide, .frequenceCardiaque: .vide, .coeurRepos: .vide, .oxygene: .vide, .sommeil: .vide],
        montreJumelee: true)

    /// Une montre toute neuve : rien n'a été demandé.
    public static let montreNeuve = ProfilAppareil(
        nom: "montre_neuve", forme: .montre, versionMajeure: 27, sante: .disponible, capteursMateriel: base.union([.pression]))

    /// Une montre dont l'oxygène ne revient jamais (modèle sans ce capteur) : annoncé, pas inventé.
    public static let montreSansOxygene = ProfilAppareil(
        nom: "montre_sans_oxygene", forme: .montre, versionMajeure: 11, sante: .disponible, capteursMateriel: base,
        autorisations: [.micro: .accordee, .activite: .nonVerifiable, .coeur: .nonVerifiable, .coeurRepos: .nonVerifiable,
                        .oxygene: .nonVerifiable, .sommeil: .nonVerifiable],
        lectures: [.pas: .donnees, .frequenceCardiaque: .donnees, .coeurRepos: .donnees, .oxygene: .vide, .sommeil: .donnees])

    /// Une montre récente où tout répond.
    public static let montreRecente = ProfilAppareil(
        nom: "montre_recente", forme: .montre, versionMajeure: 27, sante: .disponible, capteursMateriel: base.union([.pression]),
        autorisations: [.micro: .accordee, .activite: .nonVerifiable, .coeur: .nonVerifiable, .coeurRepos: .nonVerifiable,
                        .oxygene: .nonVerifiable, .sommeil: .nonVerifiable],
        lectures: [.pas: .donnees, .frequenceCardiaque: .donnees, .coeurRepos: .donnees, .oxygene: .donnees, .sommeil: .donnees])

    public static let tous: [ProfilAppareil] = [
        telephoneRecent, telephoneAvecMontre, telephoneAncien, tabletteSansSante, tabletteAvecSante,
        santeRevoquee, montreNeuve, montreSansOxygene, montreRecente
    ]
}
