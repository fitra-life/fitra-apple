// Compilé SEULEMENT dans la variante Développeur (condition DEVELOPPEUR de l'appli) et dans les tests du paquet (SWIFT_PACKAGE) : jamais dans l'App Store
// (consigne du propriétaire : aucune voix en ligne à clé, aucun champ de clé, aucun guide vers une page de clés).
#if DEVELOPPEUR || SWIFT_PACKAGE
import Foundation
import FitraCore

/// Les demandes faites au fournisseur, fabriquées sans réseau (rejouées par les vecteurs). La clé ne va QUE dans l'en-tête du fournisseur : jamais dans le chemin,
/// jamais dans le corps. Un identifiant de voix qui ne ressemble pas à ceux du fournisseur est refusé AVANT toute demande.
public enum RequetesVoix {
    static func idElevenLabs(_ id: String) -> Bool {
        let u = Array(id.utf8)
        return (1...64).contains(u.count) && u.allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }
    }

    /// Azure : « fr-FR-DeniseNeural » ; ni « : » (voix HD), ni apostrophe, ni rien qui sorte de l'attribut SSML (la même règle que Kotlin).
    static func idAzure(_ id: String) -> Bool {
        let u = Array(id.utf8)
        guard u.count <= 100, u.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || $0 == 0x2D }) else { return false }
        let parts = id.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        return (2...3).contains(parts[0].utf8.count) && parts[0].utf8.allSatisfy { (0x61...0x7A).contains($0) } && (2...8).contains(parts[1].utf8.count)
    }

    public static func idValable(_ f: Fournisseur, _ id: String) -> Bool {
        switch f {
        case .elevenlabs: idElevenLabs(id)
        case .azure: idAzure(id)
        case .google: f.voixDocumentees.contains(id)
        }
    }

    /// La lecture d'une page de la liste des voix ; nil si le fournisseur n'a qu'une liste documentée (aucun appel).
    public static func liste(_ f: Fournisseur, cle: String, page: String?) -> RequeteHttp? {
        switch f {
        case .elevenlabs:
            RequeteHttp(methode: "GET", chemin: "/v2/voices?page_size=100" + (page.map { "&next_page_token=" + encoder($0) } ?? ""),
                        enTetes: ["xi-api-key": cle, "Accept": "application/json"])
        case .azure:
            RequeteHttp(methode: "GET", chemin: "/cognitiveservices/voices/list", enTetes: ["Ocp-Apim-Subscription-Key": cle])
        case .google: nil
        }
    }

    /// La synthèse d'un texte, en flux, en PCM ; nil si la voix n'est pas une voix possible de ce fournisseur.
    public static func synthese(_ f: Fournisseur, cle: String, voix: String, texte: String, langue: String) -> RequeteHttp? {
        guard idValable(f, voix) else { return nil }
        switch f {
        case .elevenlabs:
            var corps: [(String, String)] = [("text", texte), ("model_id", f.modele)]
            if f.parle(langue) { corps.append(("language_code", Langues.premiere(langue))) }
            return RequeteHttp(methode: "POST", chemin: "/v1/text-to-speech/\(voix)/stream?output_format=\(f.format)",
                               enTetes: ["xi-api-key": cle, "Content-Type": "application/json"], corps: Data(JsonVoix.objet(corps).utf8))
        case .azure:
            return RequeteHttp(methode: "POST", chemin: "/cognitiveservices/v1",
                               enTetes: ["Ocp-Apim-Subscription-Key": cle, "Content-Type": "application/ssml+xml", "X-Microsoft-OutputFormat": f.format, "User-Agent": "Fitra"],
                               corps: Data(Ssml.parole(voix: voix, texte: texte).utf8))
        case .google:
            let corps = "{\"model\":" + JsonVoix.chaine(f.modele) + ",\"input\":[{\"type\":\"user_input\",\"content\":[{\"type\":\"text\",\"text\":" + JsonVoix.chaine(texte) + "}]}],"
                + "\"response_format\":{\"type\":\"audio\",\"mime_type\":" + JsonVoix.chaine(f.format) + ",\"sample_rate\":\(f.frequence)},"
                + "\"generation_config\":{\"speech_config\":[{\"voice\":" + JsonVoix.chaine(voix) + "}]}}"
            return RequeteHttp(methode: "POST", chemin: "/v1beta/interactions", enTetes: ["x-goog-api-key": cle, "Content-Type": "application/json"], corps: Data(corps.utf8))
        }
    }

    /// L'encodage d'une valeur de requête, octet par octet (UTF-8) : seuls A-Z a-z 0-9 - . _ ~ restent tels quels. Le même sur les deux plateformes.
    public static func encoder(_ s: String) -> String {
        let hex = Array("0123456789ABCDEF")
        var r = ""
        for c in s.utf8 {
            if (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c) || (0x30...0x39).contains(c) || c == 0x2D || c == 0x2E || c == 0x5F || c == 0x7E {
                r.append(Character(Unicode.Scalar(c)))
            } else { r.append("%"); r.append(hex[Int(c >> 4)]); r.append(hex[Int(c & 15)]) }
        }
        return r
    }
}

