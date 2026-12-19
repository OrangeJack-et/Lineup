import SwiftUI
import MapKit
import CoreLocation
import UIKit

enum TapTarget {
    case start
    case end
}

struct ExportItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ContentView: View {
    @EnvironmentObject var store: LineupStore
    @Environment(\.scenePhase) private var phase
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var following = true
    @State private var zoomDistance: Double = 1500
    @State private var centredOnce = false
    @State private var tapTarget: TapTarget?
    @State private var showLine = false
    @State private var showSettings = false
    @State private var export: ExportItem?
    @State private var confirmStop = false

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                UserAnnotation()
                if store.band100.count > 2 {
                    MapPolygon(coordinates: store.band100)
                        .foregroundStyle(Color.orange.opacity(0.12))
                }
                if store.band25.count > 2 {
                    MapPolygon(coordinates: store.band25)
                        .foregroundStyle(Color.orange.opacity(0.28))
                }
                if store.lineSamples.count > 1 {
                    MapPolyline(coordinates: store.lineSamples)
                        .stroke(Color.orange, lineWidth: 2)
                }
                if store.displayTrack.count > 1 {
                    MapPolyline(coordinates: store.displayTrack)
                        .stroke(Color.blue, lineWidth: 4)
                }
                if let l = store.session.line {
                    Marker("Start", systemImage: "flag", coordinate: l.start.cl)
                        .tint(.green)
                    Marker("End", systemImage: "flag.checkered", coordinate: l.end.cl)
                        .tint(.red)
                }
            }
            .mapStyle(store.hybridMap ? .hybrid(elevation: .flat) : .standard(elevation: .flat))
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                // Keep the walker's own zoom level, but ignore the map's automatic first framing.
                if centredOnce { zoomDistance = min(context.camera.distance, 20_000) }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { _ in following = false })
            .overlay(alignment: .bottomTrailing) {
                if !following {
                    Button {
                        following = true
                        recenter()
                    } label: {
                        Label("Follow me", systemImage: "location.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .padding(12)
                }
            }
            .onChange(of: store.location) { _, _ in
                if following { recenter() }
            }
            .onTapGesture { point in
                guard let target = tapTarget, let c = proxy.convert(point, from: .local) else { return }
                if target == .start {
                    store.draft.start = Coord(c)
                } else {
                    store.draft.end = Coord(c)
                }
                tapTarget = nil
                showLine = true
            }
        }
        .safeAreaInset(edge: .top) {
            Group {
                if let target = tapTarget {
                    TapBanner(text: target == .start ? "Tap the map to set the start" : "Tap the map to set the end") {
                        tapTarget = nil
                        showLine = true
                    }
                } else {
                    HUDView()
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
        }
        .safeAreaInset(edge: .bottom) {
            controls
        }
        .sheet(isPresented: $showLine) {
            LineSetupView(tapTarget: $tapTarget, isPresented: $showLine)
                .environmentObject(store)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(store)
        }
        .sheet(item: $export) { item in
            ActivityView(items: [item.url])
        }
        .confirmationDialog("Stop recording?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop", role: .destructive) { store.stop() }
        } message: {
            Text("Your track is kept. Tap Resume to carry on later, for example after camping.")
        }
        .onAppear { store.begin() }
        .onChange(of: phase) { _, newPhase in
            store.scene(active: newPhase == .active)
        }
    }

    private func recenter() {
        guard let c = store.location?.coordinate else { return }
        let distance = centredOnce ? zoomDistance : 1500
        withAnimation(.easeInOut(duration: 0.6)) {
            camera = .camera(MapCamera(centerCoordinate: c, distance: distance, heading: 0, pitch: 0))
        }
        centredOnce = true
    }

    private var controls: some View {
        HStack(spacing: 8) {
            BarButton(title: "Line", icon: "line.diagonal") {
                store.prefillDraft()
                showLine = true
            }
            if store.session.line != nil {
                if store.session.running {
                    BarButton(title: "Stop", icon: "stop.fill", tint: .red) { confirmStop = true }
                } else {
                    BarButton(title: store.session.points.isEmpty ? "Start" : "Resume", icon: "play.fill", tint: .green) { store.start() }
                }
            }
            BarButton(title: "GPX", icon: "square.and.arrow.up") {
                if let u = store.makeGPX() { export = ExportItem(url: u) }
            }
            .disabled(store.session.points.isEmpty)
            BarButton(title: "Settings", icon: "gearshape") { showSettings = true }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
    }
}

struct BarButton: View {
    let title: String
    let icon: String
    var tint: Color = .accentColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .tint(tint)
    }
}

