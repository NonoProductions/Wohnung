import AppIntents
import WidgetKit

/// Siri/Shortcuts for the vacation mode. Like the app they only switch `input_boolean.urlaubsmodus`;
/// HA does the rest. Both ask first, because switching changes the heating, the lights and the alarm.
enum VacationActions {
    static func current() async throws -> (client: HARestClient, vacation: VacationMode) {
        let client = try await HARestClient.resolve()
        let states = try await client.states()
        let entities = Dictionary(states.map { ($0.entityId, $0) }, uniquingKeysWith: { _, last in last })
        guard let vacation = VacationMode(entities: entities), vacation.isAvailable else {
            throw HAError.server("Der Urlaubsmodus ist in Home Assistant nicht verfügbar.")
        }
        return (client, vacation)
    }

    static func setSwitch(_ on: Bool, with client: HARestClient) async throws {
        let changed = try await client.call(.power(entityId: VacationMode.switchId, on: on))
        SharedStorage.updateCache(with: changed)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKinds.vacation)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKinds.favorites)
    }
}

struct StartVacationIntent: AppIntent {
    static let title: LocalizedStringResource = "Urlaubsmodus an"
    static let description = IntentDescription("Schaltet den Urlaubsmodus ein: Zimmer auf Abwesend, Lichter aus, Alarm nach 10 Minuten scharf.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let (client, vacation) = try await VacationActions.current()
        guard !vacation.isOn else { return .result(dialog: "Der Urlaubsmodus ist schon an.") }

        let returnText = vacation.returnDate.map { " Rückkehr: \(VacationMode.format($0))." } ?? ""
        try await requestConfirmation(
            result: .result(dialog: "Urlaubsmodus einschalten?\(returnText) Der Alarm ist in 10 Minuten scharf. Bitte alle Zimmertüren schließen."),
            confirmationActionName: .turnOn
        )
        try await VacationActions.setSwitch(true, with: client)
        return .result(dialog: "Der Urlaubsmodus ist an. Der Alarm ist in 10 Minuten scharf.")
    }
}

struct StopVacationIntent: AppIntent {
    static let title: LocalizedStringResource = "Urlaubsmodus aus"
    static let description = IntentDescription("Schaltet den Urlaubsmodus aus: Alarm aus, alle Zimmer heizen wieder auf Komfort.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let (client, vacation) = try await VacationActions.current()
        guard vacation.isOn else { return .result(dialog: "Der Urlaubsmodus ist schon aus.") }

        try await requestConfirmation(
            result: .result(dialog: "Urlaubsmodus ausschalten? Alarm aus, alle Zimmer heizen wieder auf Komfort."),
            confirmationActionName: .turnOff
        )
        try await VacationActions.setSwitch(false, with: client)
        return .result(dialog: "Der Urlaubsmodus ist aus. Willkommen zu Hause!")
    }
}
