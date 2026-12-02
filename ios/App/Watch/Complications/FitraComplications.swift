import FitraCore
import SwiftUI
import WidgetKit

/// Les complications du cadran (WidgetKit) : Micro, Conversation, Veille et le badge « IA ». Elles n'affichent AUCUNE donnée (un symbole, un nom) et leur contenu
/// est fixe : rien à rafraîchir. Un toucher ouvre l'appli au bon écran (`RouteMontre`). Ces quatre-là seulement existent en v1 : la v1 est sans Santé et sans micro propre.
struct EntreeFixe: TimelineEntry {
    let date: Date
}

struct FournisseurFixe: TimelineProvider {
    func placeholder(in context: Context) -> EntreeFixe { EntreeFixe(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (EntreeFixe) -> Void) { completion(EntreeFixe(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<EntreeFixe>) -> Void) {
        completion(Timeline(entries: [EntreeFixe(date: .now)], policy: .never))
    }
}

struct VueComplication: View {
    let complication: ComplicationMontre
    @Environment(\.widgetFamily) private var famille

    /// Le nom, dans la langue de la montre (le catalogue de l'extension : fr, en, ar).
    private var libelle: String { Chaines[complication.cle] }

    var body: some View {
        Group {
            switch famille {
            case .accessoryCorner:
                Image(systemName: complication.symbole).widgetLabel(libelle)
            case .accessoryInline:
                Label(libelle, systemImage: complication.symbole)
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    Image(systemName: complication.symbole)
                    Text(libelle).font(.headline)
                }
            default:
                Image(systemName: complication.symbole).font(.title3)
            }
        }
        .accessibilityLabel(libelle)
        .widgetURL(RouteMontre.url(complication.ecran))
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

/// `@MainActor` : les modificateurs de `WidgetConfiguration` sont isolés au fil principal (Swift 6) ; `Widget.body` l'est aussi.
@MainActor
private func configuration(_ c: ComplicationMontre) -> some WidgetConfiguration {
    StaticConfiguration(kind: c.identifiant, provider: FournisseurFixe()) { _ in VueComplication(complication: c) }
        .configurationDisplayName(Chaines[c.cle])
        .description(Chaines[c.cle])
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular])
}

struct ComplicationMicro: Widget {
    var body: some WidgetConfiguration { configuration(ComplicationsMontre.micro) }
}

struct ComplicationConversation: Widget {
    var body: some WidgetConfiguration { configuration(ComplicationsMontre.conversation) }
}

struct ComplicationVeille: Widget {
    var body: some WidgetConfiguration { configuration(ComplicationsMontre.veille) }
}

struct ComplicationBadgeIA: Widget {
    var body: some WidgetConfiguration { configuration(ComplicationsMontre.badgeIA) }
}

@main
struct FitraComplications: WidgetBundle {
    var body: some Widget {
        ComplicationMicro()
        ComplicationConversation()
        ComplicationVeille()
        ComplicationBadgeIA()
    }
}