/// Le SSML d'Azure : la langue est celle de la VOIX (« fr-FR » de « fr-FR-DeniseNeural ») ; le texte est échappé (& < > ' "), et un caractère de contrôle
/// devient une espace (le même texte qu'en Kotlin).
enum Ssml {
    static func parole(voix: String, texte: String) -> String {
        let langue = voix.split(separator: "-", omittingEmptySubsequences: false).prefix(2).joined(separator: "-")
        return "<speak version='1.0' xml:lang='\(langue)'><voice name='\(voix)'>\(echapper(texte))</voice></speak>"
    }

    static func echapper(_ s: String) -> String {
        var r = ""
        for u in s.unicodeScalars {
            switch u {
            case "&": r += "&amp;"
            case "<": r += "&lt;"
            case ">": r += "&gt;"
            case "'": r += "&apos;"
            case "\"": r += "&quot;"
            case "\n", "\t", "\r": r.unicodeScalars.append(u)
            default: if u.value < 0x20 { r += " " } else { r.unicodeScalars.append(u) }
            }
        }
        return r
    }
}

/// L'écriture d'un objet JSON de chaînes, sans bibliothèque (le même texte qu'en Kotlin).
enum JsonVoix {
    static func chaine(_ s: String) -> String {
        var r = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": r += "\\\""
            case "\\": r += "\\\\"
            case "\n": r += "\\n"
            case "\r": r += "\\r"
            case "\t": r += "\\t"
            default:
                if u.value < 0x20 { r += String(format: "\\u%04x", u.value) } else { r.unicodeScalars.append(u) }
            }
        }
        return r + "\""
    }
    static func objet(_ m: [(String, String)]) -> String { "{" + m.map { chaine($0.0) + ":" + chaine($0.1) }.joined(separator: ",") + "}" }
}

/// Une voix d'un fournisseur. `langues` : les langues qu'elle DÉCLARE (vide : elle n'en déclare aucune).
public struct VoixEnLigne: Sendable, Equatable {
    public let fournisseur: Fournisseur
    public let id: String
    public let nom: String
    public let langues: [String]
    public init(fournisseur: Fournisseur, id: String, nom: String, langues: [String]) { self.fournisseur = fournisseur; self.id = id; self.nom = nom; self.langues = langues }
}

/// Une page de la liste ; `suivant` : de quoi demander la page d'après (nil : c'était la dernière).
public struct PageDeVoix: Sendable { public let voix: [VoixEnLigne]; public let suivant: String? }

