import Foundation
import CoreLocation
import UIKit
import UserNotifications
import AudioToolbox

struct TrackPoint: Codable {
    var lat: Double
    var lon: Double
    var t: Date
    var acc: Double
    var xt: Double
    var along: Double
    var scored: Bool
}

struct Session: Codable {
    var line: LineDef?
    var points: [TrackPoint] = []
    var running = false
    var maxDev: Double = 0
    var scored = 0
    var inBand = 0
}

struct Draft {
    var start: Coord?
    var useEnd = false
    var bearing: Double = 270
    var lengthKm: Double = 30
    var end: Coord?
}

final class LineupStore: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var session = Session()
    @Published var location: CLLocation?
    @Published var heading: Double?
    @Published var auth: CLAuthorizationStatus = .notDetermined
    @Published var reducedAccuracy = false
    @Published var draft = Draft()
    @Published private(set) var lineSamples: [CLLocationCoordinate2D] = []
    @Published private(set) var band25: [CLLocationCoordinate2D] = []
    @Published private(set) var band100: [CLLocationCoordinate2D] = []
    @Published private(set) var displayTrack: [CLLocationCoordinate2D] = []

    @Published var alertThreshold: Double { didSet { defaults.set(alertThreshold, forKey: "alert") } }
    @Published var batterySaver: Bool { didSet { defaults.set(batterySaver, forKey: "saver"); applyAccuracy() } }
    @Published var keepAwake: Bool { didSet { defaults.set(keepAwake, forKey: "awake2"); applyIdle() } }
    @Published var maxAccuracy: Double { didSet { defaults.set(maxAccuracy, forKey: "maxacc") } }
    @Published var hybridMap: Bool { didSet { defaults.set(hybridMap, forKey: "hybrid") } }

    private let defaults = UserDefaults.standard
    private let manager = CLLocationManager()
    private let saveQueue = DispatchQueue(label: "lineup.save")
    private var backgroundSession: CLBackgroundActivitySession?
    private var outside = false
    private var lastAlert = Date.distantPast
    private var unsaved = 0

    override init() {
        let d = UserDefaults.standard
        alertThreshold = d.object(forKey: "alert") as? Double ?? 20
        batterySaver = d.object(forKey: "saver") as? Bool ?? false
        // Off by default: tracking works with the screen locked, and a lit screen all day drains the battery.
        keepAwake = d.object(forKey: "awake2") as? Bool ?? false
        maxAccuracy = d.object(forKey: "maxacc") as? Double ?? 30
        hybridMap = d.object(forKey: "hybrid") as? Bool ?? false
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        manager.headingFilter = 3
        applyAccuracy()
        auth = manager.authorizationStatus
        reducedAccuracy = manager.accuracyAuthorization == .reducedAccuracy
        load()

        if ProcessInfo.processInfo.arguments.contains("-demoLine") {
            // Used only by the automated simulator test.
            session = Session(line: LineDef(start: Coord(lat: 53.7611, lon: -0.3650), bearing: 295, length: 52_000))
            displayTrack = []
            rebuildGeometry()
            save()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.start() }
        } else if session.running {
            // The app was closed or killed by iOS mid-walk: carry on recording.
            resumeTracking()
        }
    }

    // MARK: - Permissions and updates

    func begin() {
        auth = manager.authorizationStatus
        if auth == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        startUpdates()
        applyIdle()
    }

    private func startUpdates() {
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() {
            manager.startUpdatingHeading()
        }
    }

    func requestAlways() {
        manager.requestAlwaysAuthorization()
    }

    func scene(active: Bool) {
        if active {
            startUpdates()
            applyIdle()
        } else {
            manager.stopUpdatingHeading()
            if !session.running {
                manager.stopUpdatingLocation()
            }
            save()
        }
    }

    var authText: String {
        switch auth {
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "While using the app"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked yet"
        @unknown default: return "Unknown"
        }
    }

    private func applyAccuracy() {
        manager.desiredAccuracy = batterySaver ? kCLLocationAccuracyNearestTenMeters : kCLLocationAccuracyBest
        manager.distanceFilter = batterySaver ? 15 : 3
    }

    private func applyIdle() {
        UIApplication.shared.isIdleTimerDisabled = keepAwake && session.running
    }

    // MARK: - Line

    func applyDraft() {
        guard let s = draft.start else { return }
        if draft.useEnd {
            guard let e = draft.end else { return }
            let len = Geo.distance(s.cl, e.cl)
            guard len > 10 else { return }
            setLine(LineDef(start: s, bearing: Geo.bearing(s.cl, e.cl), length: len))
        } else {
            guard draft.bearing.isFinite, draft.lengthKm.isFinite else { return }
            let km = min(5000, max(0.1, draft.lengthKm))
            setLine(LineDef(start: s, bearing: Geo.normalise(draft.bearing), length: km * 1000))
        }
    }

    /// Fill the setup form from the current line, or from the current location when there is no line.
    func prefillDraft() {
        if let l = session.line {
            draft.start = l.start
            draft.bearing = (l.bearing * 10).rounded() / 10
            draft.lengthKm = (l.length / 100).rounded() / 10
            draft.end = l.end
        } else if draft.start == nil, let c = location?.coordinate {
            draft.start = Coord(c)
        }
    }

    private func setLine(_ l: LineDef) {
        if session.running { stop() }
        session = Session(line: l)
        displayTrack = []
        rebuildGeometry()
        save()
    }

    private func rebuildGeometry() {
        guard let l = session.line else {
            lineSamples = []
            band25 = []
            band100 = []
            return
        }
        lineSamples = l.samples()
        band25 = l.band(25)
        band100 = l.band(100)
    }

    var current: (xt: Double, along: Double)? {
        guard let l = session.line, let loc = location else { return nil }
        return l.position(loc.coordinate)
    }

    var turnHint: String? {
        guard let h = heading, let l = session.line, let r = current else { return nil }
        let target = l.localBearing(at: max(0, r.along))
        let diff = Geo.angleDiff(target, h)
        let b = Int(target.rounded())
        if abs(diff) < 5 { return "Facing along the line (\(b)°)" }
        return "Turn \(Int(abs(diff).rounded()))° \(diff > 0 ? "right" : "left") to face the line (\(b)°)"
    }

    // MARK: - Recording

    func start() {
        guard session.line != nil else { return }
        if auth != .authorizedAlways { manager.requestAlwaysAuthorization() }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        session.running = true
        outside = false
        resumeTracking()
        save()
    }

    private func resumeTracking() {
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        if backgroundSession == nil {
            backgroundSession = CLBackgroundActivitySession()
        }
        // Lets iOS relaunch the app and carry on if it gets killed in the background (needs "Always").
        if CLLocationManager.significantLocationChangeMonitoringAvailable() {
            manager.startMonitoringSignificantLocationChanges()
        }
        manager.startUpdatingLocation()
        applyIdle()
    }

    func stop() {
        session.running = false
        manager.allowsBackgroundLocationUpdates = false
        manager.stopMonitoringSignificantLocationChanges()
        backgroundSession?.invalidate()
        backgroundSession = nil
        applyIdle()
        save()
    }

    func resetTrack() {
        if session.running { stop() }
        session.points = []
        session.maxDev = 0
        session.scored = 0
        session.inBand = 0
        displayTrack = []
        save()
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        auth = m.authorizationStatus
        reducedAccuracy = m.accuracyAuthorization == .reducedAccuracy
        if auth == .authorizedWhenInUse || auth == .authorizedAlways {
            m.startUpdatingLocation()
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for loc in locations where loc.horizontalAccuracy >= 0 {
            location = loc
            guard session.running, let l = session.line else { continue }

            if let last = session.points.last,
               loc.timestamp.timeIntervalSince(last.t) < 2,
               Geo.distance(loc.coordinate, CLLocationCoordinate2D(latitude: last.lat, longitude: last.lon)) < 2 {
                continue
            }

            let r = l.position(loc.coordinate)
            guard r.xt.isFinite, r.along.isFinite else { continue }
            let good = loc.horizontalAccuracy <= maxAccuracy
            session.points.append(TrackPoint(lat: loc.coordinate.latitude,
                                             lon: loc.coordinate.longitude,
                                             t: loc.timestamp,
                                             acc: loc.horizontalAccuracy,
                                             xt: r.xt,
                                             along: r.along,
                                             scored: good))
            if good {
                session.scored += 1
                session.maxDev = max(session.maxDev, abs(r.xt))
                if abs(r.xt) < 25 { session.inBand += 1 }
                checkAlert(r.xt)
            }

            if let lastShown = displayTrack.last {
                if Geo.distance(lastShown, loc.coordinate) > 12 { displayTrack.append(loc.coordinate) }
            } else {
                displayTrack.append(loc.coordinate)
            }

            unsaved += 1
            if unsaved >= 15 { save() }
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        heading = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}

    // MARK: - Alerts

    private func checkAlert(_ xt: Double) {
        let a = abs(xt)
        if a > alertThreshold {
            let since = Date().timeIntervalSince(lastAlert)
            // First alert when you cross the threshold, then a reminder every minute while you stay out.
            if (!outside && since > 15) || (outside && since > 60) {
                lastAlert = Date()
                fireAlert(xt)
            }
            outside = true
        } else if outside && a < alertThreshold * 0.8 {
            outside = false
            if UIApplication.shared.applicationState == .active {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
    }

    private func fireAlert(_ xt: Double) {
        let side = xt > 0 ? "right" : "left"
        let fix = xt > 0 ? "left" : "right"
        let msg = "\(Int(abs(xt).rounded())) m \(side) of the line. Move \(fix)."
        if UIApplication.shared.applicationState == .active {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            AudioServicesPlaySystemSound(1005)
        } else {
            let c = UNMutableNotificationContent()
            c.title = "Off the line"
            c.body = msg
            c.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        }
    }

    // MARK: - Persistence

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("session.json")
    }

    func save() {
        unsaved = 0
        let snapshot = session
        let url = Self.fileURL
        saveQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let s = try? JSONDecoder().decode(Session.self, from: data) else { return }
        session = s
        var shown: [CLLocationCoordinate2D] = []
        for p in s.points {
            let c = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
            if let last = shown.last, Geo.distance(last, c) <= 12 { continue }
            shown.append(c)
        }
        displayTrack = shown
        rebuildGeometry()
    }

    // MARK: - Export

    func makeGPX() -> URL? {
        guard let first = session.points.first else { return nil }
        let iso = ISO8601DateFormatter()
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        s += "<gpx version=\"1.1\" creator=\"Lineup\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n"
        if let l = session.line {
            let e = l.end
            s += String(format: "<wpt lat=\"%.7f\" lon=\"%.7f\"><name>Line start</name></wpt>\n", l.start.lat, l.start.lon)
            s += String(format: "<wpt lat=\"%.7f\" lon=\"%.7f\"><name>Line end</name></wpt>\n", e.lat, e.lon)
        }
        s += "<trk><name>Lineup</name><trkseg>\n"
        for p in session.points {
            s += String(format: "<trkpt lat=\"%.7f\" lon=\"%.7f\">", p.lat, p.lon)
            s += "<time>\(iso.string(from: p.t))</time></trkpt>\n"
        }
        s += "</trkseg></trk>\n</gpx>\n"
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmm"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Lineup-\(f.string(from: first.t)).gpx")
        do {
            try s.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
