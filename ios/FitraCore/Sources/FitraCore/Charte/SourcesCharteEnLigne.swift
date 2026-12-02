import Foundation

/// Les textes de la charte, LUS SUR LE SITE (`LiensFitra.cheminCharte` : `/charte/<version>/<langue>.md`, les octets exacts de la session 1), comme l'appli
/// du Mac et comme Android (essai-fold 6882be9) : l'appli n'en garde aucune copie (la porte de la 1 : la source publiée ne recopie pas la charte).
/// ModeleCharte compare leur empreinte à celle que le service annonce avant de les montrer ; un texte différent n'est jamais montré.
/// Par LE transport HTTPS de l'appli (aucune redirection suivie, aucun cookie, des délais), une taille bornée, un 200 seulement. Gardés en mémoire le temps
/// du processus (l'acceptation relit les MÊMES octets) ; une panne n'est pas gardée.
public final class SourcesCharteEnLigne: SourcesDeCharte, @unchecked Sendable {
    /// Le texte de la charte fait environ 20 Ko ; au-delà de 512 Ko, ce n'est pas lui.
    public static let tailleMax = 512 * 1_024
    private let transport: (any TransportFlux)?
    private let verrou = NSLock()
    private var lus: [String: Data] = [:]

    /// `transport` : celui des essais ; par défaut, le transport HTTPS de l'appli vers le site.
    public init(transport: (any TransportFlux)? = nil) {
        self.transport = transport ?? (try? TransportFluxURLSession(base: LiensFitra.baseSite))
    }

    public func octets(version: String, langue: String) async -> Data? {
        guard let chemin = LiensFitra.cheminCharte(version: version, langue: langue), let transport else { return nil }
        if let deja = verrou.withLock({ lus[chemin] }) { return deja }
        guard let r = try? await transport.ouvrir(RequeteHttp(methode: "GET", chemin: chemin, enTetes: ["Accept": "text/markdown"])), r.statut == 200 else { return nil }
        var corps = Data()
        do {
            for try await morceau in r.corps {
                guard corps.count + morceau.count <= Self.tailleMax else { return nil }
                corps.append(morceau)
            }
        } catch { return nil }
        verrou.withLock { lus[chemin] = corps }
        return corps
    }
}
