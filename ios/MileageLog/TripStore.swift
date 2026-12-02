import Foundation

/// Saves trips as JSON in the app's Documents folder, on the phone only.
@MainActor
final class TripStore: ObservableObject {
    @Published private(set) var trips: [Trip] = []

    private let fm = FileManager.default
    private var docs: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private var tripsURL: URL { docs.appendingPathComponent("trips.json") }
    private var activeURL: URL { docs.appendingPathComponent("active-trip.json") }
    // Readable while the phone is locked (after first unlock), so background saves work.
    private let writeOpts: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    init() {
        if let d = try? Data(contentsOf: tripsURL), let t = try? JSONDecoder().decode([Trip].self, from: d) {
            trips = t.sorted { $0.startedAt > $1.startedAt }
        }
    }

    private func write() {
        do {
            try JSONEncoder().encode(trips).write(to: tripsURL, options: writeOpts)
        } catch {
            print("Save failed: \(error)")
        }
    }

    func trip(_ id: String) -> Trip? { trips.first { $0.id == id } }

    func upsert(_ t: Trip, save: Bool = true) {
        if let i = trips.firstIndex(where: { $0.id == t.id }) { trips[i] = t } else { trips.append(t) }
        trips.sort { $0.startedAt > $1.startedAt }
        if save { write() }
    }

    func update(_ id: String, _ change: (inout Trip) -> Void) {
        guard let i = trips.firstIndex(where: { $0.id == id }) else { return }
        change(&trips[i])
        write()
    }

    func delete(_ ids: Set<String>) {
        trips.removeAll { ids.contains($0.id) }
        write()
    }

    func loadActive() -> Trip? {
        guard let d = try? Data(contentsOf: activeURL) else { return nil }
        return try? JSONDecoder().decode(Trip.self, from: d)
    }

    func saveActive(_ t: Trip?) {
        if let t {
            try? JSONEncoder().encode(t).write(to: activeURL, options: writeOpts)
        } else {
            try? fm.removeItem(at: activeURL)
        }
    }

    /// Accepts a backup (`{"trips":[...]}`) or single-trip export (`{"trip":{...}}`) from this app or the web app.
    func importJSON(_ data: Data) throws -> Int {
        struct Wrapper: Decodable { var trips: [Trip]?; var trip: Trip? }
        let w = try JSONDecoder().decode(Wrapper.self, from: data)
        let list = (w.trips ?? []) + (w.trip.map { [$0] } ?? [])
        var n = 0
        for var t in list where t.points.count > 1 {
            t.status = "done"
            if t.endedAt == nil { t.endedAt = t.points.last?.t }
            upsert(t, save: false)
            n += 1
        }
        if n > 0 { write() }
        return n
    }
}
