import UIKit
import MapKit

@MainActor
enum PDFReport {
    static let W: CGFloat = 612, H: CGFloat = 792, M: CGFloat = 44   // US Letter, points

    /// Builds a single-trip report (1 trip) or a combined report (2+ trips). Returns a temp file URL.
    static func make(trips: [Trip], perTrip: Bool) async -> URL? {
        let list = trips.filter { $0.points.count > 1 }.sorted { $0.startedAt < $1.startedAt }
        guard let first = list.first, let last = list.last else { return nil }

        var maps: [String: UIImage] = [:]
        if list.count == 1 || perTrip {
            for t in list {
                if let img = await mapImage(t, size: CGSize(width: W - 2 * M, height: 230)) { maps[t.id] = img }
            }
        }
        var ok: [String: Bool] = [:]
        for t in list { ok[t.id] = Integrity.verify(t) }

        // Two passes so every footer can say "Page X of Y".
        let pass1 = render(list, perTrip, maps, ok, total: nil)
        let pass2 = render(list, perTrip, maps, ok, total: pass1.pages)

        let name = list.count == 1
            ? Exporter.base(first) + ".pdf"
            : "mileage-report_\(Fmt.fileDay(first.startedAt))_to_\(Fmt.fileDay(last.startedAt)).pdf"
        return try? Exporter.write(name, pass2.data)
    }

    private static func render(_ list: [Trip], _ perTrip: Bool, _ maps: [String: UIImage],
                               _ ok: [String: Bool], total: Int?) -> (data: Data, pages: Int) {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextCreator as String: "Mileage Log",
                               kCGPDFContextTitle as String: "Mileage report"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: W, height: H), format: format)
        var pages = 0
        let data = renderer.pdfData { ctx in
            let w = PDFWriter(ctx: ctx, total: total)
            if list.count == 1 {
                w.tripPage(list[0], ok: ok[list[0].id] ?? false, map: maps[list[0].id])
            } else {
                w.summary(list, ok: ok)
                if perTrip {
                    for t in list { w.tripPage(t, ok: ok[t.id] ?? false, map: maps[t.id]) }
                }
            }
            pages = w.page
        }
        return (data, pages)
    }

    /// Real Apple Maps image with the route drawn on it.
    static func mapImage(_ t: Trip, size: CGSize) async -> UIImage? {
        guard let s = t.points.first, let e = t.points.last, t.points.count > 1 else { return nil }
        let opts = MKMapSnapshotter.Options()
        opts.mapRect = t.mapRect
        opts.size = size
        opts.pointOfInterestFilter = .excludingAll
        opts.traitCollection = UITraitCollection(userInterfaceStyle: .light)
        guard let snap = try? await MKMapSnapshotter(options: opts).start() else { return nil }

        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 2
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            snap.image.draw(at: .zero)
            let path = UIBezierPath()
            var prev: GPSPoint?
            for p in t.points {
                let c = snap.point(for: p.coordinate)
                if let q = prev, q.g == p.g { path.addLine(to: c) } else { path.move(to: c) }
                prev = p
            }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.lineWidth = 7
            UIColor.white.withAlphaComponent(0.85).setStroke()
            path.stroke()
            path.lineWidth = 4
            Theme.uiGreen.setStroke()
            path.stroke()
            dot(snap.point(for: s.coordinate), .systemGreen)
            dot(snap.point(for: e.coordinate), .systemRed)
        }
    }

    static func dot(_ c: CGPoint, _ color: UIColor) {
        let p = UIBezierPath(ovalIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12))
        color.setFill()
        UIColor.white.setStroke()
        p.lineWidth = 2
        p.fill()
        p.stroke()
    }
}

@MainActor
final class PDFWriter {
    struct Col {
        let title: String
        let w: CGFloat
        var right = false
    }

    let ctx: UIGraphicsPDFRendererContext
    let total: Int?
    var page = 0
    var y: CGFloat = 0
    let W = PDFReport.W, H = PDFReport.H, M = PDFReport.M
    var CW: CGFloat { W - 2 * M }
    let green = Theme.uiGreen
    let light = UIColor(red: 0.93, green: 0.95, blue: 0.93, alpha: 1)
    let rule = UIColor(white: 0.87, alpha: 1)
    let generated = "Generated \(Date().formatted(date: .abbreviated, time: .shortened)) by Mileage Log from on-device GPS records"

    init(ctx: UIGraphicsPDFRendererContext, total: Int?) {
        self.ctx = ctx
        self.total = total
    }

    // MARK: primitives

    func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont { .systemFont(ofSize: size, weight: weight) }
    func mono(_ size: CGFloat) -> UIFont { .monospacedSystemFont(ofSize: size, weight: .regular) }

