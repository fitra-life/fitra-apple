import Foundation

/// La partition de l'intro, en millisecondes : CELLE DU SITE (lib/ouverture.ts, PARTITION, commit fe300d9), 11,65 s en tout.
public enum PartitionIntro {
    public static let stylo: [Double] = [0, 700]
    public static let repos = 800.0
    public static let trace: [Double] = [1000, 3800]
    public static let cibles: [Double] = [700.0 / 3800, 1700.0 / 3800, 2750.0 / 3800]
    public static let grossit = 300.0
    public static let echange = 5100.0
    public static let coeurs: [Double] = [4800, 5800, 6800, 7800, 8800, 9800, 10800]
    public static let dub = 300.0
    public static let fut: [Double] = [4700, 700]
    public static let lettres: [Double] = [5200, 150, 900]
    public static let retrait: [Double] = [5600, 1200]
    public static let phrase: [Double] = [6000, 1000]
    public static let sortie: [Double] = [7150, 3600]
    public static let iris: [Double] = [9400, 2200]
    public static let fin = 11650.0

    /// Le voile est retiré un peu après la fin (le site : `setTimeout(retirer, T.fin + 60)`).
    public static let retire = fin + 60
    /// La version calme (mouvement réduit) : le logo, la phrase, un fondu d'une seconde.
    public static let calme = 1000.0
    /// « Passer » : le voile s'efface en 0,2 s.
    public static let passe = 200.0
    public static let entreeSon: [Double] = [400, 600]
    public static let entreePasser: [Double] = [1200, 600]

    /// Le son : chaque battement enregistré part 80 ms avant son instant visuel, avec son gain (le « plan » du site). La piste de l'appli est rendue
    /// d'avance par la chaîne du site (outils/intro/rendre-le-son.mjs, côté Android) : ce plan sert aux tests.
    public static let planDuSon: [(Double, Double)] = [
        (800, 0.6), (1700, 0.7), (2700, 0.85), (3750, 1), (4800, 1.1), (5800, 1), (6800, 1), (7800, 1), (8800, 1), (9800, 0.8), (10800, 0.65),
    ]
}

/// Le logo (components/marque/dessin-du-logo.ts) : sa boîte, et le petit cœur centré sur le fût du i.
public enum LogoFitra {
    public static let L = 3778.0
    public static let H = 1669.0
    public static let CX = 900.0
    public static let CY = 200.0
    public static let R = 200.0
}

public struct PointIntro: Equatable, Sendable {
    public let x: Double, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public struct EntreeIntro: Sendable {
    public let sommets: [PointIntro], pics: [Int], p: [Double], q: [Double], manquants: [Double]
}

public struct SortieIntro: Sendable {
    public let sommets: [PointIntro], p: [Double], q: [Double], pHaut: Double, qHaut: Double
}

/// Le tracé de l'électrocardiogramme : la traduction FIDÈLE des fonctions du site (battement, parcours, temps, entree, progres, sortie), dans les
/// unités du logo (3778 × 1669). `s` : la taille d'une unité du logo à l'écran, en points. Les seuils (40, 45, 150) sont ceux du site.
public enum GeometrieIntro {
    public static let saut = 0.18
    public static let Y = 1690.0

    private static func battement(_ v: inout [PointIntro], _ xR: Double, _ hauteur: Double, _ complet: Bool, _ larg: Double) -> Int {
        let x0 = xR - 420 * larg
        v += [PointIntro(x0, Y), PointIntro(x0 + 110 * larg, Y - 90), PointIntro(x0 + 220 * larg, Y), PointIntro(x0 + 330 * larg, Y), PointIntro(x0 + 370 * larg, Y + 70)]
        let iR = v.count
        v.append(PointIntro(xR, Y - hauteur))
        if complet {
            v += [PointIntro(xR + 80 * larg, Y + 160), PointIntro(xR + 150 * larg, Y), PointIntro(xR + 280 * larg, Y), PointIntro(xR + 380 * larg, Y - 190), PointIntro(xR + 520 * larg, Y)]
        }
        return iR
    }

    private struct Parcours { let p: [Double], w: [Double], long: Double }

    private static func parcours(_ v: [PointIntro]) -> Parcours {
        var long = 0.0, poids = 0.0
        var cl = [Double](repeating: 0, count: v.count), cp = [Double](repeating: 0, count: v.count)
        for i in 1..<v.count {
            let dx = v[i].x - v[i - 1].x, dy = v[i].y - v[i - 1].y
            long += (dx * dx + dy * dy).squareRoot()
            poids += abs(dx) + saut * abs(dy)
            cl[i] = long
            cp[i] = poids
        }
        return Parcours(p: cl.map { $0 / long }, w: cp, long: long)
    }

