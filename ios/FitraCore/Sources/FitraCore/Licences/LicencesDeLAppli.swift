import Foundation

/// Les licences que l'appli montre (comme l'appli Android) : la Licence Fitra (1.3) EN TÊTE, puis les licences tierces du pont Fitramobile (r2, les
/// mêmes octets pour la 1.0.3 et la 1.0.4), chacune ENTIÈRE, en texte brut. La Licence Fitra est le LICENSE de la RACINE du dépôt, copié dans l'appli par la
/// construction (aucune copie dans les sources) ; les deux fichiers sont figés par empreinte (LicencesEmbarqueesTests). La règle est pure : l'écran
/// ne fait que lui donner de quoi lire et afficher ses morceaux.
public enum LicencesDeLAppli {
    /// Les fichiers embarqués, dans l'ordre de l'écran : le nom (sans extension) puis l'extension.
    public static let fichiers: [(nom: String, extension: String)] = [("LICENSE", ""), ("licences-tierces-fitramobile-1.0.4", "txt")]
    /// Entre les deux textes : une ligne vide, rien d'autre.
    public static let separateur = "\n\n"
    /// Un morceau d'écran : assez court pour qu'une liste paresseuse ne dessine que ce qui se voit.
    public static let lignesParMorceau = 120

    /// Le texte entier ; `lire` donne les octets d'un fichier par son nom complet (« LICENSE », « licences-tierces-fitramobile-1.0.4.txt »). Un fichier absent ou qui n'est pas de
    /// l'UTF-8 donne `nil` : jamais une licence tronquée ou abîmée.
    public static func texte(lire: (String) -> Data?) -> String? {
        var textes: [String] = []
        for f in fichiers {
            guard let o = lire(f.extension.isEmpty ? f.nom : "\(f.nom).\(f.extension)"), let t = String(data: o, encoding: .utf8) else { return nil }
            textes.append(t)
        }
        return textes.joined(separator: separateur)
    }

    /// Le texte coupé en morceaux de `lignesParMorceau` lignes ; `morceaux.joined(separator: "\n")` redonne le texte exact.
    public static func morceaux(_ texte: String) -> [String] {
        let lignes = texte.split(separator: "\n", omittingEmptySubsequences: false)
        return stride(from: 0, to: lignes.count, by: lignesParMorceau).map { i in
            lignes[i..<min(i + lignesParMorceau, lignes.count)].joined(separator: "\n")
        }
    }
}