    func measure(_ s: String, w: CGFloat, _ f: UIFont) -> CGFloat {
        ceil((s as NSString).boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading],
                                          attributes: [.font: f], context: nil).height)
    }

    @discardableResult
    func draw(_ s: String, x: CGFloat, y: CGFloat, w: CGFloat, _ f: UIFont,
              color: UIColor = .black, align: NSTextAlignment = .left) -> CGFloat {
        let h = measure(s, w: w, f)
        let ps = NSMutableParagraphStyle()
        ps.alignment = align
        ps.lineBreakMode = .byWordWrapping
        (s as NSString).draw(with: CGRect(x: x, y: y, width: w, height: h + 2),
                             options: [.usesLineFragmentOrigin, .usesFontLeading],
                             attributes: [.font: f, .foregroundColor: color, .paragraphStyle: ps], context: nil)
        return h
    }

    func fill(_ r: CGRect, _ c: UIColor, radius: CGFloat = 0) {
        c.setFill()
        UIBezierPath(roundedRect: r, cornerRadius: radius).fill()
    }

    func hline(_ yy: CGFloat, _ c: UIColor) {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: M, y: yy))
        p.addLine(to: CGPoint(x: W - M, y: yy))
        p.lineWidth = 0.5
        c.setStroke()
        p.stroke()
    }

    func newPage() {
        ctx.beginPage()
        page += 1
        y = 54
        let foot = total.map { "Page \(page) of \($0)" } ?? "Page \(page)"
        draw(generated, x: M, y: H - 30, w: CW - 90, font(7.5), color: .gray)
        draw(foot, x: W - M - 90, y: H - 30, w: 90, font(7.5), color: .gray, align: .right)
    }

    func room(_ h: CGFloat) {
        if y + h > H - 50 { newPage() }
    }

    // MARK: blocks

    func header(_ title: String, _ sub: String) {
        newPage()
        fill(CGRect(x: 0, y: 0, width: W, height: 70), green)
        let b = UIBezierPath(roundedRect: CGRect(x: 8, y: 8, width: W - 16, height: 54), cornerRadius: 6)
        b.lineWidth = 1.5
        UIColor.white.setStroke()
        b.stroke()
        draw(title, x: M, y: 17, w: CW, font(19, .bold), color: .white)
        let s = sub.count > 95 ? String(sub.prefix(94)) + "…" : sub
        draw(s, x: M, y: 43, w: CW, font(10), color: .white)
        y = 92
    }

    func boxes(_ items: [(String, String)]) {
        let gap: CGFloat = 10
        let n = CGFloat(items.count)
        let bw = (CW - gap * (n - 1)) / n
        for (i, it) in items.enumerated() {
            let x = M + CGFloat(i) * (bw + gap)
            fill(CGRect(x: x, y: y, width: bw, height: 50), light, radius: 5)
            draw(it.0, x: x + 10, y: y + 8, w: bw - 20, font(8.5), color: .darkGray)
            draw(it.1, x: x + 10, y: y + 22, w: bw - 20, font(16, .bold))
        }
        y += 64
    }

    func kv(_ rows: [(String, String, Bool)]) {
        let lw: CGFloat = 140
        for (k, v, isMono) in rows {
            let vf = isMono ? mono(8.5) : font(9.5, .semibold)
            let h = max(measure(k, w: lw - 8, font(9.5)), measure(v, w: CW - lw, vf))
            room(h + 12)
            draw(k, x: M, y: y, w: lw - 8, font(9.5), color: .darkGray)
            draw(v, x: M + lw, y: y, w: CW - lw, vf)
            hline(y + h + 5, rule)
            y += h + 12
        }
        y += 6
    }

    func h2(_ title: String, note: String? = nil) {
        room(70)
        draw(title, x: M, y: y, w: CW, font(12.5, .bold))
        if let note { draw(note, x: M, y: y + 3, w: CW, font(8), color: .gray, align: .right) }
        y += 22
    }

    func table(_ cols: [Col], _ rows: [[String]], boldLast: Bool = false) {
        let f = font(8.5), fb = font(8.5, .bold)
        func head() {
            fill(CGRect(x: M, y: y, width: CW, height: 17), UIColor(red: 0.91, green: 0.93, blue: 0.9, alpha: 1))
            var x = M
            for c in cols {
                draw(c.title, x: x + 5, y: y + 3, w: c.w - 10, fb, color: .darkGray, align: c.right ? .right : .left)
                x += c.w
            }
            y += 21
        }
        room(44)
        head()
        for (i, r) in rows.enumerated() {
            let bold = boldLast && i == rows.count - 1
            let ff = bold ? fb : f
            let h = zip(cols, r).map { measure($0.1, w: $0.0.w - 10, ff) }.max() ?? 10
            if y + h + 8 > H - 50 {
                newPage()
                head()
            }
            var x = M
            for (c, s) in zip(cols, r) {
                draw(s, x: x + 5, y: y, w: c.w - 10, ff, align: c.right ? .right : .left)
                x += c.w
            }
            hline(y + h + 3, bold ? .gray : rule)
            y += h + 8
        }
        y += 8
    }

    func route(_ t: Trip, map: UIImage?, height hh: CGFloat) {
        let rect = CGRect(x: M, y: y, width: CW, height: hh)
        if let map {
            let g = ctx.cgContext
            g.saveGState()
            UIBezierPath(roundedRect: rect, cornerRadius: 6).addClip()
            map.draw(in: rect)
            g.restoreGState()
        } else {
            schematic(t, rect)
        }
        let b = UIBezierPath(roundedRect: rect, cornerRadius: 6)
        b.lineWidth = 0.75
        UIColor(white: 0.8, alpha: 1).setStroke()
        b.stroke()
        y += hh + 16
    }

    /// Fallback route drawing if the map snapshot isn't available (e.g. offline).
    func schematic(_ t: Trip, _ r: CGRect) {
        fill(r, UIColor(red: 0.96, green: 0.97, blue: 0.96, alpha: 1), radius: 6)
        let P = t.points
        guard P.count > 1 else { return }
        let las = P.map(\.la), los = P.map(\.lo)
        let minLa = las.min() ?? 0, maxLa = las.max() ?? 0, minLo = los.min() ?? 0, maxLo = los.max() ?? 0
        let k = cos((minLa + maxLa) / 2 * Double.pi / 180)
        let sx = max((maxLo - minLo) * k, 1e-5), sy = max(maxLa - minLa, 1e-5)
        let rw = Double(r.width), rh = Double(r.height)
        let s = min((rw - 40) / sx, (rh - 40) / sy)
        let ox = Double(r.minX) + (rw - sx * s) / 2
        let oy = Double(r.maxY) - (rh - sy * s) / 2
        func pt(_ p: GPSPoint) -> CGPoint { CGPoint(x: ox + (p.lo - minLo) * k * s, y: oy - (p.la - minLa) * s) }
        let path = UIBezierPath()
        var prev: GPSPoint?
        for p in P {
            if let q = prev, q.g == p.g { path.addLine(to: pt(p)) } else { path.move(to: pt(p)) }
            prev = p
        }
        path.lineWidth = 2.4
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        green.setStroke()
        path.stroke()
        if let a = P.first, let b = P.last {
            PDFReport.dot(pt(a), .systemGreen)
            PDFReport.dot(pt(b), .systemRed)
        }
    }

    // MARK: pages

    func tripPage(_ t: Trip, ok: Bool, map: UIImage?) {
        let P = t.points
        guard let s = P.first, let e = P.last else { return }
        let end = t.endedAt ?? e.t
        header("Trip report – \(Fmt.date(t.startedAt))", t.purpose + (t.notes.isEmpty ? "" : "  |  " + t.notes))
        boxes([("Distance", Fmt.miles(t.meters) + " mi"), ("Drive time", Fmt.dur(t.movingMs)),
               ("Start", Fmt.timeShort(t.startedAt)), ("End", Fmt.timeShort(end))])
        route(t, map: map, height: 230)

        let avg = t.movingMs > 0 ? t.meters / (t.movingMs / 1000) * 2.23694 : 0
        let top = (P.compactMap(\.s).max() ?? 0) * 2.23694
        kv([
            ("Purpose", t.purpose, false),
            ("Notes", t.notes.isEmpty ? "–" : t.notes, false),
            ("Start time", "\(Fmt.dateTime(t.startedAt))   (UTC \(Fmt.iso(t.startedAt)))", false),
            ("End time", "\(Fmt.dateTime(end))   (UTC \(Fmt.iso(end)))", false),
            ("Start GPS", "\(Fmt.coord(s))   (accuracy ±\(Int((s.a ?? 0).rounded())) m)", false),
            ("End GPS", "\(Fmt.coord(e))   (accuracy ±\(Int((e.a ?? 0).rounded())) m)", false),
            ("Distance", "\(Fmt.miles(t.meters)) mi (\(String(format: "%.2f", t.meters / 1000)) km), measured point-to-point from GPS", false),
            ("Drive / recording time", "\(Fmt.dur(t.movingMs)) moving  /  \(Fmt.dur(t.activeMs)) recorded", false),
            ("Speed", String(format: "%.1f mph average while moving, %.0f mph top (GPS)", avg, top), false),
            ("GPS points", "\(P.count) recorded" + (t.rejected > 0 ? ", \(t.rejected) low-accuracy fixes discarded" : ""), false),
            ("Integrity", ok ? "Verified: SHA-256 hash chain matches every recorded GPS point and timestamp"
                             : "WARNING: recorded GPS data does not match its hash", false),
            ("Trip ID", t.id, true),
            ("SHA-256", t.hash ?? "", true),
        ])

        let n = min(40, P.count)
        var idx: [Int] = []
        for i in 0..<n {
            let j = n == 1 ? 0 : Int((Double(i) * Double(P.count - 1) / Double(n - 1)).rounded())
            if idx.last != j { idx.append(j) }
        }
        h2("GPS checkpoints", note: P.count > idx.count
           ? "\(idx.count) of \(P.count) points shown; full log in CSV/JSON export"
           : "All recorded points")
        table([Col(title: "#", w: 34, right: true), Col(title: "Local time", w: 96), Col(title: "UTC timestamp", w: 146),
               Col(title: "Latitude", w: 72, right: true), Col(title: "Longitude", w: 78, right: true),
               Col(title: "± m", w: 44, right: true), Col(title: "mph", w: 54, right: true)],
              idx.map { i in
                  let p = P[i]
                  return ["\(i + 1)", Fmt.time(p.t), Fmt.iso(p.t),
                          String(format: "%.6f", p.la), String(format: "%.6f", p.lo),
                          p.a.map { String(Int($0.rounded())) } ?? "–",
                          p.s.map { String(Int(($0 * 2.23694).rounded())) } ?? "–"]
              })
    }

    func summary(_ list: [Trip], ok: [String: Bool]) {
        guard let first = list.first, let last = list.last else { return }
        let totalM = list.reduce(0) { $0 + $1.meters }
        let totalD = list.reduce(0) { $0 + $1.movingMs }
        let bizM = list.filter { $0.purpose == "Business" }.reduce(0) { $0 + $1.meters }

        header("Mileage report", "\(Fmt.date(first.startedAt)) to \(Fmt.date(last.startedAt))  |  \(list.count) trips")
        boxes([("Trips", "\(list.count)"), ("Total miles", Fmt.miles(totalM)),
               ("Drive time", Fmt.dur(totalD)), ("Business miles", Fmt.miles(bizM))])

        var order: [String] = []
        var byN: [String: Int] = [:], byM: [String: Double] = [:], byD: [String: Double] = [:]
        for t in list {
            if byN[t.purpose] == nil { order.append(t.purpose) }
            byN[t.purpose, default: 0] += 1
            byM[t.purpose, default: 0] += t.meters
            byD[t.purpose, default: 0] += t.movingMs
        }
        h2("By purpose")
        table([Col(title: "Purpose", w: 224), Col(title: "Trips", w: 100, right: true),
               Col(title: "Miles", w: 100, right: true), Col(title: "Drive time", w: 100, right: true)],
              order.map { k in [k, "\(byN[k] ?? 0)", Fmt.miles(byM[k] ?? 0), Fmt.dur(byD[k] ?? 0)] })

        h2("Trip log", note: "Coordinates are GPS start and end points")
        func c5(_ p: GPSPoint?) -> String { p.map { String(format: "%.5f, %.5f", $0.la, $0.lo) } ?? "–" }
        var rows: [[String]] = list.map { t in
            [Fmt.shortDate(t.startedAt),
             "\(Fmt.timeShort(t.startedAt)) – \(Fmt.timeShort(t.endedAt ?? t.startedAt))",
             c5(t.points.first), c5(t.points.last),
             t.purpose + (t.notes.isEmpty ? "" : ": " + t.notes),
             Fmt.miles(t.meters), Fmt.dur(t.movingMs)]
        }
        rows.append(["Total", "", "", "", "\(list.count) trips", Fmt.miles(totalM), Fmt.dur(totalD)])
        table([Col(title: "Date", w: 62), Col(title: "Time", w: 80), Col(title: "From (GPS)", w: 90),
               Col(title: "To (GPS)", w: 90), Col(title: "Purpose / notes", w: 106),
               Col(title: "Miles", w: 44, right: true), Col(title: "Drive", w: 52, right: true)],
              rows, boldLast: true)

        let bad = list.filter { !(ok[$0.id] ?? false) }
        room(30)
        let msg = bad.isEmpty
            ? "Integrity: all \(list.count) trips verified against their SHA-256 GPS hash chains."
            : "WARNING: \(bad.count) trip(s) failed the integrity check: " + bad.map(\.id).joined(separator: ", ")
        draw(msg, x: M, y: y, w: CW, font(9.5, .bold), color: bad.isEmpty ? green : .systemRed)
        y += 24
    }
}
