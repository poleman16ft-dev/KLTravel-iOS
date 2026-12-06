import WidgetKit
import SwiftUI

// Port of widget/NextUpWidget.kt: the next thing on the open trip. The app writes it to the shared app group.

struct NextUp: Codable { let title: String; let when: String; let place: String; let tripName: String }

struct NextUpEntry: TimelineEntry { let date: Date; let next: NextUp? }

struct NextUpProvider: TimelineProvider {
    func read() -> NextUp? {
        let group = (Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String) ?? "group.com.kl.travel"
        guard let d = UserDefaults(suiteName: group)?.data(forKey: "nextUp") else { return nil }
        return try? JSONDecoder().decode(NextUp?.self, from: d) ?? nil
    }
    func placeholder(in context: Context) -> NextUpEntry { NextUpEntry(date: Date(), next: NextUp(title: "Dinner at Carbone", when: "Sat, Dec 5 · 7:30 PM", place: "Carbone", tripName: "Vegas")) }
    func getSnapshot(in context: Context, completion: @escaping (NextUpEntry) -> Void) { completion(NextUpEntry(date: Date(), next: read() ?? placeholder(in: context).next)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<NextUpEntry>) -> Void) {
        completion(Timeline(entries: [NextUpEntry(date: Date(), next: read())], policy: .after(Date().addingTimeInterval(30 * 60))))
    }
}

struct NextUpView: View {
    let entry: NextUpEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("NEXT UP").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
            if let n = entry.next {
                Text(n.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                Text(n.when).font(.system(size: 12))
                if !n.place.isEmpty { Text(n.place).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
                Text(n.tripName).font(.system(size: 10)).foregroundStyle(.secondary)
            } else {
                Text("Nothing coming up").font(.system(size: 14)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) { Color(red: 0.12, green: 0.22, blue: 0.39).opacity(0.08) }
    }
}

@main
struct NextUpWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextUp", provider: NextUpProvider()) { NextUpView(entry: $0) }
            .configurationDisplayName("Next up").description("The next thing on your trip.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
