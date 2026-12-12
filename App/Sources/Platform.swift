import Foundation
import UIKit
import CoreLocation
import UserNotifications
import WidgetKit
import Vision
import Network
import Security
import AuthenticationServices
import KLTravelCore

// The iPhone side of everything KLTravelCore leaves to the platform.

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "5.16.0" }
    static func plist(_ key: String) -> String { (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespaces) }
    static var googleClientId: String { plist("GoogleIOSClientID") }
    static var redeemUrl: String { plist("GiveawayRedeemURL") }
    static var buildMapsKey: String? { let k = plist("MapsAPIKey"); return k.isEmpty ? nil : k }
    static var appGroup: String { plist("AppGroup").isEmpty ? "group.com.kl.travel" : plist("AppGroup") }
}

// MARK: Keychain

final class KeychainStore: SecretStore, @unchecked Sendable {
    let service: String
    init(service: String = "com.kl.travel") { self.service = service }
    /// False when the app has no Keychain entitlement (e.g. an unsigned simulator build).
    func isAvailable() -> Bool {
        let probe = "__probe__"
        set(probe, "1")
        defer { set(probe, nil) }
        return get(probe) == "1"
    }
    func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    func set(_ key: String, _ value: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard let value else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

// MARK: Sign-in pages

@MainActor
final class AuthSessions: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = AuthSessions()
    var current: ASWebAuthenticationSession?
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
    /// Opens [url] and returns the redirect, or nil when the person closed the page.
    func open(_ url: String, scheme: String) async -> String? {
        guard let u = URL(string: url) else { return nil }
        return await withCheckedContinuation { cont in
            let s = ASWebAuthenticationSession(url: u, callbackURLScheme: scheme) { cb, _ in cont.resume(returning: cb?.absoluteString) }
            s.presentationContextProvider = self
            s.prefersEphemeralWebBrowserSession = false
            current = s
            if !s.start() { cont.resume(returning: nil) }
        }
    }
}

// MARK: IMAP over TLS

final class NWImapStream: ImapStream, @unchecked Sendable {
    var conn: NWConnection?
    let queue = DispatchQueue(label: "imap")
    func open(host: String, port: Int, tls: Bool) async throws {
        let params: NWParameters = tls ? .tls : .tcp
        params.prohibitedInterfaceTypes = []
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(port)), using: params)
        conn = c
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var done = false
            c.stateUpdateHandler = { st in
                if done { return }
                switch st {
                case .ready: done = true; cont.resume()
                case .failed(let e): done = true; cont.resume(throwing: e)
                case .waiting(let e): done = true; c.cancel(); cont.resume(throwing: e)
                default: break
                }
            }
            c.start(queue: queue)
        }
    }
    func write(_ data: Data) async throws {
        guard let c = conn else { throw MailException("Not connected") }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            c.send(content: data, completion: .contentProcessed { e in if let e { cont.resume(throwing: e) } else { cont.resume() } })
        }
    }
    func read() async throws -> Data {
        guard let c = conn else { throw MailException("Not connected") }
        return try await withCheckedThrowingContinuation { cont in
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { d, _, complete, e in
                if let e { cont.resume(throwing: e) } else if let d, !d.isEmpty { cont.resume(returning: d) } else { cont.resume(returning: complete ? Data() : Data()) }
            }
        }
    }
    func close() { conn?.cancel(); conn = nil }
}

// MARK: Location

@MainActor
final class Locator: NSObject, CLLocationManagerDelegate {
    static let shared = Locator()
    let mgr = CLLocationManager()
    var waiting: [CheckedContinuation<CLLocation?, Never>] = []
    override init() { super.init(); mgr.delegate = self; mgr.desiredAccuracy = kCLLocationAccuracyBest }
    var allowed: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(mgr.authorizationStatus) }
    func ask() { if mgr.authorizationStatus == .notDetermined { mgr.requestWhenInUseAuthorization() } }
    func current() async -> CLLocation? {
        if !allowed { ask(); return nil }
        return await withCheckedContinuation { c in
            waiting.append(c); mgr.requestLocation()
            Task { try? await Task.sleep(nanoseconds: 10_000_000_000); self.finish(self.mgr.location) }
        }
    }
    func finish(_ l: CLLocation?) { let w = waiting; waiting = []; w.forEach { $0.resume(returning: l) } }
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) { Task { @MainActor in self.finish(l.last) } }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError e: Error) { Task { @MainActor in self.finish(m.location) } }
}

// MARK: The platform

@MainActor
final class PhonePlatform: TravelPlatform {
    let google: TokenSource
    let prefs: Prefs
    init(google: TokenSource, prefs: Prefs) { self.google = google; self.prefs = prefs }

    func currentLocation() async -> LocationFix? {
        guard let l = await Locator.shared.current() else { return nil }
        return LocationFix(l.coordinate.latitude, l.coordinate.longitude, l.horizontalAccuracy >= 0 ? Int(l.horizontalAccuracy) : nil)
    }
    func batteryLevel() -> Int? {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let l = UIDevice.current.batteryLevel
        return l < 0 ? nil : Int((l * 100).rounded())
    }
    func notify(id: String, title: String, body: String, itemId: String?) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        if let itemId { c.userInfo = ["item": itemId] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }
    func refreshWidget() { WidgetData.write(prefs: prefs); WidgetCenter.shared.reloadAllTimelines() }
    func recognizeText(_ image: URL) async -> String {
        guard let img = UIImage(contentsOfFile: image.path)?.cgImage else { return "" }
        return await withCheckedContinuation { cont in
            let req = VNRecognizeTextRequest { r, _ in
                let lines = (r.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
                cont.resume(returning: lines.joined(separator: "\n"))
            }
            req.recognitionLevel = .accurate; req.usesLanguageCorrection = false
            DispatchQueue.global().async {
                do { try VNImageRequestHandler(cgImage: img, orientation: .up).perform([req]) } catch { cont.resume(returning: "") }
            }
        }
    }
    func googleAccount() -> (String, String)? {
        guard google.signedIn else { return nil }
        let e = google.email
        return (e, e.substringBefore("@"))
    }
    func googleAccessToken() async throws -> String { try await google.accessToken() }
    var appVersion: String { AppInfo.version }
}

// MARK: Widget data (the widget reads this from the shared app group)

enum WidgetData {
    struct Next: Codable { let title: String; let when: String; let place: String; let tripName: String }
    static func write(prefs: Prefs) {
        guard let d = UserDefaults(suiteName: AppInfo.appGroup) else { return }
        let store = TravelStore(dir: AppEnvFactory.filesDir.appendingPathComponent("db"))
        let id = prefs.activeTripId
        let items = CheckoutTravel.build(prefs, store.events(id), store.hotels(id))
        let now = LocalDateTime.now()
        let next = items.first { !$0.skipped && $0.endKey > now }
        let n = next.map { Next(title: $0.title, when: Fmt.shortDay($0.date) + ($0.start.map { " · " + Fmt.clock($0) } ?? ""), place: $0.location, tripName: prefs.activeTrip()?.name ?? "") }
        d.set(try? JSONEncoder().encode(n), forKey: "nextUp")
    }
}

enum AppEnvFactory {
    static var filesDir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("KLTravel", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}
