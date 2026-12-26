import SwiftUI
import WidgetKit

@main
struct UnreadWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WatchUnreadStore.widgetKind, provider: UnreadProvider()) { entry in
            UnreadWidgetView(count: entry.count)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Unread Chats")
        .description("Shows how many Yak Yak chats are unread.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct UnreadEntry: TimelineEntry {
    var date: Date
    var count: Int
}

/// One entry: the watch app asks for a new one whenever the count changes.
struct UnreadProvider: TimelineProvider {
    func placeholder(in context: Context) -> UnreadEntry {
        UnreadEntry(date: .now, count: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (UnreadEntry) -> Void) {
        completion(context.isPreview ? UnreadEntry(date: .now, count: 2) : current)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UnreadEntry>) -> Void) {
        completion(Timeline(entries: [current], policy: .never))
    }

    private var current: UnreadEntry {
        UnreadEntry(date: .now, count: WatchUnreadStore.load()?.count ?? 0)
    }
}

struct UnreadWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let count: Int

    private static let symbol = "bubble.left.and.bubble.right.fill"

    private var sentence: String {
        switch count {
        case 0: return "No unread chats"
        case 1: return "1 unread chat"
        default: return "\(count) unread chats"
        }
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label(sentence, systemImage: Self.symbol)
            case .accessoryRectangular:
                HStack {
                    Image(systemName: Self.symbol).font(.title3).widgetAccentable()
                    VStack(alignment: .leading) {
                        Text("Yak Yak").font(.headline).widgetAccentable()
                        Text(sentence).font(.caption)
                    }
                    Spacer(minLength: 0)
                }
            case .accessoryCorner:
                Image(systemName: Self.symbol)
                    .font(.title3)
                    .widgetAccentable()
                    .widgetLabel(sentence)
            default:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: Self.symbol).font(.caption).widgetAccentable()
                        Text("\(count)").font(.title3.weight(.semibold)).minimumScaleFactor(0.6)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Yak Yak, \(sentence)")
    }
}
