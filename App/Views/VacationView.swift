import SwiftUI

/// Slim strip on the overview, only while the vacation mode is on: alarm status and, shortly before the return,
/// "Vor dem Betreten ausschalten!". Tapping opens the settings, where the vacation mode is switched and edited.
struct VacationBanner: View {
    @Environment(HomeStore.self) private var store

    var body: some View {
        if let vacation = store.vacation, vacation.isOn {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                banner(vacation, now: context.date)
            }
        }
    }

    private func banner(_ vacation: VacationMode, now: Date) -> some View {
        let enterWarning = vacation.returnDate.map { $0.timeIntervalSince(now) < VacationMode.preheatLead } ?? false
        let alarm = vacation.minutesUntilArmed(at: now).map { "Alarm scharf in \($0) Min." } ?? "Alarm scharf"
        let tint: Color = enterWarning || vacation.lastAlarm != nil ? .red : .cyan
        return Button {
            Haptics.tap()
            store.isShowingSettings = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: enterWarning ? "exclamationmark.triangle.fill" : "airplane")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(tint.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(enterWarning ? "Vor dem Betreten ausschalten!" : "Urlaubsmodus an")
                        .font(enterWarning ? .title3.weight(.bold) : .headline)
                        .foregroundStyle(enterWarning ? Color.red : Color.primary)
                    if let lastAlarm = vacation.lastAlarm {
                        Text("Letzter Alarm: \(VacationMode.format(lastAlarm))")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.red)
                    } else {
                        Text(vacation.returnDate.map { "\(alarm) · Rückkehr \(VacationMode.formatShort($0, now: now))" } ?? alarm)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .monospacedDigit()
                .lineLimit(2)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(tint.opacity(0.12)))
            )
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Öffnet die Einstellungen des Urlaubsmodus")
    }
}

/// Card for the vacation mode in the settings: switch, alarm status, temperature and return.
/// Everything behind it runs in HA; the app only switches `input_boolean.urlaubsmodus` and edits the two values.
struct VacationCard: View {
    @Environment(HomeStore.self) private var store
    @State private var isShowingStart = false
    @State private var isConfirmingStop = false
    @State private var isEditing = false
    @State private var draftReturn: Date?
    @State private var returnCommitTask: Task<Void, Never>?

