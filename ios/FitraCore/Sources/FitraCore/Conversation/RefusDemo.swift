import Foundation

/// Ce que le refus de la démonstration repère dans un texte (et seulement ça).
public enum MotifRefus: String, Sendable, Equatable, CaseIterable, Comparable {
    case adresseEmail, numero, iban, position
    public static func < (a: MotifRefus, b: MotifRefus) -> Bool { a.rawValue < b.rawValue }
}

/// LE REFUS DE LA DÉMONSTRATION. Ce N'EST PAS le filtre d'identité du contrat (qui MASQUE avec des alias et remet la réponse en clair) : c'est un
/// garde-fou TEMPORAIRE, plus strict et plus simple, qui REFUSE d'envoyer un texte où il croit voir une adresse e-mail, un numéro, un IBAN ou une position.
/// Il ne sert que la conversation de démonstration (contrat-coeur.md §2 ; contrat-ia-demo.md §1) et prend fin avec le port fidèle du filtre.
/// Il lit TOUS les textes de la demande (la démo renvoie l'historique), dans les deux rôles. Il se trompe plutôt du côté du refus.
///
/// - e-mail : un « @ » (ou sa forme pleine chasse) n'importe où ;
/// - numéro : 7 chiffres de suite ou plus, une fois retirés les espaces, points, tirets, barres et parenthèses ;
/// - IBAN : pays + 2 chiffres + autant de signes que son pays en compte (un espace ou un tiret au plus entre deux signes) ;
/// - position : deux nombres à décimales (latitude puis longitude), une latitude ou une longitude nommée, des degrés avec minutes ou un point cardinal.
public enum RefusDemo {
    /// Les motifs trouvés dans un texte (vide : rien à refuser).
    public static func motifs(dans texte: String) -> Set<MotifRefus> {
        var m: Set<MotifRefus> = []
        let s = Array(texte.unicodeScalars)
        if contientUneArobase(s) { m.insert(.adresseEmail) }
        if contientUnNumero(s) { m.insert(.numero) }
        if contientUnIban(s) { m.insert(.iban) }
        if contientUnePosition(s) { m.insert(.position) }
        return m
    }

    /// Les motifs trouvés dans TOUS les textes d'une demande.
    public static func motifs(dans demande: DemandeConversation) -> Set<MotifRefus> {
        demande.messages.reduce(into: Set<MotifRefus>()) { $0.formUnion(motifs(dans: $1.texte)) }
    }

    // MARK: - e-mail

    static func contientUneArobase(_ s: [Unicode.Scalar]) -> Bool {
        s.contains { $0 == "@" || $0 == "\u{FF20}" || $0 == "\u{FE6B}" }
    }

    // MARK: - numéro

    /// Ce qu'on retire avant de compter les chiffres : les blancs de toute sorte, les points, les tirets de toute sorte, les barres, les parenthèses.
    private static let separateurs: Set<Unicode.Scalar> = [".", "-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}", "/", "\\", "(", ")"]

    static func estChiffre(_ c: Unicode.Scalar) -> Bool { c.properties.numericType == .decimal }

    static func contientUnNumero(_ texte: [Unicode.Scalar]) -> Bool {
        var suite = 0
        for c in retirerLesDates(texte) {
            if c.properties.isWhitespace || separateurs.contains(c) { continue }
            if estChiffre(c) { suite += 1; if suite >= 7 { return true } } else { suite = 0 }
        }
        return false
    }

    // MARK: - les dates

    /// Une date VALIDE n'est pas un numéro (« rappelle-moi le <date> » ne doit pas être refusé) : elle est retirée AVANT de compter les chiffres, et
    /// remplacée par un signe qui coupe la suite de chiffres (deux séries qui l'entourent ne se recollent pas). Formes : jj/mm/aaaa, jj.mm.aaaa, jj-mm-aaaa
    /// (le MÊME séparateur deux fois) et aaaa-mm-jj ; jour de 1 à 31, mois de 1 à 12, année de 4 chiffres. Rien d'autre n'est exclu : une date impossible
    /// (« 12/34/5678 ») reste des chiffres comme les autres.
    static func retirerLesDates(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var sortie: [Unicode.Scalar] = []
        var i = 0
        while i < s.count {
            if let fin = finDeDate(s, depuis: i) { sortie.append("#"); i = fin } else { sortie.append(s[i]); i += 1 }
        }
        return sortie
    }

    /// Les chiffres ASCII qui commencent à `i` (au plus 5 sont lus : un nombre plus long qu'une année n'est pas une date) : valeur et longueur.
    private static func nombre(_ s: [Unicode.Scalar], _ i: Int) -> (valeur: Int, longueur: Int)? {
        var j = i
        var v = 0
        while j < s.count, estChiffreAscii(s[j]), j - i < 5 { v = v * 10 + Int(s[j].value - 48); j += 1 }
        return j > i ? (v, j - i) : nil
    }

