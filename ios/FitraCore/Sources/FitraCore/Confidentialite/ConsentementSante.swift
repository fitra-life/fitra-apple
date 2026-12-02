import Foundation

// Ce qui vient de Santé ne part JAMAIS vers une IA tierce par défaut (règle du propriétaire ; règles d'Apple 5.1.3 et 5.1.2 (i)).
// Le seul moyen : un consentement SÉPARÉ, éteint au départ, qui NOMME l'IA ; il ne vaut que pour cette IA-là.
// Ici, seulement la règle (testable). L'écran qui la montre vient avec l'appli ; rien de payant n'y figure.

/// D'où vient une information qu'on s'apprête à envoyer.
public enum OrigineDonnee: Sendable, Equatable {
    /// Lue dans HealthKit (cœur, pas, sommeil, oxygène...) ou calculée à partir de ces lectures, même résumée en phrase.
    case sante
    case autre
}

/// Où elle irait.
public enum Destination: Sendable, Equatable {
    /// Le modèle qui tourne sur l'appareil ou sur la machine de la personne.
    case local
    /// Le cœur hébergé par Fitra (même filtre d'identité que le reste).
    case coeurFitra
    /// Une IA d'un tiers (un service en ligne), nommée.
    case iaTierce(nom: String)
}

/// Le consentement « envoyer ce qui vient de Santé à l'IA tierce X ». Éteint par défaut, une IA à la fois.
public struct ConsentementSanteIa: Sendable, Equatable {
    /// Le nom de l'IA que la personne a vu et accepté ; nil = aucun consentement.
    public private(set) var fournisseurNomme: String?

    public init() { fournisseurNomme = nil }

    /// La personne a lu l'écran qui nomme l'IA et dit oui. Un nom vide ne vaut rien.
    public mutating func accorder(pour fournisseur: String) {
        let nom = ConsentementSanteIa.normaliser(fournisseur)
        fournisseurNomme = nom.isEmpty ? nil : nom
    }

    /// Retirable à tout moment.
    public mutating func retirer() { fournisseurNomme = nil }

    func autorise(_ nom: String) -> Bool {
        guard let accepte = fournisseurNomme else { return false }
        return accepte == ConsentementSanteIa.normaliser(nom)
    }

    static func normaliser(_ nom: String) -> String {
        nom.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

public enum PolitiqueSante {
    /// Peut-on envoyer cette information là-bas ?
    /// `gardeActive` : réservé au test témoin (couper la garde envoie la Santé à n'importe quelle IA tierce).
    public static func peutEnvoyer(
        _ origine: OrigineDonnee, vers destination: Destination,
        consentement: ConsentementSanteIa = ConsentementSanteIa(), gardeActive: Bool = true
    ) -> Bool {
        guard origine == .sante, gardeActive else { return true }
        switch destination {
        case .local, .coeurFitra: return true
        case .iaTierce(let nom): return consentement.autorise(nom)
        }
    }
}
