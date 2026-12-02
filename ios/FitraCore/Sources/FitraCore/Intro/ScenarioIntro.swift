import Foundation

public struct DisqueIntro: Equatable, Sendable {
    /// Le centre, en unités du logo ; le rayon = R × échelle.
    public let x: Double, y: Double, echelle: Double, opacite: Double
}

public struct LettreIntro: Equatable, Sendable {
    public let opacite: Double, echelleX: Double
    /// Le décalage vers le bas, en fraction de la hauteur de la lettre.
    public let decalageY: Double
}

/// La partie visible d'un tracé, en fractions de sa longueur.
public struct TronconIntro: Equatable, Sendable {
    public let debut: Double, fin: Double
    public var vide: Bool { fin <= debut }
}

/// Tout ce qui se dessine à un instant de l'intro complète.
public struct ImageIntro: Sendable {
    public let t: Double
    public let voile: Double
    /// Le rayon du trou rond (points), centré sur le cœur ; ≤ 0 : pas de trou.
    public let iris: Double
    public let stylo: DisqueIntro, stylo2: DisqueIntro, coeur: DisqueIntro
    public let ondes: [DisqueIntro]
    /// Les lettres f, i, t, r, a.
    public let lettres: [Character: LettreIntro]
    public let ligne: TronconIntro, ligne2: TronconIntro
    public let phraseOpacite: Double
    /// Le décalage de la phrase vers le bas, en points.
    public let phraseDecalage: Double
    public let sonOpacite: Double, passerOpacite: Double
    public let enceinte: Double
    public let fini: Bool
}

/// L'intro complète, IMAGE PAR IMAGE : le script du site (lib/ouverture.ts, commit fe300d9) traduit en valeurs à dessiner, comme sur Android
/// (capacites/…/intro/ScenarioIntro.kt). `gauche`, `haut`, `largeurLogo` : la boîte du logo à l'écran, en points ; l'écran, en points.
public struct ScenarioIntro: Sendable {
    public let s: Double, cx: Double, cy: Double, irisMax: Double, epaisseur: Double, xs0: Double, xBord: Double
    public let entree: EntreeIntro, sortie: SortieIntro
    public let instants: [Double]

    private let styloX, styloY, styloOpacite, styloEchelle: PisteIntro
    private let coeurOpacite, coeurEchelle: PisteIntro
    private let ondesOpacite, ondesEchelle: [PisteIntro]
    private let iOpacite, iEchelle: PisteIntro
    private let autres: [(Character, PisteIntro, PisteIntro)]
    private let ligneDecalage, ligne2Longueur: PisteIntro
    private let stylo2X, stylo2Y, stylo2Opacite, stylo2Echelle: PisteIntro
    private let phraseOpacite, phraseDecalage, iris, voile, actions, entreeSon, entreePasser: PisteIntro

