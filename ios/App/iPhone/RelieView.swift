import FitraCore
import SwiftUI

/// L'état « relié » : la charte d'abord (si elle est à accepter), puis, seulement alors, le reste. Tant que la charte bloque, il ne reste que la
/// suppression du compte (et l'état) : c'est la règle (point 20 du contrat des applis).
struct RelieView: View {
    let connexion: ModeleConnexion
    let personne: ModelePersonne
    @State private var charte: ModeleCharte?
    @State private var suppression: ModeleSuppression?
    @State private var charteOuverte = false
    @State private var conversationOuverte = false
    @State private var personneOuverte = false

    var body: some View {
        VStack(spacing: 16) {
            if let charte, case .aAccepter(let p) = charte.ecran, p.bloquante {
                CharteView(presentation: p, modele: charte)
            } else {
                Text(Textes.relie)
                if let charte { etatDeLaCharte(charte) }
                if let charte, charte.usagePermis, connexion.pilote != nil {
                    // la démo des relecteurs : SEULEMENT avec le droit `demo` du compte (GET /v1/appareils/{id}) ; un compte ordinaire ne la voit jamais
                    if connexion.demoPermise {
                        Button(Textes.parlerAMonIA) { conversationOuverte = true }.buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    Button(Textes.personneOuvrir) { personneOuverte = true; Task { await personne.deverrouiller() } }.buttonStyle(.bordered).controlSize(.large)
                }
            }
            LicencesBouton()
            Button(Textes.supprimerMonCompte, role: .destructive) { suppression = connexion.modeleSuppression(verrou: VerrouBiometrique()) }
        }
        .task {
            await preparer()
            #if DEBUG
            await capturer()                                // les captures de l'App Store (`-capture …`), en essai seulement
            #endif
        }
        .sheet(item: $suppression) { SuppressionView(modele: $0) }
        .sheet(isPresented: $conversationOuverte) {
            if let m = modeleDeConversation() { ConversationView(modele: m, relierDeNouveau: { Task { await connexion.relierDeNouveau() } }) }
        }
        .sheet(isPresented: $personneOuverte) { PersonneView(modele: personne) }
        #if DEBUG
        // par leur OBJET : le contenu d'une `.sheet(isPresented:)` qui lisait un @State optionnel l'a vu nil, et la feuille s'est ouverte blanche (07)
        .sheet(item: $charteDeCapture) { c in CharteView(presentation: c.presentation, modele: c.modele).padding(24) }
        .sheet(item: $conversationDeCapture) { c in ConversationPuisSignalement(modele: c.modele, bascule: c.bascule) }
        #endif
    }

    #if DEBUG
    @State private var charteDeCapture: CharteDeCapture?
    @State private var conversationDeCapture: ConversationDeCapture?
    struct CharteDeCapture: Identifiable { let id = UUID(); let modele: ModeleCharte; let presentation: ModeleCharte.Presentation }
    struct ConversationDeCapture: Identifiable { let id = UUID(); let modele: ModeleConversation; let bascule = BasculeDeCapture() }

    /// Les captures de l'App Store : l'écran demandé s'ouvre de lui-même. L'accord est OUBLIÉ pour être montré, jamais donné ici.
    private func capturer() async {
        switch EssaiCaptures.ecran {
        case "accord": Services.oublierLAccord(); conversationOuverte = true
        case "conversation":
            // la conversation s'ouvre, PUIS elle se joue sous les yeux du script (la photo, l'envoi, la réponse)
            guard let m = modeleDeConversation() else { EssaiCaptures.dire("erreur conversation"); return }
            conversationDeCapture = ConversationDeCapture(modele: m)
            await EssaiCaptures.jouerLaConversation(m, pauses: true)
            return
        case "signaler":
            // la conversation s'ouvre D'ABORD (comme les captures 05 et 06), elle se joue, puis « Arrêter et signaler » s'ouvre par-dessus, comme par le menu
            guard let m = modeleDeConversation() else { EssaiCaptures.dire("erreur signaler"); return }
            let c = ConversationDeCapture(modele: m)
            conversationDeCapture = c
            await EssaiCaptures.jouerLaConversation(m, pauses: false)
            try? await Task.sleep(for: .seconds(2))
            c.bascule.signaler = true
        case "charte":
            guard let charte, let p = await EssaiCaptures.presentationDeLaCharte() else { EssaiCaptures.dire("erreur charte"); return }
            charteDeCapture = CharteDeCapture(modele: charte, presentation: p)
        case "relie": break
        default: return
        }
        try? await Task.sleep(for: .seconds(3))
        EssaiCaptures.dire(EssaiCaptures.ecran ?? "-")
    }
    #endif

    /// Une conversation NEUVE à chaque ouverture : rien n'est gardé d'une fois sur l'autre. Le client est celui de la stratégie « démo », précédé de son refus.
    private func modeleDeConversation() -> ModeleConversation? {
        guard let pilote = connexion.pilote, let client = try? ClientIADemo.creer(fournisseur: pilote, horloge: pilote.horloge) else { return nil }
        let stockage: any StockageAccord = (try? AccordDansUnFichier.parDefaut()) ?? AccordEnMemoireVolatile()
        // au premier « appareil révoqué », la liaison relit son état au compte : l'écran passe à « révoquée », avec « Relier de nouveau »
        return ModeleConversation(client: client, signalement: client, ia: .demo, accord: AccordIATierce(stockage: stockage), langues: Locale.preferredLanguages,
                                  quandRevoque: { [connexion] in await connexion.revocationAnnoncee() })
    }

    private func preparer() async {
        guard charte == nil, let pilote = connexion.pilote else { return }
        let m = ModeleCharte(liaison: pilote, sources: SourcesCharteEnLigne(), langues: Locale.preferredLanguages)
        charte = m
        await m.charger()
    }

    @ViewBuilder private func etatDeLaCharte(_ m: ModeleCharte) -> some View {
        switch m.ecran {
        case .aAccepter(let p):
            // une NOUVELLE version annoncée : un bandeau, sans blocage jusqu'à la date
            VStack(spacing: 8) {
                if let avant = p.avant { Text(Textes.charteBandeau(Date(timeIntervalSince1970: TimeInterval(avant)))).font(.footnote) }
                Button(Textes.charteLire) { charteOuverte = true }.buttonStyle(.bordered)
            }
            .sheet(isPresented: $charteOuverte) { CharteView(presentation: p, modele: m).padding(24) }
        case .miseAJourNecessaire:
            Text(Textes.charteMiseAJour).font(.footnote).foregroundStyle(.red)
        case .horsLigne, .erreur:
            // jamais une impasse : sans la charte lue, ni « Parler à mon IA » ni « Mon ordinateur » ; une phrase, et « Réessayer » la relit
            VStack(spacing: 8) {
                Text(m.ecran == .horsLigne ? Textes.pasDeReseau : Textes.charteNonChargee).font(.footnote)
                Button(Textes.reessayer) { Task { await m.charger() } }.buttonStyle(.bordered)
            }
        default:
            EmptyView()
        }
    }
}

#if DEBUG
/// La conversation des captures, et « Arrêter et signaler » par-dessus quand la bascule s'allume : la vue LIT la bascule (observée), elle se refait
/// avec la feuille ouverte d'emblée (`.id`), sur une conversation déjà montrée, comme après le geste du menu.
private struct ConversationPuisSignalement: View {
    let modele: ModeleConversation
    let bascule: BasculeDeCapture
    var body: some View {
        ConversationView(modele: modele, signalerDesLOuverture: bascule.signaler).id(bascule.signaler)
    }
}
#endif