    private static func temps(_ pc: Parcours, _ n: Int, _ ancres: [(Int, Double)]) -> [Double] {
        var q = [Double](repeating: 0, count: n)
        for k in 0..<(ancres.count - 1) {
            let (ia, ta) = ancres[k], (ib, tb) = ancres[k + 1]
            for i in ia..<ib { q[i] = ta + (pc.w[i] - pc.w[ia]) / (pc.w[ib] - pc.w[ia]) * (tb - ta) }
        }
        let (il, tl) = ancres[ancres.count - 1]
        q[il] = tl
        return q
    }

    public static func entree(_ xs: Double, _ s: Double) -> EntreeIntro {
        let pad = 120.0
        var nb = 4, larg = 1.0, ecart = 0.0, x1 = 0.0
        while nb >= 2 {
            larg = 1
            for _ in 0..<4 {
                x1 = xs + pad + 420 * larg
                ecart = (900 - x1) / Double(nb - 1)
                larg = min(1, 0.55 * ecart / 940)
            }
            x1 = xs + pad + 420 * larg
            ecart = (900 - x1) / Double(nb - 1)
            if ecart * s >= 40 { break }
            nb -= 1
        }
        if nb < 2 { nb = 2 }
        let avant = nb - 1
        var v = [PointIntro(xs, Y)]
        var pics: [Int] = []
        let amp = Array([380.0, 640.0, 1000.0][(3 - avant)...])
        let cibles = Array(PartitionIntro.cibles[(3 - avant)...])
        for k in 0..<avant { pics.append(battement(&v, x1 + Double(k) * ecart, amp[k], true, larg)) }
        pics.append(battement(&v, 900, Y - LogoFitra.CY, false, larg))
        let pc = parcours(v)
        var ancres: [(Int, Double)] = [(0, 0)]
        for (k, iv) in pics.enumerated() { ancres.append((iv, k < avant ? cibles[k] : 1)) }
        return EntreeIntro(sommets: v, pics: pics, p: pc.p, q: temps(pc, v.count, ancres), manquants: Array(PartitionIntro.cibles[0..<(3 - avant)]))
    }

    /// La courbe de sortie, résolue par dichotomie comme sur le site (30 pas).
    public static func progres(_ tau: Double) -> Double {
        let x1 = 0.35, y1 = 0.0, x2 = 0.7, y2 = 0.8
        func bez(_ a: Double, _ b: Double, _ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t }
        var lo = 0.0, hi = 1.0
        for _ in 0..<30 {
            let m = (lo + hi) / 2
            if bez(x1, x2, m) < tau { lo = m } else { hi = m }
        }
        return bez(y1, y2, (lo + hi) / 2)
    }

    public static func sortie(_ xBord: Double, _ s: Double) -> SortieIntro {
        let L = LogoFitra.L, CY = LogoFitra.CY
        let xe = xBord + 500
        let libre = xBord - 150 - (L + 700)
        let m = libre * s >= 150 ? 2 : libre * s >= 45 ? 1 : 0
        var larg = 1.0
        var v = [PointIntro(900, CY), PointIntro(900, Y), PointIntro(930, Y + 150), PointIntro(990, Y)]
        var pics: [Int] = []
        if m == 2 {
            for _ in 0..<4 { larg = min(1, 0.55 * ((xBord - 150 - 520 * larg) - (L + 700 + 420 * larg)) / 940) }
            pics.append(battement(&v, L + 700 + 420 * larg, 760, true, larg))
            pics.append(battement(&v, xBord - 150 - 520 * larg, 520, true, larg))
        } else if m == 1 {
            larg = min(1, 0.9 * libre / 940)
            pics.append(battement(&v, L + 700 + (libre - 940 * larg) / 2 + 420 * larg, 760, true, larg))
        }
        v.append(PointIntro(xe, Y))
        let pc = parcours(v)
        var ancres: [(Int, Double)] = [(0, 0)]
        for (k, iv) in pics.enumerated() { ancres.append((iv, (PartitionIntro.coeurs[4 + k] - PartitionIntro.sortie[0]) / PartitionIntro.sortie[1])) }
        ancres.append((v.count - 1, 1))
        let q = temps(pc, v.count, ancres).map(progres)
        let haut = (564 - CY) / (Y - CY)
        let qHaut = progres(ancres[1].1 * (haut * (pc.w[1] - pc.w[0])) / (pc.w[ancres[1].0] - pc.w[0]))
        return SortieIntro(sommets: v, p: pc.p, q: q, pHaut: (564 - CY) / pc.long, qHaut: qHaut)
    }
}
