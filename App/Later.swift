import ActivityKit
import EventKit
import SwiftUI
#if canImport(AlarmKit)
import AlarmKit
#endif

/// Reminders and alarms Ari adds because you asked. It only ever adds: nothing here changes, reads or removes one.
@MainActor
enum Later {
    struct Refused: LocalizedError {
        let errorDescription: String?
        init(_ why: String) { errorDescription = why }
    }

    /// Returns what to tell you.
    static func remind(_ text: String, at time: Date?) async throws -> String {
        let store = EKEventStore()
        guard (try? await store.requestFullAccessToReminders()) == true else { throw Refused("Allow Reminders for Ari in the phone's Settings, then tap the message in the inbox again.") }
        guard let list = store.defaultCalendarForNewReminders() else { throw Refused("There's no list in the Reminders app to add it to.") }
        let new = EKReminder(eventStore: store)
        new.title = text
        new.calendar = list
        if let time {
            new.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: time)
            new.addAlarm(EKAlarm(absoluteDate: time))
        }
        try store.save(new, commit: true)
        return "Reminder added: \(text)" + (time.map { ", \(spoken($0))" } ?? "")
    }

    /// Before iOS 26 only Apple's Clock could ring, so there it becomes a reminder.
    static func alarm(_ label: String, at time: Date) async throws -> String {
        guard time > .now else { throw Refused("That alarm was for \(spoken(time)), which is over.") }
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            guard try await AlarmManager.shared.requestAuthorization() == .authorized else { throw Refused("Allow alarms for Ari in the phone's Settings, then tap the message in the inbox again.") }
            let stop = AlarmButton(text: "Stop", textColor: .onGold, systemImageName: "stop.fill")
            let alert = AlarmPresentation.Alert(title: LocalizedStringResource("\(label)"), stopButton: stop, secondaryButton: nil, secondaryButtonBehavior: nil)
            let look = AlarmAttributes<AriAlarm>(presentation: AlarmPresentation(alert: alert), metadata: AriAlarm(), tintColor: .gold)
            _ = try await AlarmManager.shared.schedule(id: UUID(), configuration: .alarm(schedule: .fixed(time), attributes: look, stopIntent: nil, secondaryIntent: nil, sound: .default))
            return "Alarm set: \(label), \(spoken(time))"
        }
        #endif
        return "This iPhone needs iOS 26 for alarms, so it's a reminder instead. " + (try await remind(label, at: time))
    }

    private static func spoken(_ time: Date) -> String { time.formatted(date: .abbreviated, time: .shortened) }
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
nonisolated struct AriAlarm: AlarmMetadata {}
#endif