    var body: some View {
        if let vacation = store.vacation {
            // Refreshes the countdown and the "less than 5 hours" warning.
            TimelineView(.periodic(from: .now, by: 15)) { context in
                card(vacation, now: context.date)
            }
            .sheet(isPresented: $isShowingStart) { VacationStartSheet(vacation: vacation) }
            .confirmationDialog("Urlaubsmodus ausschalten?", isPresented: $isConfirmingStop, titleVisibility: .visible) {
                Button("Ausschalten", role: .destructive) { store.stopVacation() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Alarm aus, alle Zimmer heizen wieder auf Komfort.")
            }
            #if DEBUG
            .task {
                guard ["start", "confirm"].contains(ProcessInfo.processInfo.environment["ZUHAUSE_DEBUG_VACATION"]) else { return }
                try? await Task.sleep(for: .seconds(2))
                isShowingStart = true
            }
            #endif
        }
    }

    private func card(_ vacation: VacationMode, now: Date) -> some View {
        let isOn = vacation.isOn
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "airplane")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isOn ? Color.white : Color.secondary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(isOn ? AnyShapeStyle(Color.cyan.gradient) : AnyShapeStyle(Color(.tertiarySystemFill))))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Urlaubsmodus").font(.headline)
                    Text(subtitle(vacation, now: now))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Toggle("Urlaubsmodus", isOn: Binding(
                    get: { isOn },
                    set: { on in
                        Haptics.tap()
                        if on { isShowingStart = true } else { isConfirmingStop = true }
                    }
                ))
                .labelsHidden()
                .tint(.cyan)
                .disabled(!vacation.isAvailable)
            }

            if isOn {
                if let returnDate = vacation.returnDate, returnDate.timeIntervalSince(now) < VacationMode.preheatLead {
                    returnWarning(returnDate, now: now)
                }
                status(vacation, now: now)
                if isEditing { editor(vacation) }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.cyan.opacity(isOn ? 0.1 : 0)))
        )
        .opacity(vacation.isAvailable ? 1 : 0.5)
        .animation(.snappy, value: isOn)
        .animation(.snappy, value: isEditing)
        .accessibilityElement(children: .contain)
    }

    private func subtitle(_ vacation: VacationMode, now: Date) -> String {
        guard vacation.isAvailable else { return "Nicht verfügbar" }
        guard vacation.isOn else { return "Aus" }
        if vacation.isPreheating(at: now) { return "An · heizt für die Rückkehr vor" }
        return "An"
    }

    /// Less than 5 hours to go: whoever comes home must switch it off before opening the door.
    private func returnWarning(_ returnDate: Date, now: Date) -> some View {
        Button {
            Haptics.tap()
            isConfirmingStop = true
        } label: {
            VStack(spacing: 6) {
                Label("Vor dem Betreten ausschalten!", systemImage: "exclamationmark.triangle.fill")
                    .font(.title3.weight(.bold))
                    .multilineTextAlignment(.center)
                Text("Sonst löst der Alarm aus. Antippen zum Ausschalten.")
                    .font(.footnote.weight(.medium))
                    .opacity(0.9)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.red.gradient))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Schaltet den Urlaubsmodus nach einer Rückfrage aus")
    }

    private func status(_ vacation: VacationMode, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let minutes = vacation.minutesUntilArmed(at: now) {
                row("Alarm scharf in \(minutes) Min.", symbol: "shield.lefthalf.filled", tint: .orange)
            } else if vacation.activeSince != nil {
                row("Alarm scharf", symbol: "lock.shield.fill", tint: .green)
            }
            if let lastAlarm = vacation.lastAlarm {
                Label("Letzter Alarm: \(VacationMode.format(lastAlarm))", systemImage: "bell.and.waves.left.and.right.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.red))
            }
            if let temperature = vacation.temperatureValue {
                row("Urlaubstemperatur \(VacationMode.formatTemperature(temperature))", symbol: "thermometer.snowflake", tint: .cyan)
            }
            if let returnDate = vacation.returnDate {
                row("Rückkehr: \(VacationMode.format(returnDate))", symbol: "house.fill", tint: .secondary)
                if let preheat = vacation.preheatStart {
                    row(preheat <= now ? "Heizt vor seit: \(VacationMode.format(preheat))" : "Vorheizen ab: \(VacationMode.format(preheat))",
                        symbol: "flame.fill", tint: .orange)
                }
            }
            if vacation.temperature != nil || vacation.returnTime != nil {
                PillButton(title: isEditing ? "Fertig" : "Ändern", symbol: isEditing ? "checkmark" : "slider.horizontal.3", tint: .cyan) {
                    Haptics.tap()
                    isEditing.toggle()
                }
                .padding(.top, 2)
            }
        }
        .monospacedDigit()
    }

    private func row(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 22)
            Text(text)
        }
        .font(.subheadline.weight(.medium))
        .accessibilityElement(children: .combine)
    }

    /// Return and temperature can still be changed during the vacation; HA applies them right away.
    private func editor(_ vacation: VacationMode) -> some View {
        VStack(spacing: 12) {
            if vacation.temperature != nil {
                HStack {
                    Text("Urlaubstemperatur").font(.subheadline.weight(.medium))
                    Spacer()
                    ValueStepper(
                        value: vacation.temperatureValue,
                        step: vacation.temperatureStep,
                        range: vacation.temperatureRange,
                        format: VacationMode.formatTemperature,
                        onCommit: { store.setVacationTemperature($0) }
                    )
                }
            }
            if vacation.returnTime != nil {
                DatePicker("Rückkehr", selection: returnBinding(vacation), displayedComponents: [.date, .hourAndMinute])
                    .font(.subheadline.weight(.medium))
                    .environment(\.timeZone, VacationMode.timeZone)
                    .environment(\.locale, Locale(identifier: "de_DE"))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.tertiarySystemFill)))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Waits briefly before sending, so scrolling through the wheel becomes one command.
    private func returnBinding(_ vacation: VacationMode) -> Binding<Date> {
        Binding(
            get: { draftReturn ?? vacation.returnDate ?? .now },
            set: { date in
                draftReturn = date
                returnCommitTask?.cancel()
                returnCommitTask = Task {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    store.setVacationReturn(date)
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    draftReturn = nil
                }
            }
        )
    }
}

