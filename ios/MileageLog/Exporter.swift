import Foundation

enum Exporter {
    static func write(_ name: String, _ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func base(_ t: Trip) -> String { "trip-" + Fmt.fileStamp(t.startedAt) }

    private static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func q(_ s: String) -> String {
        s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" })
            ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            : s
    }

    static func gpx(_ t: Trip) -> Data {
        var out = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Mileage Log" xmlns="http://www.topografix.com/GPX/1/1">
        <metadata><name>\(xml(t.purpose + " - " + Fmt.date(t.startedAt)))</name><desc>\(xml("\(Fmt.miles(t.meters)) mi; drive time \(Fmt.dur(t.movingMs)); \(t.notes); sha256 \(t.hash ?? "")"))</desc><time>\(Fmt.iso(t.startedAt))</time></metadata>
        <trk><name>\(xml(t.id))</name>

        """
        var seg = Int.min
        for p in t.points {
            if p.g != seg {
                if seg != Int.min { out += "</trkseg>\n" }
                out += "<trkseg>\n"
                seg = p.g
            }
            var pt = "<trkpt lat=\"\(p.la)\" lon=\"\(p.lo)\">"
            if let al = p.al { pt += "<ele>\(al)</ele>" }
            pt += "<time>\(Fmt.iso(p.t))</time><desc>accuracy \(p.a ?? 0) m"
            if let s = p.s { pt += ", speed \(s) m/s" }
            pt += "</desc></trkpt>\n"
            out += pt
        }
        if seg != Int.min { out += "</trkseg>\n" }
        out += "</trk>\n</gpx>\n"
        return Data(out.utf8)
    }

    static func csv(_ t: Trip) -> Data {
        let hs = Integrity.chain(t).hashes
        var out = "trip_id,timestamp_utc,unix_ms,latitude,longitude,accuracy_m,altitude_m,speed_mph,segment,heartbeat,chain_hash\n"
        for (i, p) in t.points.enumerated() {
            let cols: [String] = [
                t.id, Fmt.iso(p.t), String(p.t), String(p.la), String(p.lo),
                p.a.map { String($0) } ?? "", p.al.map { String($0) } ?? "",
                p.s.map { String(format: "%.1f", $0 * 2.23694) } ?? "",
                String(p.g), p.hb == 1 ? "1" : "0", hs[i]
            ]
            out += cols.joined(separator: ",") + "\n"
        }
        return Data(out.utf8)
    }

    /// Same format as the web app's "JSON (verifiable)" export: each point carries its chain hash `h`.
    static func json(_ t: Trip) throws -> Data {
        let hs = Integrity.chain(t).hashes
        let enc = try JSONEncoder().encode(t)
        guard var obj = try JSONSerialization.jsonObject(with: enc) as? [String: Any],
              var pts = obj["points"] as? [[String: Any]] else {
            throw CocoaError(.coderInvalidValue)
        }
        for i in pts.indices where i < hs.count { pts[i]["h"] = hs[i] }
        obj["points"] = pts
        obj["startedAtUtc"] = Fmt.iso(t.startedAt)
        obj["endedAtUtc"] = Fmt.iso(t.endedAt ?? t.startedAt)
        obj["miles"] = (t.meters / 1609.344 * 1000).rounded() / 1000
        let wrap: [String: Any] = [
            "format": "mileage-log/1",
            "exportedAt": Fmt.iso(Fmt.nowMs),
            "hashScheme": "h0=sha256('trip|'+id+'|'+startedAt); hN=sha256(h(N-1)+'|'+t,lat(7dp),lon(7dp),acc(1dp),alt(1dp),speed(2dp),segment,heartbeat)",
            "trip": obj
        ]
        return try JSONSerialization.data(withJSONObject: wrap, options: [.prettyPrinted, .sortedKeys])
    }

    static func logCSV(_ trips: [Trip]) -> Data {
        var out = "date,start_utc,end_utc,start_local,end_local,start_lat,start_lon,end_lat,end_lon,miles,drive_time,recording_time,purpose,notes,gps_points,trip_id,sha256\n"
        for t in trips.sorted(by: { $0.startedAt < $1.startedAt }) {
            guard let a = t.points.first, let b = t.points.last else { continue }
            let end = t.endedAt ?? b.t
            let cols: [String] = [
                Fmt.shortDate(t.startedAt), Fmt.iso(t.startedAt), Fmt.iso(end),
                Fmt.time(t.startedAt), Fmt.time(end),
                String(a.la), String(a.lo), String(b.la), String(b.lo),
                String(format: "%.2f", t.meters / 1609.344), Fmt.dur(t.movingMs), Fmt.dur(t.activeMs),
                t.purpose, t.notes, String(t.points.count), t.id, t.hash ?? ""
            ]
            out += cols.map(q).joined(separator: ",") + "\n"
        }
        return Data(out.utf8)
    }

    static func backup(_ trips: [Trip]) throws -> Data {
        struct Backup: Encodable { let format: String; let exportedAt: String; let trips: [Trip] }
        return try JSONEncoder().encode(Backup(format: "mileage-log-backup/1", exportedAt: Fmt.iso(Fmt.nowMs), trips: trips))
    }
}
