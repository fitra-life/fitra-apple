import Foundation

/// Le texte de l'accord qui précède le premier message (règle 5.1.2(i) d'Apple : dire À QUI les messages sont envoyés, et obtenir la permission avant).
/// Il vient de la session 2, qui tient le service de démonstration : MOT POUR MOT, dans les trois langues (version corrigée après la lecture des conditions
/// d'Infomaniak, « LLM API », art. 6). Il ne dit JAMAIS « rien n'est gardé » de façon absolue : Infomaniak garde le texte le temps de répondre et des données
/// techniques pour la facturation ; Fitra garde seulement un extrait que la personne choisit de signaler, 30 jours. Les trois textes sont figés par un test.
///
/// Ils sont rangés ICI, par langue, en attendant les traductions de l'appli (le reste de l'appli n'est écrit qu'en français pour l'instant).
public enum TextesAccordIA {
    /// VRAI : l'arabe a été relu par le propriétaire (le texte de l'accord, le titre, les boutons : bons tels quels ; la phrase « ce que la démo
    /// n'envoie pas » : une correction, « موقع » seul pouvant se lire « site web », donc « موقعك الجغرافي »). Tout NOUVEAU texte arabe repasse à FAUX
    /// jusqu'à sa relecture.
    public static let arabeRelu = true

    public static func texte(_ langue: LangueConversation) -> String {
        switch langue {
        case .fr: "Pour te répondre, cette démo envoie tes messages à une IA : Gemma 4, un modèle ouvert créé par Google, qui tourne chez Infomaniak, en Suisse. Google ne reçoit rien. Infomaniak ne garde le texte de tes messages que le temps de te répondre, ne s'en sert pas pour entraîner ses IA, et ne conserve que des données techniques (heure, taille des requêtes) pour la facturation. Fitra ne garde pas tes messages : seul un extrait que tu choisis de signaler est gardé 30 jours."
        case .en: "To reply, this demo sends your messages to an AI: Gemma 4, an open model created by Google, running at Infomaniak in Switzerland. Google receives nothing. Infomaniak keeps the text of your messages only for the time it takes to reply, does not use it to train its AI, and keeps only technical data (time, size of requests) for billing. Fitra does not keep your messages: only an excerpt you choose to report is kept for 30 days."
        case .ar: "للردّ عليك، يرسل هذا العرض التجريبي رسائلك إلى ذكاءٍ اصطناعي: Gemma 4، وهو نموذجٌ مفتوح أنشأته Google، ويعمل لدى Infomaniak في سويسرا. لا تتلقّى Google شيئًا. لا تحتفظ Infomaniak بنصّ رسائلك إلا طوال مدة معالجتها للردّ عليك، ولا تستخدمه لتدريب ذكائها الاصطناعي، ولا تحتفظ إلا ببياناتٍ تقنية (الوقت وحجم الطلبات) لأغراض الفوترة. ولا تحتفظ Fitra برسائلك: لا يُحفظ إلا مقتطفٌ تختار الإبلاغ عنه، لمدة 30 يومًا."
        }
    }

    public static func titre(_ langue: LangueConversation) -> String {
        switch langue {
        case .fr: "Avant de commencer"
        case .en: "Before you start"
        case .ar: "قبل أن نبدأ"
        }
    }

    /// Deux boutons explicites, d'égale importance : jamais une case précochée.
    public static func accepter(_ langue: LangueConversation) -> String {
        switch langue {
        case .fr: "J'accepte"
        case .en: "I accept"
        case .ar: "أوافق"
        }
    }

    public static func refuser(_ langue: LangueConversation) -> String {
        switch langue {
        case .fr: "Non merci"
        case .en: "No thanks"
        case .ar: "لا، شكرًا"
        }
    }

    /// Ce que la démo refuse d'envoyer (la phrase est juste : elle reste).
    public static func eviter(_ langue: LangueConversation) -> String {
        switch langue {
        case .fr: "N'y écris pas d'informations personnelles : l'appli refuse d'envoyer une adresse e-mail, un numéro de téléphone, un IBAN ou une position."
        case .en: "Don't write personal information: the app refuses to send an email address, a phone number, an IBAN or a location."
        case .ar: "لا تكتب معلومات شخصية: يرفض التطبيق إرسال عنوان بريد إلكتروني أو رقم هاتف أو IBAN أو موقعك الجغرافي."
        }
    }
}
