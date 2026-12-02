import Foundation

/// Une courbe d'accélération : la progression du temps (0…1) donne la progression de l'effet.
public enum CourbeIntro: Sendable, Equatable {
    case lineaire
    /// `cubic-bezier(x1, y1, x2, y2)` en CSS.
    case bezier(Double, Double, Double, Double)

    /// `OUT` de l'ouverture du site (lib/ouverture.ts).
    public static let sortieDouce = CourbeIntro.bezier(0.23, 1, 0.32, 1)
    /// `SORTIE` du site : le point qui ressort par la droite.
    public static let sortieDuPoint = CourbeIntro.bezier(0.35, 0, 0.7, 0.8)
    /// Le retrait de la ligne et l'iris.
    public static let entreeSortie = CourbeIntro.bezier(0.77, 0, 0.175, 1)
    /// `--ease-sortie` du site (app/globals.css) : l'entrée des boutons et l'enceinte qui bat.
    public static let easeSortie = CourbeIntro.bezier(0.16, 1, 0.3, 1)

    public func y(_ x: Double) -> Double {
        switch self {
        case .lineaire: return x
        case let .bezier(x1, y1, x2, y2):
            if x <= 0 { return 0 }
            if x >= 1 { return 1 }
            func b(_ a: Double, _ c: Double, _ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * c + t * t * t }
            func db(_ a: Double, _ c: Double, _ t: Double) -> Double { 3 * (1 - t) * (1 - t) * a + 6 * (1 - t) * t * (c - a) + 3 * t * t * (1 - c) }
            var t = x
            for _ in 0..<8 {
                let e = b(x1, x2, t) - x
                if abs(e) < 1e-9 { return b(y1, y2, t) }
                let d = db(x1, x2, t)
                if abs(d) < 1e-6 { break }
                t -= e / d
            }
            var lo = 0.0, hi = 1.0
            t = x
            for _ in 0..<60 {
                let v = b(x1, x2, t)
                if abs(v - x) < 1e-9 { break }
                if v < x { lo = t } else { hi = t }
                t = (lo + hi) / 2
            }
            return b(y1, y2, t)
        }
    }
}

/// Une animation, à la manière de `element.animate(images, { delay, duration, easing, fill })` : la courbe s'applique à la progression de
/// TOUTE l'animation, puis les images clés s'interpolent en ligne droite. `avant` : remplie avant son début (« both ») ; toutes sont remplies après.
public struct AnimationIntro: Sendable {
    public let debut: Double, duree: Double, courbe: CourbeIntro
    public let offsets: [Double], valeurs: [Double]
    public let avant: Bool

    public init(_ debut: Double, _ duree: Double, _ courbe: CourbeIntro, _ offsets: [Double], _ valeurs: [Double], avant: Bool = false) {
        precondition(offsets.count == valeurs.count && offsets.count >= 2, "au moins deux images clés")
        self.debut = debut; self.duree = duree; self.courbe = courbe; self.offsets = offsets; self.valeurs = valeurs; self.avant = avant
    }

    public static func simple(_ debut: Double, _ duree: Double, _ de: Double, _ a: Double, _ courbe: CourbeIntro = .lineaire) -> AnimationIntro {
        AnimationIntro(debut, duree, courbe, [0, 1], [de, a])
    }

    public func valeur(_ t: Double) -> Double? {
        let progression: Double
        if t < debut {
            guard avant else { return nil }
            progression = 0
        } else if t >= debut + duree {
            progression = 1
        } else {
            progression = (t - debut) / duree
        }
        return interpoler(courbe.y(progression))
    }

    private func interpoler(_ u: Double) -> Double {
        let n = offsets.count
        if u <= offsets[0] { return valeurs[0] }
        if u >= offsets[n - 1] { return valeurs[n - 1] }
        var i = 0
        while i < n - 2 && offsets[i + 1] <= u { i += 1 }
        let a = offsets[i], b = offsets[i + 1]
        if b <= a { return valeurs[i + 1] }
        return valeurs[i] + (valeurs[i + 1] - valeurs[i]) * (u - a) / (b - a)
    }
}

/// Une propriété animée : sa valeur de départ (le CSS) et ses animations dans l'ordre où le site les crée. La DERNIÈRE créée qui s'applique l'emporte.
public struct PisteIntro: Sendable {
    private let base: Double
    private var animations: [AnimationIntro] = []
    public init(_ base: Double) { self.base = base }
    public func avec(_ a: AnimationIntro) -> PisteIntro { var p = self; p.animations.append(a); return p }
    public func valeur(_ t: Double) -> Double {
        for a in animations.reversed() { if let v = a.valeur(t) { return v } }
        return base
    }
}