struct TapBanner: View {
    let text: String
    let cancel: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "hand.tap")
            Text(text).font(.headline)
            Spacer()
            Button("Cancel", action: cancel)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct HUDView: View {
    @EnvironmentObject var store: LineupStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let warning = warningText {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
            }
            if store.session.line == nil {
                Text("Set a line to begin").font(.headline)
                Text("Tap Line, then choose a start and a bearing or end point.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let r = store.current, let loc = store.location {
                let a = abs(r.xt)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(Int(a.rounded())) m")
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Grade.from(a).color)
                    Text(a < 1 ? "on line" : (r.xt > 0 ? "right" : "left"))
                        .font(.title3.weight(.semibold))
                    Spacer()
                    if a >= 1 {
                        Label(r.xt > 0 ? "Move left" : "Move right",
                              systemImage: r.xt > 0 ? "arrow.left" : "arrow.right")
                            .font(.headline)
                    }
                }
                if let hint = store.turnHint {
                    Text(hint).font(.subheadline.weight(.medium))
                }
                HStack(spacing: 8) {
                    stat("Max", store.session.scored > 0 ? "\(Int(store.session.maxDev.rounded())) m" : "–")
                    stat("Grade", store.session.scored > 0 ? Grade.from(store.session.maxDev).rawValue : "–")
                    stat("Done", km(max(0, r.along)))
                    stat("Left", km(max(0, (store.session.line?.length ?? 0) - r.along)))
                }
                Text(statusLine(loc))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Waiting for GPS…").font(.headline)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var warningText: String? {
        if store.auth == .denied || store.auth == .restricted {
            return "Location is off for Lineup. Turn it on in Settings."
        }
        if store.reducedAccuracy {
            return "Precise Location is off. Turn it on in Settings → Lineup → Location."
        }
        if store.session.running && store.auth != .authorizedAlways {
            return "Set location to Always so tracking survives if iOS closes the app."
        }
        return nil
    }

    private func statusLine(_ loc: CLLocation) -> String {
        var s = "GPS ±\(Int(loc.horizontalAccuracy.rounded())) m"
        if store.session.running {
            s += " · Recording"
        } else {
            s += " · Not recording"
        }
        if store.session.scored > 0 {
            let pct = Int((Double(store.session.inBand) / Double(store.session.scored) * 100).rounded())
            s += " · \(pct)% within 25 m"
        }
        return s
    }

    private func km(_ m: Double) -> String {
        String(format: "%.2f km", m / 1000)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LineSetupView: View {
    @EnvironmentObject var store: LineupStore
    @Binding var tapTarget: TapTarget?
    @Binding var isPresented: Bool
    @State private var bearingText = ""
    @State private var lengthText = ""
    @State private var confirmReplace = false
    @FocusState private var typing: Bool

    private let compass: [String: Double] = ["N": 0, "E": 90, "S": 180, "W": 270]

    var body: some View {
        NavigationStack {
            Form {
                Section("Start") {
                    coordText(store.draft.start)
                    Button("Use my current location") {
                        if let c = store.location?.coordinate { store.draft.start = Coord(c) }
                    }
                    .disabled(store.location == nil)
                    Button("Tap the map") {
                        tapTarget = .start
                        isPresented = false
                    }
                }

                Section("Direction") {
                    Picker("Define by", selection: $store.draft.useEnd) {
                        Text("Bearing").tag(false)
                        Text("End point").tag(true)
                    }
                    .pickerStyle(.segmented)

                    if store.draft.useEnd {
                        coordText(store.draft.end)
                        if let s = store.draft.start, let e = store.draft.end {
                            Text("Bearing \(Int(Geo.bearing(s.cl, e.cl).rounded()))° · \(String(format: "%.2f", Geo.distance(s.cl, e.cl) / 1000)) km")
                                .foregroundStyle(.secondary)
                        }
                        Button("Use my current location") {
                            if let c = store.location?.coordinate { store.draft.end = Coord(c) }
                        }
                        .disabled(store.location == nil)
                        Button("Tap the map") {
                            tapTarget = .end
                            isPresented = false
                        }
                    } else {
                        HStack {
                            Text("Bearing")
                            Spacer()
                            TextField("270", text: $bearingText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                                .focused($typing)
                            Text("°")
                        }
                        HStack {
                            ForEach(["N", "E", "S", "W"], id: \.self) { name in
                                Button(name) { bearingText = format(compass[name] ?? 0) }
                                    .buttonStyle(.bordered)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        Button("Use the direction I'm facing") {
                            if let h = store.heading { bearingText = format(h.rounded()) }
                        }
                        .disabled(store.heading == nil)
                        HStack {
                            Text("Length")
                            Spacer()
                            TextField("30", text: $lengthText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                                .focused($typing)
                            Text("km")
                        }
                        if parsed(bearingText) == nil || parsed(lengthText) == nil {
                            Text("Enter a bearing (0–360) and a length in km.")
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                    }
                }

                if !store.session.points.isEmpty {
                    Section {
                        Text("Saving a new line clears your recorded track. Export a GPX first if you want to keep it.")
                            .font(.footnote)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Your line")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { isPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        typing = false
                        if store.session.points.isEmpty {
                            save()
                        } else {
                            confirmReplace = true
                        }
                    }
                    .disabled(!canSave)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = false }
                }
            }
            .confirmationDialog("Replace the line and clear your track?", isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("Replace and clear track", role: .destructive) { save() }
            }
            .onAppear {
                bearingText = format(store.draft.bearing)
                lengthText = format(store.draft.lengthKm)
            }
            .onChange(of: bearingText) { _, t in
                if let v = parsed(t) { store.draft.bearing = v }
            }
            .onChange(of: lengthText) { _, t in
                if let v = parsed(t) { store.draft.lengthKm = v }
            }
        }
    }

    private func save() {
        if !store.draft.useEnd {
            guard let b = parsed(bearingText), let l = parsed(lengthText) else { return }
            store.draft.bearing = b
            store.draft.lengthKm = l
        }
        store.applyDraft()
        isPresented = false
    }

    private func parsed(_ text: String) -> Double? {
        guard let v = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              v.isFinite, v >= 0 else { return nil }
        return v
    }

    private func format(_ v: Double) -> String {
        guard v.isFinite, abs(v) < 1e7 else { return "" }
        if v == v.rounded() { return String(Int(v)) }
        return String(v)
    }

    private var canSave: Bool {
        guard store.draft.start != nil else { return false }
        if store.draft.useEnd { return store.draft.end != nil }
        guard let b = parsed(bearingText), let l = parsed(lengthText) else { return false }
        return b <= 360 && l > 0
    }

    @ViewBuilder
    private func coordText(_ c: Coord?) -> some View {
        if let c = c {
            Text(String(format: "%.5f, %.5f", c.lat, c.lon)).monospacedDigit()
        } else {
            Text("Not set").foregroundStyle(.secondary)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: LineupStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Alerts") {
                    VStack(alignment: .leading) {
                        Text("Alert when more than \(Int(store.alertThreshold)) m off the line")
                        Slider(value: $store.alertThreshold, in: 5...100, step: 5)
                    }
                    Text("With the screen locked, alerts arrive as notifications, so allow notifications when asked.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("GPS") {
                    Toggle("Battery saver", isOn: $store.batterySaver)
                    Text("Updates less often and less precisely. Fine for long walks, less good for a platinum run.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading) {
                        Text("Ignore GPS fixes worse than ±\(Int(store.maxAccuracy)) m")
                        Slider(value: $store.maxAccuracy, in: 10...60, step: 5)
                    }
                    LabeledContent("Location access", value: store.authText)
                    if store.auth != .authorizedAlways {
                        Button("Allow tracking with the screen locked") { store.requestAlways() }
                        Button("Open iPhone Settings") {
                            if let u = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(u)
                            }
                        }
                    }
                }

                Section("Display") {
                    Toggle("Keep screen on while recording", isOn: $store.keepAwake)
                    Toggle("Satellite map", isOn: $store.hybridMap)
                }

                Section("Grades (max deviation)") {
                    gradeRow(.platinum, "under 25 m")
                    gradeRow(.gold, "25–50 m")
                    gradeRow(.silver, "50–75 m")
                    gradeRow(.bronze, "75–100 m")
                }

                Section {
                    Button("Clear recorded track", role: .destructive) { confirmReset = true }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Clear the recorded track?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Clear track", role: .destructive) { store.resetTrack() }
            }
        }
    }

    private func gradeRow(_ g: Grade, _ range: String) -> some View {
        HStack {
            Circle().fill(g.color).frame(width: 12, height: 12)
            Text(g.rawValue)
            Spacer()
            Text(range).foregroundStyle(.secondary)
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
