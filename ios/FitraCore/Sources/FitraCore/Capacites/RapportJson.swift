import Foundation

/// Écriture JSON de `capacites.json`, octet pour octet comme le Kotlin (mêmes clés, même mise en page).
/// Le rapport reste local : il n'est jamais envoyé tel quel.
public enum RapportJson {
    public static func echapper(_ s: String) -> String {
        var sortie = "\""
        for lettre in s.unicodeScalars {
            switch lettre {
            case "\"": sortie += "\\\""
            case "\\": sortie += "\\\\"
            case "\n": sortie += "\\n"
            default:
                if lettre.value < 0x20 { sortie += String(format: "\\u%04x", lettre.value) } else { sortie.unicodeScalars.append(lettre) }
            }
        }
        return sortie + "\""
    }

    private static func nul(_ s: String?) -> String { s.map(echapper) ?? "null" }

    public static func ecrire(_ r: Rapport) -> String {
        var s = "{\n"
        s += "  \"profil\": \(echapper(r.profil)),\n"
        s += "  \"support\": \(echapper(r.support.rawValue)),\n"
        s += "  \"mise_en_page\": \(echapper(r.miseEnPage.rawValue)),\n"
        s += "  \"notifications\": \(echapper(r.notifications.rawValue)),\n"
        s += "  \"notifications_action\": \(echapper(r.notificationsAction.rawValue)),\n"
        s += "  \"lien_montre\": \(echapper(r.lienMontre.rawValue)),\n"
        s += "  \"avertissements\": [\(r.avertissements.map(echapper).joined(separator: ", "))],\n"
        s += "  \"capteurs\": [\n"
        s += r.lignes.map { l in
            "    {\"capteur\": \(echapper(l.capteur.rawValue)), \"action\": \(echapper(l.action.rawValue)), "
                + "\"source\": \(echapper(l.source.rawValue)), \"autorisation\": \(nul(l.autorisation?.rawValue)), "
                + "\"permission\": \(nul(l.permission)), \"raison\": \(nul(l.raison)), \"active_par_defaut\": \(l.activeParDefaut)}"
        }.joined(separator: ",\n")
        s += "\n  ]\n}\n"
        return s
    }
}
