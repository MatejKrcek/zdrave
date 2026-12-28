import Foundation
import SwiftUI
import ZdraveScoring

/// Navigation state, driven by taps and by `zdrave://` deep links (widgets use these).
@MainActor
@Observable
final class Router {
    enum Tab: Hashable { case today, sleep, health, settings }
    enum Route: Hashable {
        case recovery(CivilDay)
        case sleep(CivilDay)
        case virtualAge(CivilDay)
        case strain(CivilDay)
        case stress(CivilDay)
        case energy(CivilDay)
    }

    var tab: Tab = .today
    /// DEBUG widget gallery page (nil = closed).
    var galleryPage: Int?
    var todayPath: [Route] = []
    /// Night shown by the Sleep tab's 1D view (nil = the latest night).
    var sleepDay: CivilDay?
    /// The Journal lives in Settings now (its tab went to Sleep); deep links open it as a sheet there.
    var journalOpen = false
    /// Settings → Notifications, opened by `zdrave://notifications`.
    var notificationsOpen = false

    /// zdrave://today · zdrave://recovery[?day=2026-11-08] · zdrave://sleep[?day=…] · zdrave://health · zdrave://settings
    /// · zdrave://notifications
    func open(_ url: URL) {
        guard url.scheme == "zdrave" else { return }
        let queryDay = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "day" }?.value.flatMap(CivilDay.init)
        let day = queryDay ?? CivilDay(.now, utcOffsetSeconds: TimeZone.current.secondsFromGMT())
        switch url.host() {
        case "recovery": tab = .today; todayPath = [.recovery(day)]
        case "sleep": tab = .sleep; if let queryDay { sleepDay = queryDay }
        case "age": tab = .today; todayPath = [.virtualAge(day)]
        case "strain": tab = .today; todayPath = [.strain(day)]
        case "stress": tab = .today; todayPath = [.stress(day)]
        case "energy": tab = .today; todayPath = [.energy(day)]
        case "journal": tab = .settings; journalOpen = true
        case "notifications": tab = .settings; notificationsOpen = true
        case "widgets":
            galleryPage = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "page" }?.value.flatMap(Int.init) ?? 1
        case "health": tab = .health
        // The Data screen moved to Settings → Data & sync.
        case "data": tab = .settings
        case "settings": tab = .settings
        default: tab = .today; todayPath = []
        }
    }
}