    private static func dateValide(jour: Int, mois: Int) -> Bool { jour >= 1 && jour <= 31 && mois >= 1 && mois <= 12 }

    /// L'indice qui suit la date qui commence à `i`, ou nil si aucune date ne commence là.
    private static func finDeDate(_ s: [Unicode.Scalar], depuis i: Int) -> Int? {
        guard estChiffreAscii(s[i]), i == 0 || !estChiffreAscii(s[i - 1]), let a = nombre(s, i) else { return nil }
        let apresA = i + a.longueur
        guard apresA < s.count else { return nil }
        let sep = s[apresA]
        if a.longueur == 4 {                                     // aaaa-mm-jj
            guard sep == "-", let m = nombre(s, apresA + 1), m.longueur <= 2 else { return nil }
            let apresM = apresA + 1 + m.longueur
            guard apresM < s.count, s[apresM] == "-", let j = nombre(s, apresM + 1), j.longueur <= 2, dateValide(jour: j.valeur, mois: m.valeur) else { return nil }
            return apresM + 1 + j.longueur
        }
        guard a.longueur <= 2, sep == "/" || sep == "." || sep == "-", let m = nombre(s, apresA + 1), m.longueur <= 2 else { return nil }
        let apresM = apresA + 1 + m.longueur
        guard apresM < s.count, s[apresM] == sep, let an = nombre(s, apresM + 1), an.longueur == 4, dateValide(jour: a.valeur, mois: m.valeur) else { return nil }
        return apresM + 1 + an.longueur
    }

    // MARK: - IBAN

    /// La longueur officielle d'un IBAN par pays (ISO 13616, plus MA, DZ et TN) : un pays hors de cette table n'est pas lu.
    static let longueursIban: [String: Int] = {
        var t: [String: Int] = [:]
        for x in ("AD:24 AE:23 AL:28 AT:20 AZ:28 BA:20 BE:16 BG:22 BH:22 BR:29 BY:28 CH:21 CR:22 CY:28 CZ:24 DE:22 DK:18 DO:28 DZ:26 EE:20 EG:29 ES:24 FI:18 "
                + "FO:18 FR:27 GB:22 GE:22 GI:23 GL:18 GR:27 GT:28 HR:21 HU:28 IE:22 IL:23 IQ:23 IS:26 IT:27 JO:30 KW:30 KZ:20 LB:28 LC:32 LI:21 LT:20 LU:20 "
                + "LV:21 MA:28 MC:27 MD:24 ME:22 MK:19 MR:27 MT:31 MU:30 NL:18 NO:15 PK:24 PL:28 PS:29 PT:25 QA:29 RO:24 RS:22 SA:24 SC:31 SE:24 SI:19 SK:24 "
                + "SM:27 ST:25 SV:28 TL:23 TN:24 TR:26 UA:29 VA:22 VG:24 XK:20").split(separator: " ") {
            let p = x.split(separator: ":")
            t[String(p[0])] = Int(p[1])
        }
        return t
    }()

    private static func estLettreAscii(_ c: Unicode.Scalar) -> Bool { (c.value >= 65 && c.value <= 90) || (c.value >= 97 && c.value <= 122) }
    private static func estChiffreAscii(_ c: Unicode.Scalar) -> Bool { c.value >= 48 && c.value <= 57 }
    private static func estAlnumAscii(_ c: Unicode.Scalar) -> Bool { estLettreAscii(c) || estChiffreAscii(c) }

    static func contientUnIban(_ s: [Unicode.Scalar]) -> Bool {
        let n = s.count
        var i = 0
        while i + 3 < n {
            // début de mot : « pays + 2 chiffres »
            if estLettreAscii(s[i]), estLettreAscii(s[i + 1]), estChiffreAscii(s[i + 2]), estChiffreAscii(s[i + 3]), i == 0 || !estAlnumAscii(s[i - 1]) {
                let pays = String(String.UnicodeScalarView([s[i], s[i + 1]])).uppercased()
                if let longueur = longueursIban[pays] {
                    var vus = 4
                    var j = i + 4
                    while vus < longueur {
                        var k = j
                        if k < n, s[k] == " " || s[k] == "-" { k += 1 }       // un espace ou un tiret au plus entre deux signes
                        guard k < n, estAlnumAscii(s[k]) else { break }
                        j = k + 1; vus += 1
                    }
                    if vus >= longueur { return true }
                }
            }
            i += 1
        }
        return false
    }

    // MARK: - position

    private struct Decimal { var debut: Int; var fin: Int; var valeur: Double }

