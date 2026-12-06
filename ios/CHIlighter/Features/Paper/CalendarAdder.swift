import EventKit
import EventKitUI
import SafariServices
import UIKit

/// Puts a paper's event into the calendar the person uses, and opens its PDF:
/// with the system's own screens where the website used the browser's.
@MainActor
enum CalendarAdder {
    /// `calendar`: a key of `CalendarEvent.choices`.
    static func add(_ event: CalendarEvent, to calendar: String) {
        switch calendar {
        case "apple": newEventSheet(event)
        case "ical": shareFile(event)
        default:
            if let url = event.link(calendar) { UIApplication.shared.open(url) }
        }
    }

    /// The system's new-event sheet, filled in. On iOS 17 and later it runs in
    /// the calendar's own process, so it needs no permission and no Info.plist key.
    static func newEventSheet(_ event: CalendarEvent) {
        let store = EKEventStore()
        let ek = EKEvent(eventStore: store)
        ek.title = event.title
        ek.startDate = event.start
        ek.endDate = event.end
        ek.timeZone = event.timeZone
        ek.location = event.location.isEmpty ? nil : event.location
        ek.notes = event.notesText
        let sheet = EKEventEditViewController()
        sheet.eventStore = store
        sheet.event = ek
        sheet.editViewDelegate = EventSheetCloser.shared
        present(sheet)
    }

    /// The share sheet with the event as an .ics file (what the site's "iCal" option downloads).
    static func shareFile(_ event: CalendarEvent) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(event.fileName)
        guard (try? event.ics().write(to: url, atomically: true, encoding: .utf8)) != nil else { return }
        present(UIActivityViewController(activityItems: [url], applicationActivities: nil))
    }

    /// A page in Safari without leaving the app (the paper's PDF).
    static func openInApp(_ url: URL) {
        present(SFSafariViewController(url: url))
    }

    private static func present(_ controller: UIViewController) {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard var top = window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        // (a share sheet is a popover on an iPad: it needs somewhere to point)
        if let pop = controller.popoverPresentationController, let view = top.view {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 60, width: 1, height: 1)
        }
        top.present(controller, animated: true)
    }
}

/// Closes the new-event sheet whichever way it is left (Add or Cancel).
private final class EventSheetCloser: NSObject, EKEventEditViewDelegate {
    @MainActor static let shared = EventSheetCloser()

    func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
        controller.dismiss(animated: true)
    }
}
