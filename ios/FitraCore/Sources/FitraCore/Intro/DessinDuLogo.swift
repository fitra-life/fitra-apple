import Foundation

/// Les lettres du logo « fitra », EXACTEMENT celles du site (components/marque/dessin-du-logo.ts, LETTRES, commit fe300d9) : Schibsted Grotesk 600
/// (licence OFL), contours figés. Un test compare ce texte, caractère pour caractère, à celui des vecteurs calculés sur le site.
public enum DessinDuLogo {
    public static let lettres =
        "M150 1644V390Q150 260 213.5 202Q277 144 422 144H606V332H451Q421 332 409.5 344.5Q398 357 398 388V1644Z" +
        "M0 752V564H615V752Z" +
        "M777 1644V564H1024V1644Z" +
        "M1552 1644Q1454 1644 1396 1591.5Q1338 1539 1338 1447V752H1176V564H1338V347L1585 289V564H1791V752H1585V1400" +
        "Q1585 1434 1594.5 1445Q1604 1456 1635 1456H1800V1644Z" +
        "M1952 1644V564H2189V802L2180 772Q2230 655 2324 597Q2418 539 2524 539Q2554 539 2584.5 544Q2615 549 2643 561" +
        "L2621 778Q2560 760 2502 760Q2459 760 2406.5 775.5Q2354 791 2307 833Q2260 875 2229.5 953.5Q2199 1032 2199 1157V1644Z" +
        "M3099 1669Q2994 1669 2910 1631Q2826 1593 2777 1520.5Q2728 1448 2728 1347Q2728 1238 2791.5 1156.5Q2855 1075 2979.5 1030" +
        "Q3104 985 3288 985H3450L3432 1009V948Q3432 832 3388 773Q3344 714 3242 714Q3145 714 3093 765Q3041 816 3033 906L2774 857" +
        "Q2787 768 2846.5 696Q2906 624 3009 581Q3112 538 3257 538Q3395 538 3488 585Q3581 632 3627.5 730.5Q3674 829 3674 985V1400" +
        "Q3674 1434 3683.5 1445Q3693 1456 3724 1456H3778V1644H3649Q3551 1644 3496 1591.5Q3441 1539 3441 1447V1386L3483 1398" +
        "Q3469 1441 3442 1488Q3415 1535 3370 1576Q3325 1617 3258.5 1643Q3192 1669 3099 1669Z" +
        "M3167 1490Q3242 1490 3302.5 1454.5Q3363 1419 3398.5 1345.5Q3434 1272 3434 1160V1142H3292Q3175 1142 3109 1172.5" +
        "Q3043 1203 3016 1247.5Q2989 1292 2989 1336Q2989 1374 3006.5 1409.5Q3024 1445 3063 1467.5Q3102 1490 3167 1490Z"

    /// Les groupes de lettres du site : le texte coupé avant chaque « M » ; f = 0 et 1, i = 2, t = 3, r = 4, a = 5 et 6.
    public static let groupes: [(Character, [Int])] = [("f", [0, 1]), ("i", [2]), ("t", [3]), ("r", [4]), ("a", [5, 6])]

    public enum Commande: Equatable, Sendable {
        case aller(Double, Double), ligne(Double, Double), quad(Double, Double, Double, Double), fermer
    }

    public struct Forme: Sendable {
        public let commandes: [Commande]
        public let gauche: Double, haut: Double, droite: Double, bas: Double
    }

    public enum Erreur: Error, Equatable { case commandeInconnue(Character) }

    public static func sousChemins(_ d: String = lettres) -> [String] {
        var morceaux: [String] = []
        var courant = ""
        for c in d {
            if c == "M" && !courant.isEmpty { morceaux.append(courant); courant = "" }
            courant.append(c)
        }
        if !courant.isEmpty { morceaux.append(courant) }
        return morceaux
    }

    /// Lit un chemin SVG ABSOLU fait de M, L, H, V, Q et Z (ceux du logo). Toute autre commande est refusée.
    public static func lire(_ d: String) throws -> [Commande] {
        var jetons: [String] = []
        var nombre = ""
        func pousser() { if !nombre.isEmpty { jetons.append(nombre); nombre = "" } }
        for c in d {
            if c.isLetter { pousser(); jetons.append(String(c)) }
            else if c == " " || c == "," { pousser() }
            else if c == "-" { pousser(); nombre.append(c) }
            else { nombre.append(c) }
        }
        pousser()
        var sortie: [Commande] = []
        var i = 0, x = 0.0, y = 0.0
        var cmd: Character = " "
        func n() -> Double { defer { i += 1 }; return Double(jetons[i]) ?? .nan }
        while i < jetons.count {
            if let c = jetons[i].first, c.isLetter {
                cmd = c; i += 1
                if cmd == "Z" { sortie.append(.fermer); continue }
            }
            switch cmd {
            case "M": x = n(); y = n(); sortie.append(.aller(x, y)); cmd = "L"
            case "L": x = n(); y = n(); sortie.append(.ligne(x, y))
            case "H": x = n(); sortie.append(.ligne(x, y))
            case "V": y = n(); sortie.append(.ligne(x, y))
            case "Q": let cx = n(), cy = n(); x = n(); y = n(); sortie.append(.quad(cx, cy, x, y))
            default: throw Erreur.commandeInconnue(cmd)
            }
        }
        return sortie
    }

    /// Les cinq lettres, chacune avec sa boîte (sommets et points de contrôle ; ces contours ont leurs extrêmes sur des sommets).
    public static func formes() -> [(Character, Forme)] {
        let sc = sousChemins()
        return groupes.map { nom, indices in
            let c = indices.flatMap { (try? lire(sc[$0])) ?? [] }
            var xs: [Double] = [], ys: [Double] = []
            for k in c {
                switch k {
                case let .aller(x, y), let .ligne(x, y): xs.append(x); ys.append(y)
                case let .quad(cx, cy, x, y): xs += [cx, x]; ys += [cy, y]
                case .fermer: break
                }
            }
            return (nom, Forme(commandes: c, gauche: xs.min() ?? 0, haut: ys.min() ?? 0, droite: xs.max() ?? 0, bas: ys.max() ?? 0))
        }
    }
}