    /// Les nombres à décimales de la forme `-?\d{1,3}[.,]\d{3,}` (au moins trois décimales), comme une latitude ou une longitude.
    private static func decimaux(_ s: [Unicode.Scalar]) -> [Decimal] {
        var r: [Decimal] = []
        let n = s.count
        var i = 0
        while i < n {
            // un nombre commence à un chiffre qui ne suit ni un chiffre, ni un point, ni une virgule (on ne reprend pas un nombre en route)
            guard estChiffreAscii(s[i]), i == 0 || !(estChiffreAscii(s[i - 1]) || s[i - 1] == "." || s[i - 1] == ",") else { i += 1; continue }
            var j = i
            while j < n, estChiffreAscii(s[j]) { j += 1 }
            let entiers = j - i
            guard entiers <= 3, j < n, s[j] == "." || s[j] == "," else { i = max(j, i + 1); continue }
            var k = j + 1
            while k < n, estChiffreAscii(s[k]) { k += 1 }
            guard k - (j + 1) >= 3 else { i = k; continue }
            // une suite « 1.2.3456 » (version, date) n'est pas une coordonnée
            if k + 1 < n, s[k] == ".", estChiffreAscii(s[k + 1]) { i = k + 1; continue }
            let neg = i > 0 && s[i - 1] == "-"
            let texte = String(String.UnicodeScalarView(s[i..<k])).replacingOccurrences(of: ",", with: ".")
            if let v = Double(texte) { r.append(Decimal(debut: neg ? i - 1 : i, fin: k, valeur: neg ? -v : v)) }
            i = k
        }
        return r
    }

    private static let nomsDeCoordonnees: Set<String> = ["lat", "latitude", "lon", "lng", "long", "longitude"]

    /// Un nom de coordonnée juste avant le nombre (« lat: », « "lng" = »), les guillemets et les blancs passés.
    private static func nommee(_ s: [Unicode.Scalar], avant debut: Int) -> Bool {
        var i = debut - 1
        func passer(_ ok: (Unicode.Scalar) -> Bool) { while i >= 0, ok(s[i]) { i -= 1 } }
        passer { $0.properties.isWhitespace || $0 == "\"" || $0 == "'" }
        guard i >= 0, s[i] == ":" || s[i] == "=" else { return false }
        i -= 1
        passer { $0.properties.isWhitespace || $0 == "\"" || $0 == "'" }
        var mot = ""
        while i >= 0, estLettreAscii(s[i]) { mot = String(Character(s[i])) + mot; i -= 1 }
        return nomsDeCoordonnees.contains(mot.lowercased())
    }

    static func contientUnePosition(_ s: [Unicode.Scalar]) -> Bool {
        let d = decimaux(s)
        // une latitude ou une longitude NOMMÉE
        for x in d where nommee(s, avant: x.debut) { return true }
        // deux nombres à décimales qui se suivent (un blanc, une virgule, un point-virgule, un degré entre eux)
        let entre: Set<Unicode.Scalar> = [",", ";", "°", "/"]
        if d.count >= 2 {
            for i in 0..<(d.count - 1) {
                let a = d[i], b = d[i + 1]
                guard abs(a.valeur) <= 90, abs(b.valeur) <= 180, b.debut - a.fin <= 5 else { continue }
                if s[a.fin..<b.debut].allSatisfy({ $0.properties.isWhitespace || entre.contains($0) }) { return true }
            }
        }
        return contientDesDegres(s)
    }

    /// Des degrés : `46°12'15"`, `46° 12′`, `46.21° N`, `6°E`.
    private static func contientDesDegres(_ s: [Unicode.Scalar]) -> Bool {
        let n = s.count
        for i in 0..<n where s[i] == "°" {
            guard i > 0, estChiffreAscii(s[i - 1]) else { continue }
            var j = i + 1
            while j < n, s[j].properties.isWhitespace { j += 1 }
            guard j < n else { continue }
            if estChiffreAscii(s[j]) {                                        // des minutes : 12' ou 12′
                var k = j
                while k < n, estChiffreAscii(s[k]) { k += 1 }
                if k + 1 < n, s[k] == "." || s[k] == ",", estChiffreAscii(s[k + 1]) {           // des minutes décimales : 12.2'
                    k += 1
                    while k < n, estChiffreAscii(s[k]) { k += 1 }
                }
                if k < n, s[k] == "'" || s[k] == "\u{2032}" || s[k] == "\u{2019}" { return true }
            } else if "NSEWOnsewo".unicodeScalars.contains(s[j]) {            // un point cardinal seul : « 46.2° N »
                if j + 1 >= n || !estLettreAscii(s[j + 1]) { return true }
            }
        }
        return false
    }
}
