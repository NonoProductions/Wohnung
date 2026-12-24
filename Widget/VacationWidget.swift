import SwiftUI
import WidgetKit

/// Small widget with the vacation and alarm status. Display only; tapping opens the app.
struct VacationWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.vacation, provider: VacationProvider()) { entry in
            VacationWidgetView(entry: entry)
                .containerBackground(Color(.systemGroupedBackground), for: .widget)
        }
        .configurationDisplayName("Urlaub")
        .description("Urlaubsmodus, Alarm und Rückkehr auf einen Blick.")
        .supportedFamilies([.systemSmall])
    }
}

struct VacationEntry: TimelineEntry {
    enum Content {
        case notConfigured
        case unavailable
        case status(VacationMode)
    }

    let date: Date
    let content: Content
}

struct VacationProvider: TimelineProvider {
    func placeholder(in context: Context) -> VacationEntry {
        VacationEntry(date: .now, content: .status(Self.sample))
    }

    func getSnapshot(in context: Context, completion: @escaping (VacationEntry) -> Void) {
        completion(VacationEntry(date: .now, content: context.isPreview ? .status(Self.sample) : Self.cachedContent()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<VacationEntry>) -> Void) {
        let reply = VacationUncheckedSendable(value: completion)
        Task {
            let content = await Self.liveContent()
            var entries = [VacationEntry(date: .now, content: content)]
            // Switch to "Alarm scharf" and to the return warning on time, without waiting for the next refresh.
            if case .status(let vacation) = content, vacation.isOn {
                for date in [vacation.armedAt, vacation.preheatStart].compactMap({ $0 }) where date > .now {
                    entries.append(VacationEntry(date: date, content: content))
                }
                entries.sort { $0.date < $1.date }
            }
            reply.value(Timeline(entries: entries, policy: .after(.now.addingTimeInterval(15 * 60))))
        }
    }

    /// Only the switch is in the shared cache (helpers are not cached), so this shows on/off without details.
    private static func cachedContent() -> VacationEntry.Content {
        guard SharedStorage.serverConfiguration != nil else { return .notConfigured }
        let cache = Dictionary(SharedStorage.cachedDevices.map { ($0.id, $0.entity) }, uniquingKeysWith: { _, last in last })
        guard let vacation = VacationMode(entities: cache), vacation.isAvailable else { return .unavailable }
        return .status(vacation)
    }

    private static func liveContent() async -> VacationEntry.Content {
        guard SharedStorage.serverConfiguration != nil else { return .notConfigured }
        guard let states = try? await HARestClient.resolve().states() else { return cachedContent() }
        SharedStorage.updateCache(with: states)
        let entities = Dictionary(states.map { ($0.entityId, $0) }, uniquingKeysWith: { _, last in last })
        guard let vacation = VacationMode(entities: entities), vacation.isAvailable else { return .unavailable }
        return .status(vacation)
    }

    private static var sample: VacationMode {
        let since = Date.now.addingTimeInterval(-3600)
        let back = Date.now.addingTimeInterval(5 * 24 * 3600)
        return VacationMode(entities: [
            VacationMode.switchId: HAEntity(entityId: VacationMode.switchId, state: "on", attributes: [:], lastChanged: since.ISO8601Format()),
            VacationMode.returnId: HAEntity(entityId: VacationMode.returnId, state: VacationMode.stateString(for: back),
                                            attributes: ["timestamp": .number(back.timeIntervalSince1970)]),
            VacationMode.temperatureId: HAEntity(entityId: VacationMode.temperatureId, state: "15.0", attributes: [:]),
        ])!
    }
}

private struct VacationUncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
}

struct VacationWidgetView: View {
    let entry: VacationEntry

    var body: some View {
        switch entry.content {
        case .notConfigured:
            message("Öffne Zuhause, um Home Assistant zu verbinden.")
        case .unavailable:
            message("Urlaubsmodus nicht verfügbar.")
        case .status(let vacation):
            status(vacation)
        }
    }

    private func status(_ vacation: VacationMode) -> some View {
        let now = entry.date
        return VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "airplane")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(vacation.isOn ? Color.white : Color.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(vacation.isOn ? AnyShapeStyle(Color.cyan.gradient) : AnyShapeStyle(Color(.tertiarySystemFill))))
            Spacer(minLength: 0)
            Text(vacation.isOn ? "Urlaub an" : "Urlaub aus")
                .font(.headline)
            if vacation.isOn {
                if let armedAt = vacation.armedAt, !vacation.isArmed(at: now) {
                    Label("Scharf ab \(VacationMode.formatShort(armedAt, now: now))", systemImage: "shield.lefthalf.filled")
                        .foregroundStyle(.orange)
                } else if vacation.activeSince != nil {
                    Label("Alarm scharf", systemImage: "lock.shield.fill")
                        .foregroundStyle(.green)
                }
                if let lastAlarm = vacation.lastAlarm {
                    Label("Alarm \(VacationMode.formatShort(lastAlarm, now: now))", systemImage: "bell.fill")
                        .foregroundStyle(.red)
                        .fontWeight(.bold)
                }
                if let returnDate = vacation.returnDate {
                    if vacation.isPreheating(at: now) {
                        Text("Vor dem Betreten ausschalten!")
                            .foregroundStyle(.red)
                            .fontWeight(.bold)
                    } else {
                        Text("Zurück \(VacationMode.format(returnDate))")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.caption2.weight(.medium))
        .lineLimit(2)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "airplane").font(.title2).foregroundStyle(.tint)
            Text(text).font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
    }
}
