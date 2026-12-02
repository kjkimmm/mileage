import SwiftUI
import MapKit

struct DriveView: View {
    @EnvironmentObject private var rec: Recorder
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var confirmStop = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        SignView(meters: rec.trip?.meters ?? 0,
                                 moving: rec.trip?.movingMs ?? 0,
                                 elapsed: rec.elapsed(ctx.date),
                                 speed: rec.running ? rec.speed : nil)
                    }

                    Map(position: $camera) {
                        UserAnnotation()
                        if let t = rec.trip {
                            ForEach(Array(t.segments.enumerated()), id: \.offset) { item in
                                MapPolyline(coordinates: item.element)
                                    .stroke(Theme.green, lineWidth: 5)
                            }
                        }
                    }
                    .mapControls {
                        MapUserLocationButton()
                        MapCompass()
                    }
                    .frame(height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    HStack(spacing: 8) {
                        Circle().fill(dotColor).frame(width: 10, height: 10)
                        Text(rec.status).font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Purpose").foregroundStyle(.secondary)
                            Spacer()
                            Picker("Purpose", selection: $rec.purpose) {
                                ForEach(Purpose.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.menu)
                        }
                        TextField("Notes (client visit, errand…)", text: $rec.notes)
                            .textFieldStyle(.roundedBorder)

                        HStack(spacing: 10) {
                            Button {
                                if rec.running { rec.pause() } else { rec.start() }
                            } label: {
                                Text(rec.running ? "Pause" : (rec.trip == nil ? "Start trip" : "Resume"))
                                    .font(.title3.bold())
                                    .frame(maxWidth: .infinity, minHeight: 50)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(rec.running ? Theme.yellow : Theme.green)
                            .foregroundStyle(rec.running ? Color.black : Color.white)

                            Button {
                                confirmStop = true
                            } label: {
                                Text("Stop").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 50)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .disabled(rec.trip == nil)
                            .frame(maxWidth: 130)
                        }

                        if let s = rec.lastSaved {
                            Label(s, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Theme.green)
                                .font(.subheadline.bold())
                        }

                        Text("Keeps recording with the screen off or while you use other apps. A blue location indicator shows at the top of the screen while a trip is recording.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                }
                .padding()
            }
            .navigationTitle("Mileage Log")
            .confirmationDialog("End this trip and save it?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("End & save trip") { rec.stop() }
                Button("Keep recording", role: .cancel) {}
            }
            .alert("Location", isPresented: Binding(get: { rec.alert != nil }, set: { if !$0 { rec.alert = nil } })) {
                Button("Open Settings") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text(rec.alert ?? "")
            }
        }
    }

    private var dotColor: Color {
        guard rec.running, let a = rec.accuracy else { return .gray }
        return a <= 15 ? .green : (a <= 50 ? .yellow : .red)
    }
}

/// Highway-sign style odometer.
struct SignView: View {
    let meters: Double
    let moving: Double
    let elapsed: Double
    let speed: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Fmt.miles(meters))
                    .font(.system(size: 64, weight: .heavy, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("MILES").font(.headline.weight(.heavy))
            }
            Rectangle().fill(Color.white.opacity(0.4)).frame(height: 1.5)
            HStack {
                stat("Drive time", Fmt.dur(moving))
                stat("Elapsed", Fmt.dur(elapsed))
                stat("Speed", speed.map { "\(Int(($0 * 2.23694).rounded())) mph" } ?? "– mph")
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white, lineWidth: 2.5))
        .padding(6)
        .background(Theme.green, in: RoundedRectangle(cornerRadius: 14))
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).opacity(0.85)
            Text(value)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