public enum ListesVoix {
    /// Une page de `GET /v2/voices` d'ElevenLabs. Nil si la réponse n'est pas ce JSON. Mêmes règles qu'en Kotlin : identifiant sûr, sans doublon, nom absent = identifiant,
    /// nom raccourci, langues de `verified_languages` puis `labels.language`, réduites à leur première partie.
    public static func elevenLabs(_ texte: String) -> PageDeVoix? {
        guard let racine = (try? JSONSerialization.jsonObject(with: Data(texte.utf8))) as? [String: Any], let liste = racine["voices"] as? [Any] else { return nil }
        var vus = Set<String>()
        var voix: [VoixEnLigne] = []
        for element in liste {
            guard let m = element as? [String: Any], let id = m["voice_id"] as? String, RequetesVoix.idValable(.elevenlabs, id), vus.insert(id).inserted else { continue }
            let nom = (m["name"] as? String).map(nettoyer).flatMap { $0.isEmpty ? nil : $0 } ?? id
            var langues: [String] = []
            func ajouter(_ v: Any?) { if let s = v as? String { let p = Langues.premiere(s); if !p.isEmpty && !langues.contains(p) { langues.append(p) } } }
            for l in (m["verified_languages"] as? [Any]) ?? [] { ajouter((l as? [String: Any])?["language"]) }
            ajouter((m["labels"] as? [String: Any])?["language"])
            voix.append(VoixEnLigne(fournisseur: .elevenlabs, id: id, nom: nomCourt(nom), langues: langues))
        }
        let encore = (racine["has_more"] as? Bool) == true
        let suivant = encore ? (racine["next_page_token"] as? String).flatMap { $0.isEmpty ? nil : $0 } : nil
        return PageDeVoix(voix: voix, suivant: suivant)
    }

    /// La page de la liste, selon le fournisseur.
    public static func page(_ f: Fournisseur, _ texte: String) -> PageDeVoix? {
        switch f {
        case .elevenlabs: elevenLabs(texte)
        case .azure: azure(texte)
        case .google: nil
        }
    }

    /// Le son d'une réponse UNAIRE de Google (Gemini) : `steps[type=model_output].content[type=audio].data` (base64, le dernier) ; un WAV perd son en-tête.
    public static func sonGoogle(_ texte: String) -> Data? {
        guard let racine = (try? JSONSerialization.jsonObject(with: Data(texte.utf8))) as? [String: Any], let etapes = racine["steps"] as? [Any] else { return nil }
        var donnees: String?
        for e in etapes {
            guard let e = e as? [String: Any], e["type"] as? String == "model_output", let contenu = e["content"] as? [Any] else { continue }
            for c in contenu { if let m = c as? [String: Any], m["type"] as? String == "audio", let d = m["data"] as? String { donnees = d } }
        }
        guard let donnees, let o = Data(base64Encoded: donnees) else { return nil }
        return Wav.donnees(o)
    }

    /// La liste de `GET /cognitiveservices/voices/list` d'Azure (un tableau, sans pages) : les mêmes règles que Kotlin (ShortName sûr, DisplayName sinon
    /// l'identifiant, langues de Locale puis SecondaryLocaleList).
    public static func azure(_ texte: String) -> PageDeVoix? {
        guard let liste = (try? JSONSerialization.jsonObject(with: Data(texte.utf8))) as? [Any] else { return nil }
        var vus = Set<String>()
        var voix: [VoixEnLigne] = []
        for element in liste {
            guard let m = element as? [String: Any], let id = m["ShortName"] as? String, RequetesVoix.idValable(.azure, id), vus.insert(id).inserted else { continue }
            let nom = (m["DisplayName"] as? String).map(nettoyer).flatMap { $0.isEmpty ? nil : $0 } ?? id
            var langues: [String] = []
            func ajouter(_ v: Any?) { if let s = v as? String { let p = Langues.premiere(s); if !p.isEmpty && !langues.contains(p) { langues.append(p) } } }
            ajouter(m["Locale"])
            for l in (m["SecondaryLocaleList"] as? [Any]) ?? [] { ajouter(l) }
            voix.append(VoixEnLigne(fournisseur: .azure, id: id, nom: nomCourt(nom), langues: langues))
        }
        return PageDeVoix(voix: voix, suivant: nil)
    }

