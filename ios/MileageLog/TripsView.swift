import SwiftUI
import MapKit
import UniformTypeIdentifiers

struct ShareItem: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct TripsView: View {
    @EnvironmentObject private var store: TripStore
    @State private var selection = Set<String>()
    @State private var perTrip = true
    @State private var share: ShareItem?
    @State private var busy = false
    @State private var importing = false
    @State private var message: String?

    enum Pick { case month, lastMonth, year, all }

    private var selected: [Trip] { store.trips.filter { selection.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                Section { totals }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            pick("This month", .month)
                            pick("Last month", .lastMonth)
                            pick("This year", .year)
                            pick("All", .all)
                            Button("Clear") { selection.removeAll() }.buttonStyle(.bordered)
                        }
                    }
                    Toggle("Include a page per trip", isOn: $perTrip)
                    Button {
                        exportSelected()
                    } label: {
                        HStack {
                            Label("Export PDF report", systemImage: "doc.richtext")
                            Spacer()
                            if busy {
                                ProgressView()
                            } else if !selection.isEmpty {
                                Text("\(selected.count) · \(Fmt.miles(selected.reduce(0) { $0 + $1.meters })) mi")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .font(.headline)
                    }
                    .disabled(selection.isEmpty || busy)
                } header: {
                    Text("Combine trips into one report")
                } footer: {
                    Text("Tap the circles to choose trips, or use a quick pick.")
                }

                Section("Trips") {
                    if store.trips.isEmpty {
                        Text("No trips yet. Record one from the Drive tab.").foregroundStyle(.secondary)
                    }
                    ForEach(store.trips) { t in
                        HStack(spacing: 12) {
                            Button {
                                if selection.contains(t.id) { selection.remove(t.id) } else { selection.insert(t.id) }
                            } label: {
                                Image(systemName: selection.contains(t.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .foregroundStyle(selection.contains(t.id) ? Theme.green : Color.secondary)
                            }
                            .buttonStyle(.borderless)
                            NavigationLink(value: t.id) { TripRow(trip: t) }
                        }
                    }
                    .onDelete { idx in
                        let ids = Set(idx.map { store.trips[$0].id })
                        store.delete(ids)
                        selection.subtract(ids)
                    }
                }
            }
            .navigationTitle("Trips")
            .navigationDestination(for: String.self) { TripDetailView(id: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { exportLog() } label: { Label("Export log (CSV)", systemImage: "tablecells") }
                        Button { backup() } label: { Label("Back up all trips", systemImage: "externaldrive") }
                        Button { importing = true } label: { Label("Import trips (JSON)", systemImage: "square.and.arrow.down") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(item: $share) { ShareSheet(items: $0.urls) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: true) { result in
                handleImport(result)
            }
            .alert("Mileage Log", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
        }
    }

    private var totals: some View {
        let cal = Calendar.current, now = Date()
        let wk = now.addingTimeInterval(-7 * 86400)
        let mo = cal.dateInterval(of: .month, for: now)?.start ?? now
        let yr = cal.dateInterval(of: .year, for: now)?.start ?? now
        func sum(_ f: (Trip) -> Bool) -> String {
            Fmt.miles(store.trips.filter(f).reduce(0) { $0 + $1.meters })
        }
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                tot("Last 7 days", sum { $0.start >= wk })
                tot("This month", sum { $0.start >= mo })
            }
            GridRow {
                tot("This year", sum { $0.start >= yr })
                tot("Business, this year", sum { $0.start >= yr && $0.purpose == "Business" })
            }
        }
        .padding(.vertical, 4)
    }

    private func tot(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value + " mi").font(.system(.title3, design: .monospaced).weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pick(_ title: String, _ p: Pick) -> some View {
        Button(title) {
            let cal = Calendar.current, now = Date()
            var start = Date.distantPast, end = Date.distantFuture
            switch p {
            case .month:
                if let iv = cal.dateInterval(of: .month, for: now) { start = iv.start; end = iv.end }
            case .lastMonth:
                if let prev = cal.date(byAdding: .month, value: -1, to: now),
                   let iv = cal.dateInterval(of: .month, for: prev) { start = iv.start; end = iv.end }
            case .year:
                if let iv = cal.dateInterval(of: .year, for: now) { start = iv.start; end = iv.end }
            case .all:
                break
            }
            selection = Set(store.trips.filter { $0.start >= start && $0.start < end }.map(\.id))
            if selection.isEmpty { message = "No trips in that range." }
        }
        .buttonStyle(.bordered)
    }

    private func exportSelected() {
        let list = selected
        busy = true
        Task {
            let url = await PDFReport.make(trips: list, perTrip: perTrip)
            busy = false
            if let url { share = ShareItem(urls: [url]) } else { message = "Couldn't build the PDF." }
        }
    }

    private func exportLog() {
        guard !store.trips.isEmpty else { message = "No trips to export yet."; return }
        if let u = try? Exporter.write("mileage-log.csv", Exporter.logCSV(store.trips)) { share = ShareItem(urls: [u]) }
    }

    private func backup() {
        guard !store.trips.isEmpty else { message = "No trips to back up yet."; return }
        if let d = try? Exporter.backup(store.trips),
           let u = try? Exporter.write("mileage-backup-\(Fmt.fileDay(Fmt.nowMs)).json", d) {
            share = ShareItem(urls: [u])
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        var n = 0
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: u), let c = try? store.importJSON(d) { n += c }
        }
        message = n > 0 ? "Imported \(n) trip\(n == 1 ? "" : "s")." : "No trips found in that file."
    }
}

struct TripRow: View {
    let trip: Trip
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(Fmt.date(trip.startedAt)).font(.headline)
                Spacer()
                Text("\(Fmt.miles(trip.meters)) mi").font(.system(.headline, design: .monospaced))
            }
            HStack(spacing: 6) {
                Text(trip.purpose)
                    .font(.caption.bold())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Theme.yellow, in: Capsule())
                    .foregroundStyle(Color.black)
                Text("\(Fmt.timeShort(trip.startedAt)) – \(Fmt.timeShort(trip.endedAt ?? trip.startedAt))")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(Fmt.dur(trip.movingMs)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if !trip.notes.isEmpty {
                Text(trip.notes).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct TripDetailView: View {
    let id: String
    @EnvironmentObject private var store: TripStore
    @Environment(\.dismiss) private var dismiss
    @State private var verified: Bool?
    @State private var notes = ""
    @State private var share: ShareItem?
    @State private var busy = false
    @State private var confirmDelete = false

    var body: some View {
        Group {
            if let t = store.trip(id) {
                content(t)
            } else {
                ContentUnavailableView("Trip deleted", systemImage: "trash")
            }
        }
        .sheet(item: $share) { ShareSheet(items: $0.urls) }
    }

    private func content(_ t: Trip) -> some View {
        List {
            Section {
                Map(initialPosition: .rect(t.mapRect)) {
                    ForEach(Array(t.segments.enumerated()), id: \.offset) { item in
                        MapPolyline(coordinates: item.element).stroke(Theme.green, lineWidth: 5)
                    }
                    if let s = t.points.first {
                        Marker("Start", coordinate: s.coordinate).tint(Color.green)
                    }
                    if let e = t.points.last {
                        Marker("End", coordinate: e.coordinate).tint(Color.red)
                    }
                }
                .frame(height: 260)
                .listRowInsets(EdgeInsets())

                if let v = verified {
                    Label(v ? "Integrity verified: GPS data matches its fingerprint" : "Data does not match its fingerprint",
                          systemImage: v ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(v ? Theme.green : Color.red)
                        .font(.subheadline.bold())
                }
            }

            Section("Trip") {
                row("Distance", "\(Fmt.miles(t.meters)) mi")
                row("Drive time", Fmt.dur(t.movingMs))
                row("Recording time", Fmt.dur(t.activeMs))
                row("Start", Fmt.dateTime(t.startedAt))
                row("End", Fmt.dateTime(t.endedAt ?? t.startedAt))
                if let s = t.points.first { row("Start GPS", Fmt.coord(s)) }
                if let e = t.points.last { row("End GPS", Fmt.coord(e)) }
                row("Average speed", String(format: "%.1f mph", t.movingMs > 0 ? t.meters / (t.movingMs / 1000) * 2.23694 : 0))
                row("GPS points", "\(t.points.count) kept · \(t.rejected) weak skipped")
            }

            Section("Purpose & notes") {
                Picker("Purpose", selection: Binding(
                    get: { Purpose(rawValue: t.purpose) ?? .other },
                    set: { p in store.update(id) { $0.purpose = p.rawValue } })) {
                    ForEach(Purpose.allCases) { Text($0.rawValue).tag($0) }
                }
                TextField("Notes", text: $notes)
                    .onSubmit { saveNotes() }
            }

            Section("Export") {
                exportButton("PDF report", "doc.richtext") { await PDFReport.make(trips: [t], perTrip: false) }
                exportButton("GPX track", "point.topleft.down.to.point.bottomright.curvepath") {
                    try Exporter.write(Exporter.base(t) + ".gpx", Exporter.gpx(t))
                }
                exportButton("CSV (every GPS point)", "tablecells") {
                    try Exporter.write(Exporter.base(t) + ".csv", Exporter.csv(t))
                }
                exportButton("JSON (verifiable)", "checkmark.shield") {
                    try Exporter.write(Exporter.base(t) + ".json", Exporter.json(t))
                }
            }

            Section {
                Text(t.hash ?? "—").font(.caption.monospaced()).textSelection(.enabled)
            } header: {
                Text("SHA-256 fingerprint")
            } footer: {
                Text("Covers every GPS point and timestamp. Editing purpose or notes doesn't change it.")
            }

            Section {
                Button("Delete trip", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle("\(Fmt.miles(t.meters)) mi · \(Fmt.shortDate(t.startedAt))")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: t.id) {
            notes = t.notes
            verified = Integrity.verify(t)
        }
        .onDisappear { saveNotes() }
        .confirmationDialog("Delete this trip permanently? This can't be undone.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete([id])
                dismiss()
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        LabeledContent(k) {
            Text(v).monospacedDigit().multilineTextAlignment(.trailing)
        }
    }

    private func saveNotes() {
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let t = store.trip(id), t.notes != n else { return }
        store.update(id) { $0.notes = n }
    }

    private func exportButton(_ title: String, _ icon: String, _ make: @escaping @MainActor () async throws -> URL?) -> some View {
        Button {
            busy = true
            Task {
                defer { busy = false }
                if let u = try? await make() { share = ShareItem(urls: [u]) }
            }
        } label: {
            Label(title, systemImage: icon)
        }
        .disabled(busy)
    }
}
