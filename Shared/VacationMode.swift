import Foundation

/// The vacation mode from Home Assistant. All logic (heating to "Abwesend", lights off, alarm, preheating before
/// the return) runs in HA; the app only shows it and switches `input_boolean.urlaubsmodus`.
struct VacationMode: Sendable {
    static let switchId = "input_boolean.urlaubsmodus"
    static let temperatureId = "input_number.temperatur_urlaub"
    static let returnId = "input_datetime.urlaub_ruckkehr"
    static let alarmAutomationId = "automation.urlaub_alarm_bei_tur_oder_bewegung"
    static let entityIds = [switchId, temperatureId, returnId, alarmAutomationId]

    /// The alarm is armed once the switch has been on this long ("Urlaub: Alarm bei Tür oder Bewegung").
    static let armingDelay: TimeInterval = 10 * 60
    /// HA switches all rooms back to "Komfort" this long before the return.
    static let preheatLead: TimeInterval = 5 * 60 * 60

    /// Times are shown in the home's time zone, wherever the phone is.
    static let timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current

    let toggle: HAEntity
    let temperature: HAEntity?
    let returnTime: HAEntity?
    let alarmAutomation: HAEntity?

    init?(entities: [String: HAEntity]) {
        guard let toggle = entities[Self.switchId] else { return nil }
        self.toggle = toggle
        temperature = entities[Self.temperatureId].flatMap { Self.usable($0) ? $0 : nil }
        returnTime = entities[Self.returnId].flatMap { Self.usable($0) ? $0 : nil }
        alarmAutomation = entities[Self.alarmAutomationId].flatMap { Self.usable($0) ? $0 : nil }
    }

    private static func usable(_ entity: HAEntity) -> Bool { !["unavailable", "unknown"].contains(entity.state) }

    /// False while HA reports the switch as unavailable/unknown: the card is greyed out then.
    var isAvailable: Bool { Self.usable(toggle) }
    var isOn: Bool { toggle.state == "on" }

    /// When the switch was turned on (its `last_changed`), only while it is on.
    var activeSince: Date? { isOn ? HAEntity.parseTimestamp(toggle.lastChanged) : nil }
    var armedAt: Date? { activeSince?.addingTimeInterval(Self.armingDelay) }

    func isArmed(at now: Date) -> Bool { armedAt.map { now >= $0 } ?? false }

    /// Whole minutes until the alarm is armed, rounded up (nil once armed or while off).
    func minutesUntilArmed(at now: Date) -> Int? {
        guard let armedAt, now < armedAt else { return nil }
        return max(1, Int((armedAt.timeIntervalSince(now) / 60).rounded(.up)))
    }

    var temperatureValue: Double? { temperature.flatMap { Double($0.state) } }
    var temperatureRange: ClosedRange<Double> {
        (temperature?.attributes["min"]?.double ?? 7)...(temperature?.attributes["max"]?.double ?? 20)
    }
    var temperatureStep: Double { temperature?.attributes["step"]?.double ?? 0.5 }

    /// The return, from the `timestamp` attribute or the state "2027-01-03 18:00:00" (Berlin time).
    var returnDate: Date? {
        guard let returnTime else { return nil }
        if let timestamp = returnTime.attributes["timestamp"]?.double { return Date(timeIntervalSince1970: timestamp) }
        return Self.stateFormatter.date(from: returnTime.state)
    }

    var preheatStart: Date? { returnDate?.addingTimeInterval(-Self.preheatLead) }

    /// While on and the return is less than 5 hours away: HA already heats the rooms up again.
    func isPreheating(at now: Date) -> Bool {
        guard isOn, let preheatStart else { return false }
        return now >= preheatStart
    }

    /// The last alarm, but only if it went off during this vacation.
    var lastAlarm: Date? {
        guard let activeSince,
              let triggered = HAEntity.parseTimestamp(alarmAutomation?.attributes["last_triggered"]?.string),
              triggered >= activeSince else { return nil }
        return triggered
    }

    /// "2027-01-03 18:00:00" for `input_datetime.set_datetime`.
    static func stateString(for date: Date) -> String { stateFormatter.string(from: date) }

    private static var stateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }

    /// "Sa., 3. Jan., 18:00" in Berlin time.
    static func format(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()
            .locale(Locale(identifier: "de_DE"))
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// "18:00", or with the date if it is not today.
    static func formatShort(_ date: Date, now: Date = .now) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard calendar.isDate(date, inSameDayAs: now) else { return format(date) }
        var style = Date.FormatStyle.dateTime.hour().minute().locale(Locale(identifier: "de_DE"))
        style.timeZone = timeZone
        return date.formatted(style)
    }

    static func formatTemperature(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "de_DE"))) + " °C"
    }
}

extension HAEntity {
    /// HA timestamps such as "2026-12-20T14:48:49.013593+00:00" (with or without fractional seconds).
    static func parseTimestamp(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        return (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}
