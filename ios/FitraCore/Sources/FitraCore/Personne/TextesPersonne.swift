import Foundation

/// Les phrases du chemin « personne » : ce que la personne lit quand le pont ne démarre pas. Chaque code du pont a SA phrase, et dit quoi faire.
public enum TextesPersonne {
    /// Ce que le système dit au moment de déverrouiller (visage, empreinte, sinon le code de l'appareil).
    public static var raisonDuVerrou: String { Chaines["ordinateur.deverrouille_fitra_pour_parler_ia"] }
    /// Sans aucun code sur l'appareil, le chemin « personne » reste fermé.
    public static var sansCode: String { Chaines["ordinateur.active_code_sur_iphone_pour"] }

    public static func erreur(_ e: ErreurPont) -> String {
        switch e {
        case .cleExpiree: Chaines["ordinateur.code_expire_dure_5_minutes"]
        case .controleInjoignable: Chaines["ordinateur.fitra_arrive_joindre_service_liaison"]
        case .pairInjoignable: Chaines["ordinateur.ordinateur_ne_repond_verifie_fitra"]
        case .empreinte: Chaines["ordinateur.empreinte_ordinateur_celle_code_par"]
        case .appareilRevoque: Chaines["ordinateur.ordinateur_retire_telephone_relie_nouveau"]
        case .qrInvalide: Chaines["ordinateur.code_fitra_affiche_code_sur"]
        case .autre(let code) where code == PontNonEmbarque.code: Chaines["ordinateur.version_fitra_ne_sait_encore"]
        case .autre: Chaines["ordinateur.impossible_te_relier_ordinateur_reessaie"]
        }
    }

    /// Les refus que l'ordinateur ou le pont rendent PENDANT la conversation, avec leur code ; `nil` pour un code que cette version ne connaît pas
    /// (l'écran dit alors la phrase générale).
    public static func refus(code: String?) -> String? {
        switch code {
        case "appareil_en_attente": Chaines["ordinateur.ordinateur_attend_accord_accepte_telephone"]
        case "portee_refusee": Chaines["ordinateur.ordinateur_autorise_telephone_parler_ia"]
        case "empreinte": Chaines["ordinateur.ordinateur_son_empreinte_ne_correspond"]
        case "jeton_pont": Chaines["ordinateur.lien_avec_ordinateur_vient_se"]
        default: nil
        }
    }
}
