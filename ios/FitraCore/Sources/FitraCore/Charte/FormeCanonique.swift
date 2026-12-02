import Foundation

/// Les défauts qui empêchent un fichier de charte d'être LA source qui fait foi (point 19 du contrat des applis).
public enum DefautCharte: Equatable, Sendable {
    case vide
    case pasUtf8
    /// Un marqueur d'ordre des octets au début (BOM).
    case bom
    /// Des retours chariot (CRLF ou CR) : seul le LF est permis.
    case retourChariot
    /// Pas en forme NFC (des lettres accentuées en deux morceaux, par exemple).
    case pasNfc
    case pasDeLfFinal
    /// Plus d'un LF à la fin.
    case plusieursLfFinaux
}

/// La forme canonique d'un fichier de charte, et son empreinte. La source de la charte est UN fichier par langue,
/// `charte-<version>.<langue>.md`, en UTF-8 sans BOM, normalisé NFC, fins de ligne LF, UN SEUL LF final. L'empreinte envoyée au serveur est
/// le SHA-256 en hexadécimal minuscule des octets EXACTS de ce fichier, jamais d'un texte rendu ni retouché.
public enum FormeCanonique {
    public static func defauts(_ octets: Data) -> [DefautCharte] {
        guard !octets.isEmpty else { return [.vide] }
        var defauts: [DefautCharte] = []
        if octets.starts(with: [0xEF, 0xBB, 0xBF]) { defauts.append(.bom) }
        guard let texte = String(data: octets, encoding: .utf8) else { return defauts + [.pasUtf8] }
        if octets.contains(0x0D) { defauts.append(.retourChariot) }
        // `String ==` tient pour égales deux formes canoniquement équivalentes : on compare les OCTETS.
        if Data(texte.precomposedStringWithCanonicalMapping.utf8) != octets && !defauts.contains(.bom) { defauts.append(.pasNfc) }
        if octets.last != 0x0A {
            defauts.append(.pasDeLfFinal)
        } else if octets.count >= 2 && octets[octets.count - 2] == 0x0A {
            defauts.append(.plusieursLfFinaux)
        }
        return defauts
    }

    public static func estCanonique(_ octets: Data) -> Bool { defauts(octets).isEmpty }

    /// SHA-256 en hexadécimal minuscule des octets, tels quels.
    public static func empreinte(_ octets: Data) -> String { Encodage.sha256hex(octets) }
}