/// Confirmation before switching on: return and temperature are set first, then the mode is switched on.
struct VacationStartSheet: View {
    @Environment(HomeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let vacation: VacationMode

    @State private var returnDate: Date
    @State private var temperature: Double
    @State private var isSending = false
    @State private var error: String?

    init(vacation: VacationMode) {
        self.vacation = vacation
        _returnDate = State(initialValue: vacation.returnDate ?? Self.tomorrowEvening)
        _temperature = State(initialValue: vacation.temperatureValue ?? 15)
    }

    private static var tomorrowEvening: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = VacationMode.timeZone
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: .now) ?? .now
        return calendar.date(bySettingHour: 18, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    var body: some View {
        let isInPast = vacation.returnTime != nil && returnDate <= .now
        NavigationStack {
            Form {
                if vacation.returnTime != nil {
                    Section {
                        DatePicker("Rückkehr", selection: $returnDate, displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.graphical)
                            .environment(\.timeZone, VacationMode.timeZone)
                            .environment(\.locale, Locale(identifier: "de_DE"))
                    } header: {
                        Text("Rückkehr")
                    } footer: {
                        if isInPast {
                            Text("Die Rückkehr liegt in der Vergangenheit.").foregroundStyle(.red)
                        } else {
                            Text("Ab \(VacationMode.format(returnDate.addingTimeInterval(-VacationMode.preheatLead))) heizen alle Zimmer wieder auf Komfort vor.")
                        }
                    }
                }

                if vacation.temperature != nil {
                    Section {
                        Stepper(value: $temperature, in: vacation.temperatureRange, step: vacation.temperatureStep) {
                            HStack {
                                Text("Urlaubstemperatur")
                                Spacer()
                                Text(VacationMode.formatTemperature(temperature))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } footer: {
                        Text("Alle Zimmer gehen auf Abwesend mit dieser Temperatur, alle Lichter gehen aus.")
                    }
                }

                Section {
                    Label("Der Alarm ist in 10 Minuten scharf. Bitte alle Zimmertüren schließen.", systemImage: "exclamationmark.shield.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                }

                if let error {
                    Section {
                        Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        Task { await start() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSending { ProgressView().padding(.trailing, 6) }
                            Text("Urlaubsmodus einschalten").font(.headline)
                            Spacer()
                        }
                    }
                    .disabled(isSending || isInPast)
                }
            }
            .navigationTitle("Urlaubsmodus")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
            .interactiveDismissDisabled(isSending)
            #if DEBUG
            .task {
                // `ZUHAUSE_DEBUG_VACATION=confirm`: presses "einschalten" by itself (only ever against a mock server).
                guard ProcessInfo.processInfo.environment["ZUHAUSE_DEBUG_VACATION"] == "confirm" else { return }
                try? await Task.sleep(for: .seconds(3))
                temperature = 14.5
                await start()
            }
            #endif
        }
    }

    private func start() async {
        isSending = true
        error = nil
        defer { isSending = false }
        do {
            try await store.startVacation(
                returnDate: vacation.returnTime != nil ? returnDate : nil,
                temperature: vacation.temperature != nil ? temperature : nil
            )
            dismiss()
        } catch {
            Haptics.error()
            self.error = "Nicht eingeschaltet: \(error.localizedDescription)"
        }
    }
}

/// Above the mode buttons of a room: explains why it stands on "Abwesend" (or heats up) during the vacation.
struct VacationHeatingNote: View {
    @Environment(HomeStore.self) private var store
    let mode: String

    var body: some View {
        if let vacation = store.vacation, vacation.isOn, let text = text(vacation) {
            Label(text, systemImage: "airplane")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.cyan)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func text(_ vacation: VacationMode) -> String? {
        if vacation.isPreheating(at: .now), let returnDate = vacation.returnDate {
            return "Urlaub: heizt für die Rückkehr am \(VacationMode.format(returnDate)) vor."
        }
        guard mode == "Abwesend" else { return "Urlaubsmodus ist an." }
        let temperature = vacation.temperatureValue.map { " mit \(VacationMode.formatTemperature($0))" } ?? ""
        return "Urlaub: Abwesend\(temperature), bis der Urlaubsmodus aus ist."
    }
}
