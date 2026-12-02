import Foundation

/// Code court d'association (contrat du compte §4) : 8 caractères, alphabet de Crockford
/// (32 symboles, sans I, L, O, U), valable 10 minutes, 10 essais (limites tenues par le serveur).
public enum CodeCourt {
    public static let alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
    public static let longueur = 8
    public static let validiteSecondes = 600
    public static let essaisMax = 10

    private static let symboles = Array(alphabet)

    /// 32 symboles = 5 bits exactement : aucun biais de modulo.
    public static func generer() -> String {
        var hasard = SystemRandomNumberGenerator()
        return String((0..<longueur).map { _ in symboles[Int(hasard.next() & 31)] })
    }

    /// Majuscules ; espaces, tabulations et tirets ignorés ; O devient 0 ; I et L deviennent 1.
    /// Nil si le résultat n'a pas 8 symboles de l'alphabet.
    public static func normaliser(_ saisie: String) -> String? {
        var sortie = ""
        for lettre in saisie.uppercased().unicodeScalars {
            switch lettre {
            case " ", "-", "\t": continue
            case "O": sortie.append("0")
            case "I", "L": sortie.append("1")
            default: sortie.unicodeScalars.append(lettre)
            }
        }
        guard sortie.unicodeScalars.count == longueur, sortie.allSatisfy({ alphabet.contains($0) }) else { return nil }
        return sortie
    }

    /// « ABCD-EFGH », pour l'affichage en grand.
    public static func afficher(_ code: String) -> String {
        String(code.prefix(4)) + "-" + String(code.dropFirst(4))
    }
}
