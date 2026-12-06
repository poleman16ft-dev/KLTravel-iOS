import SwiftUI
import BackgroundTasks
import UserNotifications
import KLTravelCore

@main
struct KLTravelApp: App {
    @State private var app = AppState()
    @Environment(\.scenePhase) private var phase

    init() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: "com.kl.travel.refresh", using: nil) { task in
            Task { @MainActor in
                await BackgroundCheck.run()
                BackgroundCheck.schedule()
                task.setTaskCompleted(success: true)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(app.travel)
                .environment(app.planner)
                .preferredColorScheme(app.colorScheme)
                .onOpenURL { app.open($0) }
                .task { app.started() }
        }
        .onChange(of: phase) { _, p in
            switch p {
            case .active: app.travel.onAppResumed()
            case .background: app.travel.onAppPaused(); BackgroundCheck.schedule()
            default: break
            }
        }
    }
}

/// Everything the screens share: the Travel and Planner models wired to this phone.
@MainActor @Observable
final class AppState: TripHost {
    let prefs: Prefs
    let travel: TravelModel
    let planner: PlannerModel
    let platform: PhonePlatform
    let google: TokenSource
    var themeMode: String

    init() {
        let files = AppEnvFactory.filesDir
        let prefs = Prefs(DefaultsPrefStorage(suite: "kltravel"))
        let secure = KeychainStore()
        let env = AppEnv(prefs: prefs, store: TravelStore(dir: files.appendingPathComponent("db")), filesDir: files,
                         bundleId: Bundle.main.bundleIdentifier ?? "com.kl.travel", buildMapsKey: AppInfo.buildMapsKey)
        let google = TokenSource(.google(clientId: AppInfo.googleClientId), http: URLSessionTransport.shared,
                                 load: { secure.get("googleToken").flatMap { try? JSONDecoder().decode(TokenResult.self, from: Data($0.utf8)) } },
                                 save: { t in secure.set("googleToken", t.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }) })
        self.prefs = prefs; self.google = google
        travel = TravelModel(env: env)
        planner = PlannerModel(store: PlannerStore(plain: prefs, secure: secure, travel: prefs), travelPrefs: prefs, imapStream: { NWImapStream() })
        platform = PhonePlatform(google: google, prefs: prefs)
        themeMode = prefs.themeMode
        travel.platform = platform
        travel.plannerStore = planner.store
        planner.platform = platform
        planner.google = google
        planner.tripHost = self
        planner.bundleId = env.bundleId
        planner.openAuthSession = { url, scheme in await AuthSessions.shared.open(url, scheme: scheme) }
    }

    var colorScheme: ColorScheme? { themeMode == "light" ? .light : themeMode == "dark" ? .dark : nil }
    func setTheme(_ m: String) { prefs.themeMode = m; themeMode = prefs.themeMode }

    func started() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        UIDevice.current.isBatteryMonitoringEnabled = true
        NotificationCenter.default.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in if let l = self?.platform.batteryLevel() { await self?.travel.group.onBattery(l) } }
        }
        Task { await planner.masterConfigOnStart() }
        BackgroundCheck.schedule()
    }

    /// A .kltrip file, a kltravel://setup link, or an OAuth redirect.
    func open(_ url: URL) {
        if url.isFileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let t = try? String(contentsOf: url, encoding: .utf8) { travel.receiveShared(t) }
            return
        }
        if url.scheme == "kltravel" { travel.receiveSetup(url.absoluteString) }
    }

    // TripHost: the Planner changes trips through Travel so every screen follows.
    func hostAddTrip(_ name: String, _ sheetUrl: String) { travel.addTrip(name, sheetUrl) }
    func hostDeleteTrip(_ sheetId: String) { if let t = prefs.trips().first(where: { Links.sheetId($0.sheetUrl) == sheetId }) { travel.deleteTrip(t.id) } }
    func hostSelectTrip(_ sheetId: String) { if let t = prefs.trips().first(where: { Links.sheetId($0.sheetUrl) == sheetId }) { travel.selectTrip(t.id) } }
    func hostSyncTravel() { travel.sync(silent: true) }
}

/// Background refresh (iOS decides how often, usually every 15 minutes or more): shared trips, flight changes, 5% battery.
enum BackgroundCheck {
    static func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: "com.kl.travel.refresh")
        r.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }
    @MainActor static func run() async {
        let app = AppState()
        let t = app.travel
        if SharedCheck.backgroundDue(app.prefs, sharedCheckMin: app.prefs.sharedCheckMin, now: SheetRepository.nowMs()) {
            SharedCheck.markBackground(app.prefs, now: SheetRepository.nowMs())
            for id in app.prefs.sharedTripIds() {
                if case .success(let s) = await t.repo.sync(id), s.changed {
                    let name = app.prefs.trips().first { $0.id == id }?.name ?? "A shared trip"
                    app.platform.notify(id: "shared_\(id)", title: "\(name) was updated", body: "\(app.prefs.sharedSender(id)) changed the plan.", itemId: nil)
                }
            }
        }
        if app.prefs.alertsEnabled && app.prefs.flightKey.isNotBlank {
            let now = LocalDateTime.now()
            for f in t.items where f.isFlight && f.flight.isNotBlank {
                guard let s = f.start, (-120...(36 * 60)).contains(LocalDateTime.minutesBetween(now, s)) else { continue }
                _ = try? await FlightUpdater.refresh(app.prefs, f, notify: { title, body in app.platform.notify(id: "flight_\(f.id)", title: title, body: body, itemId: f.id) })
            }
        }
        if let sheet = SheetLinks.extractSheetId(app.prefs.sheetUrl) {
            _ = try? await LowAlert.lowBatteryInBackground(app.prefs, t.group.store, sheet, me: t.group.me(), level: app.platform.batteryLevel())
        }
        app.platform.refreshWidget()
    }
}
