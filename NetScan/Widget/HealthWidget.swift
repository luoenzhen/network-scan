import WidgetKit
import SwiftUI

struct Reading: TimelineEntry {
    let date: Date
    let score: Int?
    let checked: Date?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Reading { Reading(date: Date(), score: 92, checked: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (Reading) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Reading>) -> Void) {
        completion(Timeline(entries: [current()], policy: .after(Date().addingTimeInterval(1800))))
    }
    private func current() -> Reading {
        let shared = UserDefaults(suiteName: "group.com.netscan.app")
        return Reading(date: Date(), score: shared?.object(forKey: "score") as? Int,
                       checked: shared?.object(forKey: "checked") as? Date)
    }
}

@main struct HealthWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NetScanHealth", provider: Provider()) { entry in
            let card = VStack(alignment: .leading, spacing: 5) {
                Label("NetScan", systemImage: "heart.text.square").font(.headline)
                Text(entry.score.map { "\($0)/100" } ?? "—").font(.title.bold())
                if let checked = entry.checked {
                    Text("Last check").font(.caption)
                    Text(checked, style: .relative).font(.caption)
                } else { Text("Open Health to check").font(.caption) }
            }
            if #available(iOSApplicationExtension 17.0, *) {
                card.containerBackground(.fill.tertiary, for: .widget)
            } else { card.padding() }
        }.configurationDisplayName("Connection health").description("Last iPhone health check").supportedFamilies([.systemSmall])
    }
}
