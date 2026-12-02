import Foundation

/// Le texte de la charte À L'ÉCRAN : un titre Markdown (`#` à `######`, puis une espace) devient du gras, sans les dièses ; le reste ne change
/// pas (le gras et l'italique des phrases sont rendus par l'écran). Ce n'est QUE l'affichage : l'empreinte reste celle des OCTETS du fichier
/// embarqué (`FormeCanonique.empreinte`), jamais celle de ce texte (capture 08 : « # La charte de Fitra » en Markdown brut).
public enum TexteDeLaCharte {
    public static func pourLEcran(_ texte: String) -> String {
        texte.split(separator: "\n", omittingEmptySubsequences: false).map { ligne -> String in
            let dieses = ligne.prefix { $0 == "#" }.count
            guard (1...6).contains(dieses), ligne.dropFirst(dieses).first == " " else { return String(ligne) }
            let titre = ligne.dropFirst(dieses).trimmingCharacters(in: .whitespaces)
            return titre.isEmpty ? "" : "**\(titre)**"
        }.joined(separator: "\n")
    }
}