    public init(gauche: Double, haut: Double, largeurLogo: Double, largeurEcran: Double, hauteurEcran: Double) {
        typealias T = PartitionIntro
        let OUT = CourbeIntro.sortieDouce
        s = largeurLogo / LogoFitra.L
        cx = gauche + LogoFitra.CX * s
        cy = haut + LogoFitra.CY * s
        let mx = max(cx, largeurEcran - cx), my = max(cy, hauteurEcran - cy)
        irisMax = (mx * mx + my * my).squareRoot() + 24
        epaisseur = max(2.2 / s, 18)
        xs0 = -(gauche - (gauche < 200 ? 10 : 28)) / s
        xBord = (largeurEcran - gauche) / s
        let e = GeometrieIntro.entree(xs0, s)
        let so = GeometrieIntro.sortie(xBord, s)
        entree = e
        sortie = so
        let inst = (e.manquants.map { T.trace[0] + $0 * T.trace[1] } + e.pics.map { T.trace[0] + e.q[$0] * T.trace[1] }).map { ($0 + 0.5).rounded(.down) }
        instants = inst

        styloX = PisteIntro(0).avec(AnimationIntro(T.trace[0], T.trace[1], .lineaire, e.q, e.sommets.map(\.x), avant: true))
        styloY = PisteIntro(0).avec(AnimationIntro(T.trace[0], T.trace[1], .lineaire, e.q, e.sommets.map(\.y), avant: true))
        styloOpacite = PisteIntro(0).avec(.simple(T.stylo[0], T.stylo[1], 0, 1, OUT)).avec(.simple(T.echange, 1, 1, 0))
        var se = PisteIntro(0.3).avec(.simple(T.stylo[0], T.stylo[1], 0.3, 0.62, OUT))
            .avec(AnimationIntro(T.repos, 900, OUT, [0, 0.3, 0.52, 0.7, 1], [0.62, 0.9, 0.62, 0.8, 0.62]))
        for ms in inst.dropLast() { se = se.avec(AnimationIntro(ms - 120, 520, OUT, [0, 0.3, 1], [0.62, 0.92, 0.62])) }
        styloEchelle = se.avec(.simple(T.trace[0] + T.trace[1], T.grossit, 0.62, 1, OUT))

        coeurOpacite = PisteIntro(0).avec(.simple(T.echange, 1, 0, 1))
        var ce = PisteIntro(1)
        for quand in T.coeurs {
            if quand >= T.echange { ce = ce.avec(AnimationIntro(quand, 460, OUT, [0, 0.35, 1], [1, 1.24, 1])) }
            if quand + T.dub >= T.echange { ce = ce.avec(AnimationIntro(quand + T.dub, 400, OUT, [0, 0.35, 1], [1, 1.14, 1])) }
        }
        coeurEchelle = ce
        ondesOpacite = T.coeurs.map { PisteIntro(0).avec(.simple($0, 1400, 0.5, 0, OUT)) }
        ondesEchelle = T.coeurs.map { PisteIntro(1).avec(.simple($0, 1400, 1, 3.4, OUT)) }

        iOpacite = PisteIntro(0).avec(.simple(T.fut[0], T.fut[1], 0, 1, OUT))
        iEchelle = PisteIntro(0.12).avec(.simple(T.fut[0], T.fut[1], 0.12, 1, OUT))
        autres = Array("ftra").enumerated().map { i, nom in
            let debut = T.lettres[0] + Double(i) * T.lettres[1]
            return (nom, PisteIntro(0).avec(.simple(debut, T.lettres[2], 0, 1, OUT)), PisteIntro(0.07).avec(.simple(debut, T.lettres[2], 0.07, 0, OUT)))
        }

        ligneDecalage = PisteIntro(1).avec(AnimationIntro(T.trace[0], T.trace[1], .lineaire, e.q, e.p.map { 1 - $0 }))
            .avec(.simple(T.retrait[0], T.retrait[1], 0, -1, .entreeSortie))
        var off: [Double] = [0, so.qHaut], val2: [Double] = [0, 0]
        for k in 1..<so.sommets.count { off.append(so.q[k]); val2.append(max(0, so.p[k] - so.pHaut)) }
        ligne2Longueur = PisteIntro(0).avec(AnimationIntro(T.sortie[0], T.sortie[1], .sortieDuPoint, off, val2))

        stylo2X = PisteIntro(0).avec(AnimationIntro(T.sortie[0], T.sortie[1], .sortieDuPoint, so.q, so.sommets.map(\.x), avant: true))
        stylo2Y = PisteIntro(0).avec(AnimationIntro(T.sortie[0], T.sortie[1], .sortieDuPoint, so.q, so.sommets.map(\.y), avant: true))
        stylo2Opacite = PisteIntro(0).avec(.simple(T.sortie[0], 300, 0, 1, OUT))
        stylo2Echelle = PisteIntro(0.3).avec(.simple(T.sortie[0], 300, 1, 0.5, OUT))

        phraseOpacite = PisteIntro(0).avec(.simple(T.phrase[0], T.phrase[1], 0, 1, OUT))
        phraseDecalage = PisteIntro(8).avec(.simple(T.phrase[0], T.phrase[1], 8, 0, OUT))
        iris = PisteIntro(-2).avec(.simple(T.iris[0], T.iris[1], -2, irisMax, .entreeSortie))
        voile = PisteIntro(1).avec(AnimationIntro(T.iris[0], T.iris[1], .lineaire, [0, 0.8, 1], [1, 1, 0]))
        actions = PisteIntro(1).avec(.simple(T.iris[0], 500, 1, 0))
        entreeSon = PisteIntro(0).avec(.simple(T.entreeSon[0], T.entreeSon[1], 0, 1, .easeSortie))
        entreePasser = PisteIntro(0).avec(.simple(T.entreePasser[0], T.entreePasser[1], 0, 1, .easeSortie))
    }

