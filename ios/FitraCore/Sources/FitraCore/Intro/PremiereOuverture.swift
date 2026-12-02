import Foundation

/// Ce que l'appli montre à son ouverture.
public enum ModeIntro: Sendable, Equatable {
    /// L'intro du site, au cœur qui bat (11,65 s, passable par le bouton « Passer »).
    case complete
    /// Réduire les animations : le logo, la phrase, un fondu d'une seconde, sans mouvement ni son.
    case calme
    /// Déjà vue : rien.
    case aucune
}

/// Le drapeau local « l'intro est déjà vue » (UserDefaults sur iPhone).
public protocol DrapeauIntro {
    func dejaVue() -> Bool
    func marquerVue()
}

/// L'intro se montre UNE fois, à la toute première ouverture, puis plus jamais. Le drapeau est posé AVANT de la montrer :
/// une intro interrompue (l'appli fermée, un appel) ou qui plante ne revient pas, et ne peut pas boucler.
public enum PremiereOuverture {
    public static func decider(_ drapeau: DrapeauIntro, mouvementReduit: Bool) -> ModeIntro {
        if drapeau.dejaVue() { return .aucune }
        drapeau.marquerVue()
        return mouvementReduit ? .calme : .complete
    }
}

/// Le son des battements. Sur iPhone, la session audio « ambient » laisse le système se taire au mode silencieux (le bouton ne peut pas passer
/// outre) ; le bouton couper/activer, comme sur le site : « Couper le son » tant qu'il joue, « Activer le son » une fois coupé.
public struct EtatSon: Equatable, Sendable {
    public var coupeParLaPersonne: Bool
    /// Sur iPhone, le système ne dit pas si le mode silencieux est mis : toujours faux, la session « ambient » s'en charge.
    public var telephoneSilencieux: Bool

    public init(coupeParLaPersonne: Bool = false, telephoneSilencieux: Bool = false) {
        self.coupeParLaPersonne = coupeParLaPersonne
        self.telephoneSilencieux = telephoneSilencieux
    }

    public var volume: Float { coupeParLaPersonne || telephoneSilencieux ? 0 : 1 }
    public var boutonVisible: Bool { !telephoneSilencieux }
    public func libelle(_ t: TextesIntro) -> String { coupeParLaPersonne ? t.activerSon : t.couperSon }
    public func toucher() -> EtatSon { var e = self; e.coupeParLaPersonne.toggle(); return e }
}