    /// La liste fixe et documentée d'un fournisseur sans liste par l'API, dans l'ordre de sa page. Aucun appel.
    public static func documentees(_ f: Fournisseur) -> [VoixEnLigne] {
        f.voixDocumentees.map { VoixEnLigne(fournisseur: f, id: $0, nom: $0.prefix(1).uppercased() + $0.dropFirst(), langues: []) }
    }

    /// Au plus `nomMax` unités UTF-16, jamais au milieu d'une paire de substitution, avec « … ».
    public static func nomCourt(_ s: String) -> String {
        let u = Array(s.utf16)
        guard u.count > ReglagesVoix.nomMax else { return s }
        var n = ReglagesVoix.nomMax - 1
        if UTF16.isLeadSurrogate(u[n - 1]) { n -= 1 }
        return Blancs.rognerFin(String(decoding: u[0..<n], as: UTF16.self)) + "…"
    }

    static func nettoyer(_ s: String) -> String {
        var r = ""
        for u in s.unicodeScalars { if u.value < 0x20 { r += " " } else { r.unicodeScalars.append(u) } }
        return Blancs.rogner(r)
    }
}

/// La liste gardée d'un fournisseur (la dernière bien lue), avec l'instant de sa lecture. Gardée au Trousseau (les noms des voix clonées sont à la personne).
public struct ListeGardee: Sendable, Equatable {
    public let lueLeMs: Int64
    public let voix: [VoixEnLigne]
    public init(lueLeMs: Int64, voix: [VoixEnLigne]) { self.lueLeMs = lueLeMs; self.voix = voix }

    public func enJson() -> String {
        "{\"lueLe\":\(lueLeMs),\"voix\":[" + voix.map { v in
            "{\"id\":\(JsonVoix.chaine(v.id)),\"nom\":\(JsonVoix.chaine(v.nom)),\"langues\":[" + v.langues.map(JsonVoix.chaine).joined(separator: ",") + "]}"
        }.joined(separator: ",") + "]}"
    }

    /// Nil si le texte est abîmé (la liste sera relue).
    public static func lire(_ f: Fournisseur, _ texte: String) -> ListeGardee? {
        guard let m = (try? JSONSerialization.jsonObject(with: Data(texte.utf8))) as? [String: Any], let lue = m["lueLe"] as? NSNumber,
              let brutes = m["voix"] as? [Any] else { return nil }
        var voix: [VoixEnLigne] = []
        for e in brutes {
            guard let v = e as? [String: Any], let id = v["id"] as? String, RequetesVoix.idValable(f, id), let nom = v["nom"] as? String,
                  let langues = v["langues"] as? [String] else { return nil }
            voix.append(VoixEnLigne(fournisseur: f, id: id, nom: nom, langues: langues))
        }
        return ListeGardee(lueLeMs: lue.int64Value, voix: voix)
    }
}

/// Un WAV (RIFF) : rend le morceau « data » ; ce qui n'est pas un WAV est rendu tel quel (du PCM brut). Nil si le WAV est abîmé.
enum Wav {
    static func donnees(_ d: Data) -> Data? {
        let o = [UInt8](d)
        func mot(_ i: Int) -> String { String(decoding: o[i..<i + 4], as: UTF8.self) }
        func taille(_ i: Int) -> Int { Int(o[i]) | Int(o[i + 1]) << 8 | Int(o[i + 2]) << 16 | Int(o[i + 3]) << 24 }
        guard o.count >= 12, mot(0) == "RIFF", mot(8) == "WAVE" else { return d }
        var i = 12
        while i + 8 <= o.count {
            let t = taille(i + 4)
            guard t >= 0, i + 8 + t <= o.count else { return nil }
            if mot(i) == "data" { return Data(o[(i + 8)..<(i + 8 + t)]) }
            i += 8 + t + (t & 1)
        }
        return nil
    }
}
#endif
