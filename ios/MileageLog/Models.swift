import Foundation
import CryptoKit
import CoreLocation
import MapKit

enum Purpose: String, CaseIterable, Identifiable {
    case business = "Business", personal = "Personal", medical = "Medical"
    case charity = "Charity", commute = "Commute", other = "Other"
    var id: String { rawValue }
}

/// One GPS fix. Key names match the web app's export format so files move between them.
struct GPSPoint: Codable, Hashable {
    var t: Int64        // unix time, milliseconds
    var la: Double      // latitude (7 dp)
    var lo: Double      // longitude (7 dp)
    var a: Double?      // horizontal accuracy, metres
    var al: Double?     // altitude, metres
    var s: Double?      // speed, m/s
    var g: Int          // segment (increments after each pause)
    var hb: Int?        // 1 = heartbeat point (kept for timing, no distance added)

    enum CodingKeys: String, CodingKey { case t, la, lo, a, al, s, g, hb }

    var coordinate: CLLocationCoordinate2D { .init(latitude: la, longitude: lo) }
}

extension GPSPoint {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        t = try c.looseInt64(.t)
        la = try c.decode(Double.self, forKey: .la)
        lo = try c.decode(Double.self, forKey: .lo)
        a = try c.decodeIfPresent(Double.self, forKey: .a)
        al = try c.decodeIfPresent(Double.self, forKey: .al)
        s = try c.decodeIfPresent(Double.self, forKey: .s)
        g = try c.decodeIfPresent(Int.self, forKey: .g) ?? 0
        hb = try c.decodeIfPresent(Int.self, forKey: .hb)
    }
}

struct Trip: Codable, Identifiable, Hashable {
    var id: String
    var status: String = "active"
    var startedAt: Int64
    var endedAt: Int64?
    var purpose: String
    var notes: String = ""
    var points: [GPSPoint] = []
    var meters: Double = 0
    var movingMs: Double = 0
    var activeMs: Double = 0
    var seg: Int = 0
    var rejected: Int = 0
    var device: String?
    var hash: String?

    enum CodingKeys: String, CodingKey {
        case id, status, startedAt, endedAt, purpose, notes, points, meters, movingMs, activeMs, seg, rejected, device, hash
    }

    static func new(purpose: Purpose, notes: String) -> Trip {
        let ms = Fmt.nowMs
        return Trip(id: "T" + String(ms, radix: 36).uppercased(), startedAt: ms,
                    purpose: purpose.rawValue, notes: notes, device: "Mileage Log iOS")
    }

    var start: Date { Fmt.d(startedAt) }

    var segments: [[CLLocationCoordinate2D]] {
        var out: [[CLLocationCoordinate2D]] = []
        var g = Int.min
        for p in points {
            if p.g != g { out.append([]); g = p.g }
            out[out.count - 1].append(p.coordinate)
        }
        return out
    }

    var mapRect: MKMapRect {
        guard let f = points.first else { return .world }
        var r = MKMapRect(origin: MKMapPoint(f.coordinate), size: MKMapSize(width: 0, height: 0))
        for p in points {
            r = r.union(MKMapRect(origin: MKMapPoint(p.coordinate), size: MKMapSize(width: 0, height: 0)))
        }
        let pad = max(r.width, r.height) * 0.15 + 400
        return r.insetBy(dx: -pad, dy: -pad)
    }
}

extension Trip {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "done"
        startedAt = try c.looseInt64(.startedAt)
        endedAt = try? c.looseInt64(.endedAt)
        purpose = try c.decodeIfPresent(String.self, forKey: .purpose) ?? "Other"
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        points = try c.decodeIfPresent([GPSPoint].self, forKey: .points) ?? []
        meters = try c.decodeIfPresent(Double.self, forKey: .meters) ?? 0
        movingMs = try c.decodeIfPresent(Double.self, forKey: .movingMs) ?? 0
        activeMs = try c.decodeIfPresent(Double.self, forKey: .activeMs) ?? 0
        seg = try c.decodeIfPresent(Int.self, forKey: .seg) ?? 0
        rejected = try c.decodeIfPresent(Int.self, forKey: .rejected) ?? 0
        device = try c.decodeIfPresent(String.self, forKey: .device)
        hash = try c.decodeIfPresent(String.self, forKey: .hash)
    }
}

extension KeyedDecodingContainer {
    func looseInt64(_ key: Key) throws -> Int64 {
        if let v = try? decode(Int64.self, forKey: key) { return v }
        return Int64(try decode(Double.self, forKey: key).rounded())
    }
}

/// SHA-256 hash chain over every GPS point. Same scheme as the web app, so either can verify the other's files.
enum Integrity {
    static func sha(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func fx(_ v: Double?, _ n: Int) -> String {
        guard let v else { return "" }
        return String(format: "%.\(n)f", v)
    }
    static func line(_ p: GPSPoint) -> String {
        [String(p.t), fx(p.la, 7), fx(p.lo, 7), fx(p.a, 1), fx(p.al, 1), fx(p.s, 2), String(p.g), p.hb == 1 ? "1" : "0"]
            .joined(separator: ",")
    }
    static func chain(_ t: Trip) -> (hashes: [String], final: String) {
        var h = sha("trip|\(t.id)|\(t.startedAt)")
        var hs: [String] = []
        hs.reserveCapacity(t.points.count)
        for p in t.points {
            h = sha(h + "|" + line(p))
            hs.append(h)
        }
        return (hs, h)
    }
    static func hav(_ a: GPSPoint, _ b: GPSPoint) -> Double {
        let R = 6371008.8, r = Double.pi / 180
        let dA = (b.la - a.la) * r, dO = (b.lo - a.lo) * r
        let x = pow(sin(dA / 2), 2) + cos(a.la * r) * cos(b.la * r) * pow(sin(dO / 2), 2)
        return 2 * R * asin(min(1, sqrt(x)))
    }
    static func distance(_ pts: [GPSPoint]) -> Double {
        var m = 0.0
        if pts.count > 1 {
            for i in 1..<pts.count where pts[i].g == pts[i - 1].g && pts[i].hb != 1 {
                m += hav(pts[i - 1], pts[i])
            }
        }
        return m
    }
    static func verify(_ t: Trip) -> Bool {
        t.hash == chain(t).final && abs(distance(t.points) - t.meters) < 1
    }
}

enum Fmt {
    static func d(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
    static var nowMs: Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }
    static func miles(_ m: Double) -> String {
        let v = m / 1609.344
        return String(format: v < 100 ? "%.2f" : "%.1f", v)
    }
    static func dur(_ ms: Double) -> String {
        let s = max(0, Int((ms / 1000).rounded())), h = s / 3600, m = s % 3600 / 60, x = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
    }
    static func date(_ ms: Int64) -> String {
        d(ms).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
    }
    static func shortDate(_ ms: Int64) -> String { d(ms).formatted(date: .numeric, time: .omitted) }
    static func time(_ ms: Int64) -> String { d(ms).formatted(date: .omitted, time: .standard) }
    static func timeShort(_ ms: Int64) -> String { d(ms).formatted(date: .omitted, time: .shortened) }
    static func dateTime(_ ms: Int64) -> String { "\(date(ms)), \(time(ms))" }
    static func iso(_ ms: Int64) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d(ms))
    }
    static func fileDay(_ ms: Int64) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d(ms))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func fileStamp(_ ms: Int64) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d(ms))
        return fileDay(ms) + String(format: "-%02d%02d", c.hour ?? 0, c.minute ?? 0)
    }
    static func coord(_ p: GPSPoint) -> String { String(format: "%.6f, %.6f", p.la, p.lo) }
}