    /// La petite enceinte (app/globals.css, ou-enceinte) : dès 1 s, chaque seconde, un « lub » puis un « dub ».
    public func enceinte(_ t: Double) -> Double {
        if t < 1000 { return 1 }
        let u = (t - 1000).truncatingRemainder(dividingBy: 1000) / 1000
        let cles: [Double] = [0, 0.12, 0.24, 0.38, 0.52, 1], vals: [Double] = [1, 1.2, 1, 1.1, 1, 1]
        var i = 0
        while i < cles.count - 2 && cles[i + 1] <= u { i += 1 }
        let f = CourbeIntro.easeSortie.y((u - cles[i]) / (cles[i + 1] - cles[i]))
        return vals[i] + (vals[i + 1] - vals[i]) * f
    }

    public func image(_ t: Double) -> ImageIntro {
        var lettres: [Character: LettreIntro] = ["i": LettreIntro(opacite: iOpacite.valeur(t), echelleX: iEchelle.valeur(t), decalageY: 0)]
        for (nom, o, d) in autres { lettres[nom] = LettreIntro(opacite: o.valeur(t), echelleX: 1, decalageY: d.valeur(t)) }
        let o = ligneDecalage.valeur(t)
        let ligne = o >= 0 ? TronconIntro(debut: 0, fin: min(1, 1 - o)) : TronconIntro(debut: min(1, -o), fin: 1)
        let l2 = ligne2Longueur.valeur(t)
        let a = actions.valeur(t)
        return ImageIntro(
            t: t, voile: voile.valeur(t), iris: iris.valeur(t),
            stylo: DisqueIntro(x: styloX.valeur(t), y: styloY.valeur(t), echelle: styloEchelle.valeur(t), opacite: styloOpacite.valeur(t)),
            stylo2: DisqueIntro(x: stylo2X.valeur(t), y: stylo2Y.valeur(t), echelle: stylo2Echelle.valeur(t), opacite: stylo2Opacite.valeur(t)),
            coeur: DisqueIntro(x: LogoFitra.CX, y: LogoFitra.CY, echelle: coeurEchelle.valeur(t), opacite: coeurOpacite.valeur(t)),
            ondes: PartitionIntro.coeurs.indices.map { DisqueIntro(x: LogoFitra.CX, y: LogoFitra.CY, echelle: ondesEchelle[$0].valeur(t), opacite: ondesOpacite[$0].valeur(t)) },
            lettres: lettres, ligne: ligne,
            ligne2: l2 <= 0 ? TronconIntro(debut: sortie.pHaut, fin: sortie.pHaut) : TronconIntro(debut: sortie.pHaut, fin: min(1, sortie.pHaut + l2)),
            phraseOpacite: phraseOpacite.valeur(t), phraseDecalage: phraseDecalage.valeur(t),
            sonOpacite: a * entreeSon.valeur(t), passerOpacite: a * entreePasser.valeur(t),
            enceinte: enceinte(t), fini: t >= PartitionIntro.retire
        )
    }

    /// La hauteur du logo (points) : celle du site, clamp(4.4rem, 5vw + 2rem, 8rem).
    public static func hauteurDuLogo(_ largeurEcran: Double) -> Double { min(128, max(70.4, 0.05 * largeurEcran + 32)) }
    /// L'espace entre le logo et la phrase : clamp(1.5rem, 3.4vw, 2.4rem).
    public static func espacePhrase(_ largeurEcran: Double) -> Double { min(38.4, max(24, 0.034 * largeurEcran)) }
    /// La taille de la phrase : --text-chapo, clamp(1.1875rem, 1.0833rem + 0.463vw, 1.5rem).
    public static func taillePhrase(_ largeurEcran: Double) -> Double { min(24, max(19, 1.0833 * 16 + 0.00463 * largeurEcran)) }

    /// La version calme : le voile reste plein la première moitié, puis s'efface (1 s).
    public static func voileCalme(_ t: Double) -> Double {
        if t <= PartitionIntro.calme / 2 { return 1 }
        if t >= PartitionIntro.calme { return 0 }
        return 1 - (t - PartitionIntro.calme / 2) / (PartitionIntro.calme / 2)
    }

    /// « Passer » : le voile part de son opacité du moment et s'efface en 0,2 s.
    public static func voilePasse(opaciteAuToucher: Double, depuisLeToucher: Double) -> Double {
        depuisLeToucher >= PartitionIntro.passe ? 0 : opaciteAuToucher * (1 - depuisLeToucher / PartitionIntro.passe)
    }
}
