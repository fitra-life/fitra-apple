import Foundation
import FitraCore

/// Les mots que la personne lit. Aucun prix, aucun lien d'achat, aucune mention d'achat : ce n'est pas l'objet de cet écran.
enum Textes {
    static var phraseIA: String { Chaines["app.tu_parles_ia_humain"] }
    static let badgeIA = "IA"
    static var confidentialite: String { Chaines["accueil.confidentialite"] }

    // La connexion : le code vient du service, la question vient de la machine de liaison.
    static var relierMonIA: String { Chaines["accueil.relier"] }
    static var relierMaMontre: String { Chaines["app.relier_ma_montre"] }
    static var phraseRelierMontre: String { Chaines["app.montre_te_donne_code_entrer"] }
    static var phraseRelier: String { Chaines["app.ia_te_rejoint_ici_code"] }
    static var entreCeCode: String { Chaines["app.entre_code_sur_fitra_life"] }
    static var nouveauCode: String { Chaines["app.nouveau_code"] }
    static var oui: String { Chaines["compte.oui_moi"] }
    static var non: String { Chaines["compte.non"] }
    static var relie: String { Chaines["app.relie_ia"] }
    static var codeExpire: String { Chaines["app.code_expire"] }
    static var aVerifier: String { Chaines["app.liaison_verifier_rien_ete_efface"] }
    static var revoquee: String { Chaines["compte.appareil_plus_relie_compte"] }
    static var relierDeNouveau: String { Chaines["compte.relier_nouveau"] }
    static var pasDeReseau: String { Chaines["app.reseau_pour_moment_reessaie_dans"] }
    static var reessayer: String { Chaines["charte.reessayer"] }
    // L'écran des licences (Licence Fitra, puis licences tierces du pont) : le titre est aussi le nom du bouton qui l'ouvre.
    static var licences: String { Chaines["licences.titre"] }
    static var licencesIllisibles: String { Chaines["licences.illisibles"] }

    static func reessayerDans(_ secondes: Int) -> String { Chaines.format("app.trop_essais_reessaie_dans", ["secondes": secondes]) }
    static func valableEncore(_ reste: Int) -> String { Chaines.format("app.valable_encore_min", ["minutes": reste / 60, "secondes_restantes": reste % 60]) }
    static func codeLu(_ code: String) -> String { Chaines.format("app.code_lu", ["code": code.map(String.init).joined(separator: " ")]) }

    static func erreur(_ raison: ModeleConnexion.Raison) -> String {
        switch raison {
        case .requeteInvalide: Chaines["app.quelque_chose_ne_va_dans"]
        case .refuse: Chaines["app.service_accepte_demande_reessaie_plus"]
        case .stockage: Chaines["app.impossible_ranger_cles_sur_appareil"]
        }
    }

    // Le code de revue des boutiques (« J'ai un code de revue ») : la personne qui vérifie l'appli le tape ICI, sans navigateur, sous le code et le QR.
    // Aucun mot « clé » : ce n'est pas une clé, c'est un code. Phrases du catalogue (revue.*), validées par le propriétaire ; en et ar provisoires.
    static var revueJAiUnCode: String { Chaines["revue.j_ai_un_code"] }
    static var revueTitre: String { Chaines["revue.titre"] }
    static var revueExplication: String { Chaines["revue.explication"] }
    static var revueChamp: String { Chaines["revue.champ"] }
    static var revueValider: String { Chaines["revue.valider"] }
    static var revueMalForme: String { Chaines["revue.mal_forme"] }
    static var revueNonAccepte: String { Chaines["revue.non_accepte"] }
    static var revueDejaApprouve: String { Chaines["revue.deja_approuve"] }

    static func revueErreur(_ e: ErreurRevue) -> String {
        switch e {
        case .requeteRefusee: revueMalForme
        case .codeRefuse: revueNonAccepte
        case .dejaApprouve: revueDejaApprouve
        case .lienExpire: codeExpire
        case .attendre(let secondes): reessayerDans(secondes)
        case .indisponible, .etatIncompatible: pasDeReseau
        }
    }

