import FitraCore
import SwiftUI

@main
struct FitraWatchApp: App {
    init() { PasserelleWatchConnectivity.partagee.activer() }

    var body: some Scene {
        WindowGroup { MontreRacine() }
    }
}

/// La montre de la v1 : SA PROPRE liaison (sa clé, son Trousseau, son fichier d'état, son code), sous la plateforme « watchos » et le nom « Apple Watch ».
/// Elle n'est jamais reliée par l'iPhone : aucune clé ne passe d'un appareil à l'autre. Sans Santé ni micro propre : la v1 n'a rien de tel.
/// Un toucher sur une complication du cadran ouvre l'écran voulu : l'adresse CHOISIT un écran, elle n'envoie, n'accepte et ne lit rien.
struct MontreRacine: View {
    @State private var connexion = Services.modeleConnexion(plateforme: "watchos", nom: "Apple Watch")
    @State private var chemin: [EcranMontre] = []

    var body: some View {
        NavigationStack(path: $chemin) {
            ConnexionMontreView(modele: connexion)
                .navigationDestination(for: EcranMontre.self) { ecran in
                    // « micro » et « conversation » : la conversation (avec le rappel de la dictée pour « micro »). « veille » est l'état : la racine, jamais empilée.
                    ConversationMontreView(connexion: connexion, micro: ecran == .micro)
                }
        }
        .onOpenURL { url in
            guard let ecran = RouteMontre.ecran(depuis: url) else { return }
            chemin = ecran == .veille ? [] : [ecran]
        }
    }
}
