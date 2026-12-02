import Foundation
import CoreLocation

/// Records GPS in the foreground AND background (screen off, other apps open).
@MainActor
final class Recorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var trip: Trip?
    @Published var running = false
    @Published var accuracy: Double?
    @Published var speed: Double?
    @Published var status = "GPS off — tap Start to begin"
    @Published var alert: String?
    @Published var lastSaved: String?
    @Published var purpose: Purpose = .business { didSet { trip?.purpose = purpose.rawValue } }
    @Published var notes = "" { didSet { trip?.notes = notes } }

    let store: TripStore
    private let lm = CLLocationManager()
    private var runStart: Date?
    private var session: CLBackgroundActivitySession?
    private var dirty = 0
    private var wantsStart = false

    init(store: TripStore) {
        self.store = store
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        lm.activityType = .automotiveNavigation
        lm.distanceFilter = 5
        lm.pausesLocationUpdatesAutomatically = false
        if let a = store.loadActive() {
            trip = a
            purpose = Purpose(rawValue: a.purpose) ?? .other
            notes = a.notes
            status = "Unfinished trip recovered — tap Resume or Stop"
        }
    }

    func elapsed(_ now: Date = .now) -> Double {
        guard let t = trip else { return 0 }
        return t.activeMs + (running ? now.timeIntervalSince(runStart ?? now) * 1000 : 0)
    }

    func start() {
        switch lm.authorizationStatus {
        case .notDetermined:
            wantsStart = true
            lm.requestWhenInUseAuthorization()
            return
        case .denied, .restricted:
            alert = "Location is off for Mileage Log. Open Settings → Mileage Log → Location and choose While Using the App or Always."
            return
        default: break
        }
        if trip == nil {
            trip = Trip.new(purpose: purpose, notes: notes)
            lastSaved = nil
        } else if let last = trip?.points.last, last.g == trip?.seg {
            trip?.seg += 1
        }
        running = true
        runStart = .now
        lm.allowsBackgroundLocationUpdates = true      // needs Background Modes → Location updates
        lm.showsBackgroundLocationIndicator = true
        session = CLBackgroundActivitySession()
        lm.startUpdatingLocation()
        status = "Finding GPS…"
        persist()
    }

    func pause() {
        guard running else { return }
        running = false
        if let rs = runStart { trip?.activeMs += Date.now.timeIntervalSince(rs) * 1000 }
        runStart = nil
        lm.stopUpdatingLocation()
        lm.allowsBackgroundLocationUpdates = false
        session?.invalidate()
        session = nil
        status = "Paused — GPS off"
        persist()
    }

    func stop() {
        pause()
        guard var t = trip else { return }
        trip = nil
        store.saveActive(nil)
        guard t.points.count >= 2 else {
            status = "Trip had no GPS points — discarded"
            return
        }
        t.status = "done"
        t.endedAt = t.points.last?.t
        t.purpose = purpose.rawValue
        t.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        t.hash = Integrity.chain(t).final
        store.upsert(t)
        lastSaved = "Saved \(Fmt.miles(t.meters)) mi trip"
        notes = ""
        status = "GPS off — tap Start to begin"
    }

    func persist() {
        dirty = 0
        store.saveActive(trip)
    }

    private func statusLine(_ t: Trip) -> String {
        "GPS ±\(Int(accuracy ?? 0)) m · \(t.points.count) points" + (t.rejected > 0 ? " · \(t.rejected) weak fixes skipped" : "")
    }

    private func handle(ms: Int64, lat: Double, lon: Double, acc: Double, alt: Double, vacc: Double, spd: Double, age: Double) {
        accuracy = acc >= 0 ? acc : nil
        speed = spd >= 0 ? spd : nil
        guard running, var t = trip else { return }
        if age > 30 { return }                                   // stale cached fix
        if acc < 0 || acc > 50 {
            t.rejected += 1
            trip = t
            status = "Weak GPS signal — waiting for a better fix"
            return
        }
        func r(_ v: Double, _ n: Double) -> Double { (v * n).rounded() / n }
        var p = GPSPoint(t: ms, la: r(lat, 1e7), lo: r(lon, 1e7), a: r(acc, 10),
                         al: vacc >= 0 ? r(alt, 10) : nil, s: spd >= 0 ? r(spd, 100) : nil,
                         g: t.seg, hb: nil)
        if let last = t.points.last, last.g == p.g {
            let d = Integrity.hav(last, p)
            let dt = Double(p.t - last.t)
            guard dt > 0 else { return }
            if d / (dt / 1000) > 70 {                            // > ~155 mph: GPS glitch
                t.rejected += 1
                trip = t
                return
            }
            if d < max(10, (p.a ?? 0) * 0.75) {                  // jitter while stopped
                guard dt >= 60000 else { status = statusLine(t); return }
                p.hb = 1
            } else {
                t.meters += d
                if dt < 120000 || d / (dt / 1000) > 1 { t.movingMs += dt }
            }
        }
        t.points.append(p)
        trip = t
        status = statusLine(t)
        dirty += 1
        if dirty >= 10 { persist() }
    }

    private func authChanged(_ s: CLAuthorizationStatus) {
        if wantsStart {
            if s == .authorizedWhenInUse || s == .authorizedAlways {
                wantsStart = false
                start()
            } else if s == .denied || s == .restricted {
                wantsStart = false
                alert = "Mileage Log needs location access to record trips. Turn it on in Settings."
            }
        }
    }

    private func failed(_ code: Int) {
        if code == CLError.Code.denied.rawValue {
            pause()
            alert = "Location access was turned off. Turn it on in Settings → Mileage Log → Location."
        } else if running {
            status = "GPS signal lost, retrying…"
        }
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.map { l in
            (ms: Int64((l.timestamp.timeIntervalSince1970 * 1000).rounded()),
             lat: l.coordinate.latitude, lon: l.coordinate.longitude,
             acc: l.horizontalAccuracy, alt: l.altitude, vacc: l.verticalAccuracy,
             spd: l.speed, age: -l.timestamp.timeIntervalSinceNow)
        }
        MainActor.assumeIsolated {
            for f in fixes {
                self.handle(ms: f.ms, lat: f.lat, lon: f.lon, acc: f.acc, alt: f.alt, vacc: f.vacc, spd: f.spd, age: f.age)
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        MainActor.assumeIsolated { self.authChanged(s) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let code = (error as NSError).code
        MainActor.assumeIsolated { self.failed(code) }
    }
}
