import Foundation
import UserNotifications

/// Reminds the user a day before the free 7-day signature runs out, so the app can be
/// reinstalled before it stops launching. Re-scheduled on every launch, so a fresh
/// install automatically moves the reminder to the new expiry date.
enum SignatureReminder {
    private static let identifier = "signature-expiry"

    /// Expiry date of the embedded provisioning profile, or nil (e.g. App Store/TestFlight builds, simulator).
    static let expirationDate: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil
              ) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }()

    /// When the reminder fires: 24 h before expiry, moved to 18:00 the evening before
    /// if that would fall into the night.
    static func reminderDate(for expiry: Date, calendar: Calendar = .current) -> Date {
        let dayBefore = expiry.addingTimeInterval(-24 * 60 * 60)
        let hour = calendar.component(.hour, from: dayBefore)
        guard hour < 8 || hour >= 21 else { return dayBefore }
        let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: dayBefore) ?? dayBefore
        return hour < 8 ? calendar.date(byAdding: .day, value: -1, to: evening) ?? evening : evening
    }

    static func schedule() async {
        guard let expiry = expirationDate else { return }
        let fireDate = reminderDate(for: expiry)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        guard fireDate > .now else { return }

        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }

        let content = UNMutableNotificationContent()
        content.title = "Zuhause bald neu installieren"
        content.body = "Die App-Signatur läuft am \(expiry.formatted(date: .abbreviated, time: .shortened)) ab. "
            + "Schließ das iPhone an den Mac an und installiere die App neu."
        content.sound = .default

        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }
}