    // La suppression du compte (règle 5.1.1(v) d'Apple) : distincte de « Délier cet appareil ».
    static var supprimerMonCompte: String { Chaines["compte.supprimer_mon_compte"] }
    // En v1, l'IA et sa mémoire vivent sur l'ordinateur de la personne : la suppression du compte ne les touche pas (phrase validée par le propriétaire).
    static var suppressionExplication: String { Chaines["app.cela_supprime_compte_appareils_relies"] }
    static func suppressionTape(_ nom: String) -> String { Chaines.format("app.pour_confirmer_tape", ["nom": nom]) }
    static var suppressionEmailEnvoye: String { Chaines["app.regarde_e_mail_pour_confirmer"] }
    static var suppressionRefusee: String { Chaines["app.service_accepte_demande_tu_peux"] }
    static var suppressionNonRelie: String { Chaines["app.appareil_relie_compte_tu_peux"] }
    static var verrouRefuse: String { Chaines["app.verrou_appareil_confirme_rien_ete"] }
    static var terminerSurLeSite: String { Chaines["app.terminer_sur_site"] }
    static var fermer: String { Chaines["app.fermer"] }

    // « Délier cet appareil » (point 23 du contrat des applis) : distinct de « Supprimer mon compte ». Rien n'est effacé ici avant la réponse du service.
    static var delierTitre: String { Chaines["compte.delier_appareil"] }
    static var delierQuestion: String { Chaines["app.delier_appareil_faudra_relier_nouveau"] }
    static var annuler: String { Chaines["conversation.annuler"] }
    static var terminer: String { Chaines["compte.termine"] }
    static var delierPanne: String { Chaines["app.appareil_encore_delie_service_ne"] }
    static var delierRefuse: String { Chaines["app.service_accepte_demande_appareil_encore"] }
    static var delieOk: String { Chaines["app.appareil_delie_tu_pourras_relier"] }
    static var delierEffacerQuandMeme: String { Chaines["app.effacer_quand_meme_sur_appareil"] }
    static var delierEffaceIci: String { Chaines["app.cles_appareil_sont_effacees_ici"] }
    static var delierErreurLocale: String { Chaines["app.impossible_effacer_cles_sur_appareil"] }
    static var delierImpossible: String { Chaines["app.appareil_relie_rien_delier"] }

    // Mon ordinateur (contrat-appareil-ia-personne.md) : l'IA de la personne tourne sur SON ordinateur ; le texte va de ce téléphone à lui, sans passer par Fitra.
    static var personneOuvrir: String { Chaines["app.parler_ia_mon_ordinateur"] }
    static var personneTitre: String { Chaines["app.mon_ordinateur"] }
    static var personneExplication: String { Chaines["app.message_part_telephone_vers_ordinateur"] }
    static var personneSeulementOuvert: String { Chaines["app.ia_repond_quand_fitra_ouvert"] }
    static var personneScanner: String { Chaines["app.scanner_code"] }
    static var personneColler: String { Chaines["app.colle_code"] }
    static let personneCodePlaceholder = "fitra-connect:1?…"
    static var personneRelier: String { Chaines["conversation.relier"] }
    static let personneSansCode = TextesPersonne.sansCode
    static var personneDeverrouiller: String { Chaines["verrou.deverrouiller"] }
    static var personneDisOui: String { Chaines["app.dis_oui_sur_mac_ordinateur"] }
    static var personneEnCours: String { Chaines["app.connexion_ordinateur_cela_peut_prendre"] }
    static var personneEndormie: String { Chaines["app.lien_avec_ordinateur_ferme_rouvre"] }
    static var personneRouvrir: String { Chaines["app.rouvrir_lien"] }
    static var personneDelier: String { Chaines["app.delier_ordinateur"] }
    static var personneDelierExplication: String { Chaines["app.fitra_oublie_ordinateur_sur_telephone"] }
    static var personneViseLeCode: String { Chaines["app.vise_code_affiche_sur_ordinateur"] }
    static var personneSansCamera: String { Chaines["app.camera_ici_colle_code_place"] }
    static var ouvreFitraSurIPhone: String { Chaines["app.ouvre_fitra_sur_iphone_relie"] }
    static var personneCameraRefusee: String { Chaines["app.fitra_acces_camera_autorise_dans"] }

