import Foundation

/// Un événement SSE complet : son nom (`event:`) et ses données (`data:`).
public struct EvenementSSE: Sendable, Equatable {
    public var nom: String
    public var donnees: String
    public init(nom: String, donnees: String) { self.nom = nom; self.donnees = donnees }
}

public enum ErreurSSE: Error, Equatable, Sendable {
    case utf8Invalide
    case ligneTropLongue
}

/// Le décodeur SSE (`text/event-stream`), INCRÉMENTAL : on lui donne les octets au fur et à mesure, coupés n'importe où (même au milieu d'un
/// caractère), et il rend les événements COMPLETS (terminés par une ligne vide). Il ne connaît aucun nom d'événement : il ne fait que le
/// format. Un événement coupé avant sa ligne vide n'est jamais livré (c'est ce qui rend une coupure détectable en amont).
///
/// Lignes : `event: nom`, `data: texte` (plusieurs lignes `data` se joignent par un retour à la ligne), `:` commentaire (le ping), les autres
/// champs sont ignorés. LF, CRLF ou CR final sont acceptés ; un marqueur d'ordre des octets en tête est ignoré.
public struct DecodeurSSE: Sendable {
    /// Une ligne plus longue que cela est une faute (le serveur écrit chaque `data:` sur UNE ligne de JSON courte).
    public static let ligneMax = 64 * 1_024

    private var tampon = Data()
    private var nom = ""
    private var donnees: [String] = []
    private var aDesDonnees = false
    private var debut = true

    public init() {}

    public mutating func ajouter(_ octets: Data) throws -> [EvenementSSE] {
        tampon.append(octets)
        var sortie: [EvenementSSE] = []
        while let lf = tampon.firstIndex(of: 0x0A) {
            var ligne = tampon[tampon.startIndex..<lf]
            tampon.removeSubrange(tampon.startIndex...lf)
            if ligne.last == 0x0D { ligne = ligne.dropLast() }
            guard ligne.count <= Self.ligneMax else { throw ErreurSSE.ligneTropLongue }
            if let e = try traiter(Data(ligne)) { sortie.append(e) }
        }
        guard tampon.count <= Self.ligneMax else { throw ErreurSSE.ligneTropLongue }
        return sortie
    }

    private mutating func traiter(_ brut: Data) throws -> EvenementSSE? {
        var octets = brut
        // Le marqueur d'ordre des octets (EF BB BF) en tête du flux est ignoré, AU NIVEAU DES OCTETS : on ne laisse pas à `String` le soin de le retirer.
        if debut { debut = false; if octets.starts(with: [0xEF, 0xBB, 0xBF]) { octets = Data(octets.dropFirst(3)) } }
        guard let ligne = String(data: octets, encoding: .utf8) else { throw ErreurSSE.utf8Invalide }
        if ligne.isEmpty {
            defer { nom = ""; donnees = []; aDesDonnees = false }
            guard aDesDonnees else { return nil }
            return EvenementSSE(nom: nom.isEmpty ? "message" : nom, donnees: donnees.joined(separator: "\n"))
        }
        if ligne.hasPrefix(":") { return nil }
        let champ: String
        var valeur: String
        if let deuxPoints = ligne.firstIndex(of: ":") {
            champ = String(ligne[ligne.startIndex..<deuxPoints])
            valeur = String(ligne[ligne.index(after: deuxPoints)...])
            if valeur.hasPrefix(" ") { valeur.removeFirst() }
        } else {
            champ = ligne; valeur = ""
        }
        switch champ {
        case "event": nom = valeur
        case "data": donnees.append(valeur); aDesDonnees = true
        default: break
        }
        return nil
    }
}
