import FitraCore
import SwiftUI

/// La conversation de la montre avec l'IA de la personne, PAR L'IPHONE : le même écran de conversation que celui de la démo, avec le client qui passe par le
/// lien montre ↔ iPhone. L'iPhone doit être ouvert, son ordinateur relié : sinon l'écran dit « Ouvre Fitra sur ton iPhone ». Aucun accord à demander (aucune IA
/// tierce : le texte va à SON ordinateur), aucun signalement (pas de service de Fitra à qui signaler), rien n'est gardé sur la montre.
struct ConversationViaIPhoneView: View {
    @State private var modele = ModeleConversation.pourMonIA(client: ClientConversationViaIPhone(passerelle: PasserelleWatchConnectivity.partagee), langues: Locale.preferredLanguages)

    var body: some View {
        ConversationMontre(modele: modele, rappelDicter: false)
            .navigationTitle(Textes.personneOuvrir)
    }
}