    // La charte (point 20 du contrat des applis).
    static var charteTitre: String { Chaines["charte.charte_fitra"] }
    static var charteTexteEntier: String { Chaines["app.lire_texte_entier"] }
    static var charteJAccepte: String { Chaines["charte.j_ai_lu_charte_je"] }
    static var charteAccepter: String { Chaines["charte.accepter"] }
    static var charteLire: String { Chaines["app.lire_nouvelle_charte"] }
    static var charteMiseAJour: String { Chaines["app.version_charte_ne_correspond_celle"] }
    static var charteErreur: String { Chaines["app.charte_pu_etre_enregistree_reessaie"] }
    static var charteNonChargee: String { Chaines["app.charte_pu_etre_chargee"] }
    static func charteBandeau(_ avant: Date) -> String { Chaines.format("app.nouvelle_charte_arrive_lis_accepte", ["date": avant.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(Locale(identifier: Chaines.langue)))]) }

    // La conversation en texte (contrat-ia-demo.md v2) : rien n'est gardé sur le téléphone, rien n'est envoyé sans un geste.
    static var conversationTitre: String { Chaines["app.conversation"] }
    static var conversationMenu: String { Chaines["app.plus_options"] }
    static var parlerAMonIA: String { Chaines["accueil.parler"] }
    static var ecrisTonMessage: String { Chaines["app.ecris_message"] }
    static var envoyer: String { Chaines["conversation.envoyer"] }
    static var arreter: String { Chaines["app.arreter"] }
    static var nouvelleConversation: String { Chaines["app.nouvelle_conversation"] }
    static var reponseArretee: String { Chaines["app.reponse_arretee"] }
    static var reponseInterrompue: String { Chaines["app.reponse_interrompue_qui_arrive_reste"] }
    static var reponseRetenue: String { Chaines["app.reponse_ete_retenue"] }
    static var reponseCoupee: String { Chaines["conversation.reponse_ete_coupee_elle_etait"] }
    static var limiteAtteinte: String { Chaines["app.demonstration_atteint_sa_limite_pour"] }
    static var iaNeRepondPas: String { Chaines["app.ia_ne_repond_pour_moment"] }
    static var messageTropLong: String { Chaines["app.message_trop_long_2_000"] }
    static var conversationPleine: String { Chaines["app.conversation_pleine"] }
    static var renoncer: String { Chaines["app.renoncer"] }

    static func attente(_ secondes: Int?) -> String {
        guard let s = secondes else { return Chaines["app.reessaie_plus_tard"] }
        return s < 90 ? Chaines.format("app.reessaie_dans", ["secondes": s]) : Chaines.format("app.reessaie_dans_min", ["minutes": (s + 59) / 60])
    }

    // L'accord qui NOMME l'IA tierce : le texte, le titre et les deux boutons sont dans FitraCore (`TextesAccordIA`), dans les trois langues.

    // Ce que la démonstration n'envoie pas : la phrase DIT ce qui est refusé et pourquoi (jamais « le filtre »).
    static var refuseDemo: String { Chaines["app.pour_protection_demo_envoie_adresse"] }
    static func libelle(_ m: MotifRefus) -> String {
        switch m {
        case .adresseEmail: Chaines["app.adresse_e_mail"]
        case .numero: Chaines["app.numero"]
        case .iban: Chaines["app.iban"]
        case .position: Chaines["app.position"]
        }
    }
    static func refuseTrouve(_ motifs: [MotifRefus]) -> String { Chaines.format("app.dans_ton_message", ["elements": motifs.map(libelle).joined(separator: Chaines["liste.separateur"])]) }

    static func erreurConversation(_ e: ErreurConversation) -> String {
        switch e {
        case .nonRelie, .liaisonNonConfirmee: Chaines["app.relie_abord_appareil_compte"]
        case .appareilRevoque: Chaines["compte.appareil_plus_relie_compte"]
        case .nonOuverte: Chaines["demo.demonstration_reservee_verification_boutiques"]   // 404 ia_inconnue (validé par le propriétaire ; la même clé qu'Android)
        case .iPhoneNonPret: ouvreFitraSurIPhone
        case .tropDEssais(let s): Chaines["app.trop_messages_coup"] + " " + attente(s)
        case .quotaAtteint(let s): limiteAtteinte + " " + attente(s)
        case .indisponible(let s): iaNeRepondPas + " " + attente(s)
        case .reseau: pasDeReseau
        case .conversationTropLongue: Chaines["app.conversation_trop_longue_commence_nouvelle"]
        case .refuseeAvantEnvoi: refuseDemo
        case .filtreFerme: Chaines["app.conversation_ouverte_dans_version"]
        case .piece(let p): TextesPieces.erreur(p)
        case .refuse(let code) where TextesPersonne.refus(code: code) != nil: TextesPersonne.refus(code: code) ?? ""
        case .nonAutorise, .demandeRefusee, .formatRefuse, .refuse, .reponseInattendue, .signalementNonPrisEnCharge:
            Chaines["app.service_accepte_demande_mets_fitra"]
        }
    }

    // La conversation sur la montre.
    static var relieDAbord: String { Chaines["app.relie_abord_montre"] }
    static var charteSurLiPhone: String { Chaines["app.accepte_charte_sur_iphone_puis"] }
    static var charteNonLue: String { Chaines["app.charte_pu_etre_lue_reessaie"] }
    static var conversationIndisponible: String { Chaines["app.conversation_pu_ouvrir_reessaie_dans"] }
    // La coquille du cockpit (VALIDÉ par le propriétaire, spec §1.11 c) : un lien d'une page qui mène ailleurs que vers ton ordinateur ; « Ouvrir » et « Annuler »
    static var coquilleLienExterne: String { Chaines["coquille.ouvrir_lien_dans_navigateur"] }
    static var coquilleOuvrirLeLien: String { Chaines["coquille.ouvrir"] }
    static var touchePourDicter: String { Chaines["app.touche_champ_pour_dicter"] }

    /// La petite phrase sous une réponse, selon son état (la même sur l'iPhone et sur la montre).
    static func note(_ etat: MessageAffiche.Etat) -> String? {
        switch etat {
        case .envoye, .enCours, .complet, .retenu: nil
        case .coupeParLaLongueur: reponseCoupee
        case .interrompu: reponseInterrompue
        case .arrete: reponseArretee
        case .limiteAtteinte(let apres): limiteAtteinte + " " + attente(apres)
        case .enErreur(_, _, let apres): iaNeRepondPas + " " + attente(apres)
        }
    }

    // Arrêter et signaler (règle 1.2 d'Apple).
    static var signalerTitre: String { Chaines["demo.arreter_signaler"] }
    static let signalerMotif = "Pourquoi ?"
    static var signalerExplication: String { Chaines["app.derniere_reponse_ia_sera_envoyee"] }
    static var signalerEnvoyer: String { Chaines["app.envoyer_signalement"] }
    static func libelle(_ m: MotifSignalement) -> String {
        switch m {
        case .offensant: Chaines["demo.offensant"]
        case .dangereux: Chaines["demo.dangereux"]
        case .faux: Chaines["demo.faux"]
        case .autre: Chaines["demo.autre"]
        }
    }
    static var signalementEnvoye: String { Chaines["app.merci_signalement_envoye_conversation_effacee"] }
    static var signalementEchec: String { Chaines["app.signalement_pu_etre_envoye"] }
    static var signalementRienASignaler: String { Chaines["app.conversation_effacee_avait_reponse_signaler"] }
}
