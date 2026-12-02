import Foundation

/// Les mots des pièces jointes. Rangés dans FitraCore pour être compilés et figés par les tests (l'appli n'est compilée que par xcodebuild).
/// Le reste de l'appli est en français ; seule la phrase de la démo avant la première image est dans les trois langues.
public enum TextesPieces {
    /// FAUX : l'arabe des deux marques des tours suivants (`envoyeePlusTot`) n'est pas encore relu. L'arabe de la phrase de la démo, lui, est VALIDÉ par
    /// le propriétaire. L'arabe déjà relu de l'accord (`TextesAccordIA.arabeRelu`) n'est pas touché.
    public static let arabeRelu = false

    /// LA phrase dite UNE fois, avant la première image de la démo (le refus de la démo ne lit pas une image ; contrat-ia-demo.md §10). La MÊME sur
    /// l'iPhone et sur Android. Phrase FINALE de la session 1, validée par le propriétaire (fr, ar) ; en relue par la session 1. Elle ne dit
    /// jamais « le filtre d'identité » (contrat-ia-demo.md §1 : le refus de la démo n'est jamais présenté comme lui). L'intérieur de l'appli est en
    /// français (choix du propriétaire) : l'anglais et l'arabe sont ici pour Android et pour plus tard.
    public static func avantLaPremiereImage(_ langue: LangueConversation) -> String {
        switch langue {
        case .fr: "Ta photo part chez Infomaniak, en Suisse, seulement le temps de produire la réponse : ni Infomaniak ni Fitra ne la gardent. Les protections de l'appli ne lisent pas les images : évite les papiers d'identité et les visages d'autres personnes."
        case .en: "Your photo goes to Infomaniak, in Switzerland, only for the time it takes to produce the reply: neither Infomaniak nor Fitra keeps it. The app's protections do not read images: avoid identity documents and other people's faces."
        case .ar: "تُرسَل صورتك إلى Infomaniak في سويسرا طوال الوقت اللازم للرد فقط، ولا تحتفظ بها Infomaniak ولا Fitra. أدوات الحماية في التطبيق لا تقرأ الصور: تجنَّب وثائق الهوية ووجوه الآخرين."
        }
    }

    /// Dans la démo, le choix « Vidéo » est grisé, avec cette phrase (jamais un bouton qui échoue en silence).
    public static var videoPasDansLaDemo: String { Chaines["pieces.videos_arrivent_avec_ia_toi"] }
    /// Quand une conversation ne prend AUCUNE pièce, le bouton « Joindre » reste visible, grisé, avec cette phrase.
    public static var rienDansCetteConversation: String { Chaines["pieces.images_videos_arrivent_avec_ia"] }

    // Le bouton « Joindre » et ses choix (en français, comme le reste de l'appli).
    public static var joindre: String { Chaines["conversation.joindre"] }
    public static var galerie: String { Chaines["pieces.galerie"] }
    public static var appareilPhoto: String { Chaines["pieces.appareil_photo"] }
    public static var fichiers: String { Chaines["pieces.fichiers"] }
    public static var video: String { Chaines["pieces.video"] }
    public static var retirer: String { Chaines["pieces.retirer_piece"] }
    public static var preparation: String { Chaines["pieces.preparation_piece"] }
    public static var envoiDesPieces: String { Chaines["pieces.envoi_pieces_ordinateur"] }
    public static var pasDAppareilPhoto: String { Chaines["pieces.appareil_photo_sur_appareil"] }
    public static var appareilPhotoRefuse: String { Chaines["pieces.fitra_acces_appareil_photo_tu"] }

    public static func libelle(_ g: GenreDeChoix) -> String {
        switch g {
        case .galerie: galerie
        case .appareilPhoto: appareilPhoto
        case .fichiers: fichiers
        case .video: video
        }
    }

    /// Ce qui remplace une pièce envoyée plus tôt, aux tours suivants (elle ne repart jamais : contrat-ia-demo.md §10). Dans la langue de la conversation ;
    /// l'arabe est à relire (`arabeRelu`).
    public static func envoyeePlusTot(_ t: TypePiece, _ l: LangueConversation) -> String {
        switch (t.estUneVideo, l) {
        case (false, .fr): "[image envoyée plus tôt]"
        case (false, .en): "[image sent earlier]"
        case (false, .ar): "[صورة أُرسلت سابقًا]"
        case (true, .fr): "[vidéo envoyée plus tôt]"
        case (true, .en): "[video sent earlier]"
        case (true, .ar): "[فيديو أُرسل سابقًا]"
        }
    }

    /// Les phrases que l'ORDINATEUR dit aussi sont reprises telles quelles de la session 3 (task-ia-conversation-report.md, « Pièces jointes ») : le Mac et
    /// l'appli disent la même chose.
    public static func erreur(_ e: ErreurPiece) -> String {
        switch e {
        case .indisponible: Chaines["pieces.conversation_ne_prend_pieces_jointes"]
        case .typeRefuse: Chaines["pieces.fichier_accepte_photos_jpeg_png"]
        case .videoIndisponible: videoPasDansLaDemo
        case .tropGrande: Chaines["pieces.fichier_depasse_50_mo"]
        case .tropGrandePourLaDemo: Chaines["pieces.image_trop_grande_pour_demo"]
        case .limiteDuJour: Chaines["pieces.appareil_envoye_beaucoup_pieces_aujourd"]
        case .tropDePieces: Chaines["pieces.5_pieces_jointes_plus_par"]
        case .illisible: Chaines["pieces.fichier_ne_se_lit_choisis"]
        case .alteree: Chaines["pieces.ordinateur_recu_fichier_entier_rien"]
        case .refusee(let code): code == "piece_refusee" ? Chaines["pieces.demo_accepte_image_rien_parti"] : Chaines["pieces.fichier_arrive_entier_renvoie"]
        case .routeAbsente: Chaines["pieces.ordinateur_ne_recoit_encore_pieces"]
        case .expiree: Chaines["pieces.piece_jointe_plus_disponible_elle"]
        }
    }

    /// Un message plein : la démo prend une image, le chemin « personne » cinq pièces.
    public static func plein(_ parMessage: Int) -> String { parMessage == 1 ? Chaines["pieces.seule_image_par_message_dans"] : erreur(.tropDePieces) }

    /// La phrase d'une pièce refusée sur CET écran (un message plein se dit selon ce qu'il prend).
    public static func phrase(_ e: ErreurPiece, parMessage: Int) -> String { e == .tropDePieces ? plein(parMessage) : erreur(e) }
}
