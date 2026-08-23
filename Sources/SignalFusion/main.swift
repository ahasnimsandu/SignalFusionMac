import AppKit
import CoreBluetooth
import CoreWLAN
import SwiftUI

enum SignalKind: String, Codable, CaseIterable {
    case bluetooth = "Bluetooth"
    case wifi = "WiFi"
    case fused = "Fused"

    var tint: Color {
        switch self {
        case .bluetooth: return Color(red: 0.25, green: 0.72, blue: 1.0)
        case .wifi: return Color(red: 0.3, green: 0.95, blue: 0.66)
        case .fused: return Color(red: 1.0, green: 0.62, blue: 0.2)
        }
    }
}

struct SignalDevice: Identifiable, Codable, Equatable {
    let id: String
    var name: String
    var kind: SignalKind
    var rssi: Int
    var txPower: Int?
    var distanceMeters: Double
    var confidence: Double
    var bearingDegrees: Double
    var samples: Int
    var trend: String
    var firstSeen: Date
    var lastSeen: Date
    var saved: Bool

    var distanceText: String {
        if distanceMeters < 1 {
            return String(format: "%.0f cm", max(distanceMeters, 0.05) * 100)
        }
        return String(format: "%.1f m", distanceMeters)
    }

    var subtitle: String {
        "\(kind.rawValue)  |  \(rssi) dBm  |  \(Int(confidence * 100))% confidence"
    }
}

struct SavedDeviceRecord: Codable, Equatable {
    var customName: String
    var category: String
}

struct DeviceGuess {
    var category: String
    var confidence: Double
    var manufacturerHint: String
    var behavior: String
    var evidence: [String]
}

final class SavedDeviceStore: ObservableObject {
    @Published private(set) var records: [String: SavedDeviceRecord] = [:]

    var savedIDs: Set<String> {
        Set(records.keys)
    }

    private let url: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let folder = base.appendingPathComponent("SignalFusion", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("saved-devices.json")
        load()
    }

    func isSaved(_ id: String) -> Bool {
        records[id] != nil
    }

    func displayName(for device: SignalDevice) -> String {
        let name = records[device.id]?.customName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? device.name : name
    }

    func category(for device: SignalDevice) -> String {
        records[device.id]?.category ?? guessDeviceProfile(device).category
    }

    func toggle(_ device: SignalDevice) {
        if records[device.id] != nil {
            records.removeValue(forKey: device.id)
        } else {
            records[device.id] = SavedDeviceRecord(customName: device.name, category: guessDeviceProfile(device).category)
        }
        persist()
    }

    func updateName(_ name: String, for device: SignalDevice) {
        var record = records[device.id] ?? SavedDeviceRecord(customName: device.name, category: guessDeviceProfile(device).category)
        record.customName = name
        records[device.id] = record
        persist()
    }

    func updateCategory(_ category: String, for device: SignalDevice) {
        var record = records[device.id] ?? SavedDeviceRecord(customName: device.name, category: guessDeviceProfile(device).category)
        record.category = category
        records[device.id] = record
        persist()
    }

    private func load() {
        guard let data = try? Data(contentsOf: url) else { return }
        if let loaded = try? JSONDecoder().decode([String: SavedDeviceRecord].self, from: data) {
            records = loaded
            return
        }
        if let oldIDs = try? JSONDecoder().decode(Set<String>.self, from: data) {
            records = Dictionary(uniqueKeysWithValues: oldIDs.map {
                ($0, SavedDeviceRecord(customName: "", category: "Unknown object"))
            })
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: url, options: [.atomic])
    }
}

final class SignalScanner: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published var devices: [SignalDevice] = []
    @Published var scanning = false
    @Published var bluetoothState = "Starting"
    @Published var wifiState = "Ready"
    @Published var selectedFilter: SignalKind?
    @Published var precisionMode = true
    @Published var sweepMode = false
    @Published var sweepAngle = 0.0

    private var central: CBCentralManager!
    private var timer: Timer?
    private var map: [String: SignalDevice] = [:]
    private var scanTick = 0
    private var sweepPeaks: [String: (rssi: Int, angle: Double)] = [:]
    private let queue = DispatchQueue(label: "signal-fusion.bluetooth")

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: queue)
    }

    func start() {
        scanning = true
        scanBluetoothIfReady()
        scanWiFi()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.scanTick += 1
            if self.sweepMode {
                self.sweepAngle = self.sweepAngle >= 355 ? 0 : self.sweepAngle + 5
            }
            self.scanBluetoothIfReady()
            if self.scanTick % 3 == 0 {
                self.scanWiFi()
            }
            self.pruneOldDevices()
        }
    }

    func stop() {
        scanning = false
        central.stopScan()
        timer?.invalidate()
        timer = nil
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        DispatchQueue.main.async {
            switch central.state {
            case .poweredOn:
                self.bluetoothState = "Scanning"
                if self.scanning { self.scanBluetoothIfReady() }
            case .poweredOff:
                self.bluetoothState = "Bluetooth off"
            case .unauthorized:
                self.bluetoothState = "Permission needed"
            case .unsupported:
                self.bluetoothState = "Unsupported"
            default:
                self.bluetoothState = "Waiting"
            }
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let txPower = advertisementData[CBAdvertisementDataTxPowerLevelKey] as? Int
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = localName ?? peripheral.name ?? "Unnamed Bluetooth device"
        let rssi = RSSI.intValue
        let distance = estimateDistance(rssi: rssi, txPower: txPower ?? -59, pathLoss: 2.2)
        let id = "bt:\(peripheral.identifier.uuidString)"
        let confidence = confidenceScore(rssi: rssi, txPower: txPower)

        DispatchQueue.main.async {
            self.upsert(
                SignalDevice(
                    id: id,
                    name: name,
                    kind: .bluetooth,
                    rssi: rssi,
                    txPower: txPower,
                    distanceMeters: distance,
                    confidence: confidence,
                    bearingDegrees: stableBearing(id),
                    samples: 1,
                    trend: "New",
                    firstSeen: Date(),
                    lastSeen: Date(),
                    saved: false
                )
            )
            self.publish()
        }
    }

    private func scanBluetoothIfReady() {
        guard central.state == .poweredOn, scanning else { return }
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        bluetoothState = "Scanning"
    }

    private func scanWiFi() {
        guard scanning else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let interface = CWWiFiClient.shared().interface()
            do {
                let networks = try interface?.scanForNetworks(withSSID: nil) ?? []
                DispatchQueue.main.async {
                    self.wifiState = networks.isEmpty ? "No WiFi networks" : "Scanning"
                    for network in networks {
                        let bssid = network.bssid ?? network.ssid ?? UUID().uuidString
                        let id = "wifi:\(bssid)"
                        let name = network.ssid?.isEmpty == false ? network.ssid! : "Hidden WiFi network"
                        let rssi = network.rssiValue
                        let distance = estimateDistance(rssi: rssi, txPower: -42, pathLoss: 2.8)
                        self.upsert(
                            SignalDevice(
                                id: id,
                                name: name,
                                kind: .wifi,
                                rssi: rssi,
                                txPower: nil,
                                distanceMeters: distance,
                                confidence: confidenceScore(rssi: rssi, txPower: nil),
                                bearingDegrees: stableBearing(id),
                                samples: 1,
                                trend: "New",
                                firstSeen: Date(),
                                lastSeen: Date(),
                                saved: false
                            )
                        )
                    }
                    self.publish()
                }
            } catch {
                DispatchQueue.main.async {
                    self.wifiState = "WiFi permission needed"
                }
            }
        }
    }

    private func upsert(_ device: SignalDevice) {
        var updated = device
        if let existing = map[device.id] {
            let oldDistance = existing.distanceMeters
            let freshDistance = device.distanceMeters
            updated.firstSeen = existing.firstSeen
            updated.distanceMeters = precisionMode
                ? (existing.distanceMeters * 0.72) + (device.distanceMeters * 0.28)
                : (existing.distanceMeters * 0.46) + (device.distanceMeters * 0.54)
            updated.confidence = max(device.confidence, existing.confidence * 0.92)
            updated.saved = existing.saved
            updated.bearingDegrees = existing.bearingDegrees
            updated.samples = existing.samples + 1
            let delta = freshDistance - oldDistance
            if abs(delta) < 0.35 {
                updated.trend = "Holding"
            } else if delta < 0 {
                updated.trend = "Approaching"
            } else {
                updated.trend = "Moving away"
            }
        }
        if sweepMode {
            let peak = sweepPeaks[device.id]
            if peak == nil || device.rssi > peak!.rssi {
                sweepPeaks[device.id] = (device.rssi, sweepAngle)
                updated.bearingDegrees = sweepAngle
                updated.confidence = min(0.98, updated.confidence + 0.08)
            } else if let peak {
                updated.bearingDegrees = peak.angle
            }
        }
        map[device.id] = updated
    }

    private func pruneOldDevices() {
        let cutoff = Date().addingTimeInterval(-25)
        map = map.filter { $0.value.lastSeen >= cutoff || $0.value.saved }
        publish()
    }

    private func publish() {
        devices = map.values
            .sorted { lhs, rhs in
                if lhs.saved != rhs.saved { return lhs.saved && !rhs.saved }
                if abs(lhs.distanceMeters - rhs.distanceMeters) > 0.2 { return lhs.distanceMeters < rhs.distanceMeters }
                return lhs.rssi > rhs.rssi
            }
    }

    func syncSaved(_ saved: Set<String>) {
        for id in map.keys {
            map[id]?.saved = saved.contains(id)
        }
        publish()
    }
}

func estimateDistance(rssi: Int, txPower: Int, pathLoss: Double) -> Double {
    guard rssi < 0 else { return 0.1 }
    let ratio = Double(txPower - rssi) / (10 * pathLoss)
    return min(max(pow(10, ratio), 0.05), 80)
}

func confidenceScore(rssi: Int, txPower: Int?) -> Double {
    let strength = min(max((Double(rssi) + 100) / 62, 0), 1)
    let calibration = txPower == nil ? 0.72 : 0.92
    return min(max(strength * calibration, 0.08), 0.96)
}

func stableBearing(_ id: String) -> Double {
    Double(abs(id.hashValue) % 360)
}

func guessDeviceProfile(_ device: SignalDevice) -> DeviceGuess {
    let name = device.name.lowercased()
    let id = device.id.lowercased()
    var evidence: [String] = []

    func result(_ category: String, _ confidence: Double, _ maker: String, _ behavior: String, _ extra: [String] = []) -> DeviceGuess {
        DeviceGuess(category: category, confidence: confidence, manufacturerHint: maker, behavior: behavior, evidence: evidence + extra)
    }

    if device.rssi > -50 {
        evidence.append("Very strong signal")
    } else if device.rssi > -67 {
        evidence.append("Usable nearby signal")
    } else {
        evidence.append("Weak or distant signal")
    }

    if device.kind == .wifi {
        evidence.append("Seen as WiFi network")
        if name.contains("iphone") || name.contains("android") || name.contains("hotspot") {
            return result("Phone hotspot", 0.88, "Mobile device", "Personal hotspot or tethering source", ["SSID contains phone/hotspot clue"])
        }
        if name.contains("printer") {
            return result("Printer", 0.82, "Printer vendor likely", "Network printer advertising WiFi", ["SSID contains printer clue"])
        }
        if name.contains("tv") || name.contains("chromecast") {
            return result("TV or media device", 0.82, "Media device", "Cast, TV, or streaming device network", ["SSID contains media clue"])
        }
        if id.contains(":") {
            evidence.append("BSSID style identifier")
        }
        return result("WiFi router", 0.76, "Access point", "Router, extender, or access point broadcasting SSID")
    }

    evidence.append("Seen as Bluetooth transmitter")
    if name.contains("airtag") || name.contains("tile") || name.contains("chipolo") || name.contains("tag") {
        return result("Smart tag", 0.9, "Tracker vendor", "Small BLE tracker beacon", ["Name contains tracker clue"])
    }
    if name.contains("iphone") || name.contains("ipad") || name.contains("samsung") || name.contains("android") || name.contains("phone") {
        return result("Phone", 0.88, "Mobile device", "Phone or tablet broadcasting Bluetooth", ["Name contains mobile clue"])
    }
    if name.contains("watch") || name.contains("band") {
        return result("Watch or wearable", 0.86, "Wearable", "Watch, band, or fitness wearable", ["Name contains wearable clue"])
    }
    if name.contains("airpods") || name.contains("buds") || name.contains("headphone") || name.contains("speaker") {
        return result("Audio device", 0.86, "Audio vendor", "Headphones, earbuds, or speaker", ["Name contains audio clue"])
    }
    if name.contains("mac") || name.contains("pc") || name.contains("laptop") {
        return result("Computer", 0.82, "Computer", "Laptop or desktop Bluetooth endpoint", ["Name contains computer clue"])
    }
    if name.contains("tv") {
        return result("TV or media device", 0.78, "Media device", "TV or streaming Bluetooth endpoint", ["Name contains TV clue"])
    }
    if device.txPower != nil {
        return result("Bluetooth beacon", 0.7, "BLE device", "Calibrated BLE transmitter with advertised power", ["TX power is advertised"])
    }
    return result("Bluetooth object", 0.52, "Unknown BLE device", "Bluetooth transmitter without enough naming evidence")
}

let deviceCategories = [
    "WiFi router",
    "Phone",
    "Phone hotspot",
    "Smart tag",
    "Watch or wearable",
    "Audio device",
    "Computer",
    "TV or media device",
    "Printer",
    "Bluetooth object",
    "Unknown object"
]

struct SignalFusionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            DashboardView()
                .frame(minWidth: 1080, minHeight: 720)
        }
        .windowStyle(.hiddenTitleBar)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct DashboardView: View {
    @StateObject private var scanner = SignalScanner()
    @StateObject private var store = SavedDeviceStore()
    @State private var selectedID: String?
    @State private var renameText = ""
    @State private var mapRange = 25.0

    private var selected: SignalDevice? {
        scanner.devices.first { $0.id == selectedID }
    }

    private var visibleDevices: [SignalDevice] {
        scanner.devices.filter { device in
            scanner.selectedFilter == nil || device.kind == scanner.selectedFilter
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.02, green: 0.025, blue: 0.035),
                    Color(red: 0.05, green: 0.065, blue: 0.075),
                    Color(red: 0.015, green: 0.03, blue: 0.034)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                topBar
                HStack(spacing: 18) {
                    deviceList
                    radarPanel
                }
                bottomStrip
            }
            .padding(24)
        }
        .foregroundStyle(.white)
        .onAppear {
            scanner.start()
        }
        .onReceive(store.$records) { records in
            scanner.syncSaved(Set(records.keys))
        }
        .onChange(of: selectedID) { _ in
            if let selected {
                renameText = store.displayName(for: selected)
            }
        }
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Signal Fusion")
                    .font(.system(size: 34, weight: .semibold, design: .serif))
                Text("Bluetooth + WiFi proximity intelligence")
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.62))
            }
            Spacer()
            statusPill(title: "BT", value: scanner.bluetoothState, tint: .cyan)
            statusPill(title: "WiFi", value: scanner.wifiState, tint: .green)
            Button {
                scanner.scanning ? scanner.stop() : scanner.start()
            } label: {
                Label(scanner.scanning ? "Pause" : "Scan", systemImage: scanner.scanning ? "pause.fill" : "dot.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .bold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(scanner.scanning ? Color.white.opacity(0.13) : Color.orange)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private var deviceList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Nearby Signals")
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
                filterButton(nil, "All")
                filterButton(.bluetooth, "BT")
                filterButton(.wifi, "WiFi")
            }
            .padding(16)

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(visibleDevices) { device in
                        DeviceRow(
                            device: device,
                            displayName: store.displayName(for: device),
                            category: store.category(for: device),
                            isSelected: selectedID == device.id,
                            isSaved: store.isSaved(device.id)
                        ) {
                            selectedID = device.id
                            renameText = store.displayName(for: device)
                        } onSave: {
                            store.toggle(device)
                            scanner.syncSaved(store.savedIDs)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .frame(width: 430)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12), lineWidth: 1))
    }

    private var radarPanel: some View {
        ZStack {
            Color.white.opacity(0.055)
            VStack(spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(selected.map { store.displayName(for: $0) } ?? "Live Signal Field")
                            .font(.system(size: 24, weight: .semibold, design: .serif))
                        Text(selected.map { "\(store.category(for: $0))  |  \($0.subtitle)" } ?? "Select a device to lock onto its estimated position")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.58))
                    }
                    Spacer()
                    if let selected {
                        Text(selected.distanceText)
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundStyle(selected.kind.tint)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 20)

                mapControls

                if let selected {
                    HStack(spacing: 10) {
                        TextField("Rename object", text: $renameText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.22))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .onSubmit {
                                store.updateName(renameText, for: selected)
                            }

                        Picker("Object type", selection: Binding(
                            get: { store.category(for: selected) },
                            set: { store.updateCategory($0, for: selected) }
                        )) {
                            ForEach(deviceCategories, id: \.self) { category in
                                Text(category).tag(category)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 190)

                        Button {
                            store.updateName(renameText, for: selected)
                            if !store.isSaved(selected.id) {
                                store.toggle(selected)
                            }
                            scanner.syncSaved(store.savedIDs)
                        } label: {
                            Label("Save", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(Color.orange)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 22)

                    DeviceInspector(
                        device: selected,
                        displayName: store.displayName(for: selected),
                        storedCategory: store.category(for: selected),
                        guessedProfile: guessDeviceProfile(selected),
                        isSaved: store.isSaved(selected.id),
                        sweepMode: scanner.sweepMode
                    )
                    .padding(.horizontal, 22)
                }

                GeometryReader { proxy in
                    ZStack {
                        RadarGrid(range: mapRange)
                        ForEach(visibleDevices.prefix(40)) { device in
                            SignalTrail(device: device, mapRange: mapRange)
                                .position(position(for: device, in: proxy.size))
                            SignalDot(device: device, selected: selectedID == device.id, label: store.category(for: device))
                                .position(position(for: device, in: proxy.size))
                        }
                        VStack(spacing: 5) {
                            Image(systemName: "laptopcomputer")
                                .font(.system(size: 34, weight: .semibold))
                            Text("THIS MAC")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                        }
                        .foregroundStyle(.white)
                    }
                }
                .padding(18)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12), lineWidth: 1))
    }

    private var mapControls: some View {
        HStack(spacing: 12) {
            Toggle(isOn: $scanner.precisionMode) {
                Label("Smooth", systemImage: "scope")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
            }
            .toggleStyle(.switch)
            .frame(width: 145, alignment: .leading)

            Toggle(isOn: $scanner.sweepMode) {
                Label("Sweep Locate", systemImage: "rotate.3d")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
            }
            .toggleStyle(.switch)
            .frame(width: 190, alignment: .leading)

            Text("\(Int(scanner.sweepAngle)) deg")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(scanner.sweepMode ? Color.orange : Color.white.opacity(0.38))
                .frame(width: 52, alignment: .trailing)

            Text("RANGE")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.48))

            Slider(value: $mapRange, in: 5...80, step: 5)
                .frame(width: 150)
                .tint(.orange)

            Text("\(Int(mapRange)) m")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .frame(width: 44, alignment: .trailing)
            Spacer()
        }
        .padding(.horizontal, 22)
    }

    private var bottomStrip: some View {
        HStack(spacing: 12) {
            metric("Signals", "\(scanner.devices.count)")
            metric("Saved", "\(store.savedIDs.count)")
            metric("Closest", scanner.devices.first?.distanceText ?? "--")
            metric("Range", "\(Int(mapRange)) m")
            Spacer()
            Text(scanner.sweepMode ? "Rotate or move the Mac slowly; strongest signal angle becomes the object pin direction." : "Distance is estimated from radio strength; enable Sweep Locate to infer direction.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.54))
        }
    }

    private func position(for device: SignalDevice, in size: CGSize) -> CGPoint {
        let angle = device.bearingDegrees * .pi / 180
        let radius = min(size.width, size.height) * min(0.46, max(0.05, device.distanceMeters / mapRange * 0.46))
        return CGPoint(
            x: size.width / 2 + cos(angle) * radius,
            y: size.height / 2 + sin(angle) * radius
        )
    }

    private func filterButton(_ kind: SignalKind?, _ title: String) -> some View {
        Button {
            scanner.selectedFilter = kind
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(scanner.selectedFilter == kind ? Color.white.opacity(0.2) : Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func statusPill(title: String, value: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.64))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.46))
            Text(value)
                .font(.system(size: 16, weight: .semibold))
        }
        .frame(width: 112, alignment: .leading)
        .padding(12)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct DeviceRow: View {
    let device: SignalDevice
    let displayName: String
    let category: String
    let isSelected: Bool
    let isSaved: Bool
    let onSelect: () -> Void
    let onSave: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(device.kind.tint.opacity(0.18))
                    Image(systemName: device.kind == .wifi ? "wifi" : "bolt.horizontal.circle")
                        .foregroundStyle(device.kind.tint)
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 5) {
                    Text(displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text("\(category)  |  \(device.id.replacingOccurrences(of: "wifi:", with: "").replacingOccurrences(of: "bt:", with: ""))")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        ProgressView(value: min(max((Double(device.rssi) + 100) / 58, 0), 1))
                            .tint(device.kind.tint)
                        Text(device.trend)
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(device.trend == "Approaching" ? Color.green : Color.white.opacity(0.48))
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 7) {
                    Text(device.distanceText)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Button(action: onSave) {
                        Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(isSaved ? Color.orange : Color.white.opacity(0.58))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(isSelected ? Color.white.opacity(0.16) : Color.white.opacity(0.065))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected ? device.kind.tint.opacity(0.7) : Color.white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct DeviceInspector: View {
    let device: SignalDevice
    let displayName: String
    let storedCategory: String
    let guessedProfile: DeviceGuess
    let isSaved: Bool
    let sweepMode: Bool

    private var signalQuality: String {
        if device.rssi >= -50 { return "Excellent" }
        if device.rssi >= -67 { return "Strong" }
        if device.rssi >= -80 { return "Fair" }
        return "Weak"
    }

    private var ageText: String {
        formatDuration(Date().timeIntervalSince(device.firstSeen))
    }

    private var lastSeenText: String {
        let seconds = max(0, Int(Date().timeIntervalSince(device.lastSeen)))
        return seconds <= 1 ? "Live" : "\(seconds)s ago"
    }

    private var calibrationText: String {
        if let tx = device.txPower {
            return "TX \(tx) dBm"
        }
        return device.kind == .wifi ? "AP model" : "Default BLE"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Device Intelligence")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.58))
                    Text("\(guessedProfile.category)  |  \(Int(guessedProfile.confidence * 100))% guess")
                        .font(.system(size: 18, weight: .semibold))
                }
                Spacer()
                tag(guessedProfile.manufacturerHint, tint: device.kind.tint)
                tag(isSaved ? "Saved" : "Unsaved", tint: isSaved ? .orange : .white.opacity(0.35))
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                stat("RSSI", "\(device.rssi) dBm", signalQuality)
                stat("Distance", device.distanceText, "\(Int(device.confidence * 100))% confidence")
                stat("Samples", "\(device.samples)", "seen for \(ageText)")
                stat("Motion", device.trend, "last \(lastSeenText)")
                stat("Bearing", "\(Int(device.bearingDegrees)) deg", sweepMode ? "sweep calibrated" : "inferred slot")
                stat("Radio", device.kind.rawValue, calibrationText)
                stat("Stored As", storedCategory, "editable type")
                stat("Behavior", guessedProfile.behavior, "profile")
            }

            HStack(alignment: .top, spacing: 10) {
                miniBlock("Evidence", guessedProfile.evidence.joined(separator: "  |  "))
                miniBlock("Identifier", compactIdentifier(device.id))
            }
        }
        .padding(12)
        .background(Color.black.opacity(0.22))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(device.kind.tint.opacity(0.28), lineWidth: 1))
    }

    private func stat(_ title: String, _ value: String, _ footnote: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.42))
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(footnote)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.44))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .padding(9)
        .background(Color.white.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func miniBlock(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.42))
            Text(value.isEmpty ? "No extra evidence yet" : value)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(Color.white.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func tag(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(tint.opacity(0.18))
            .foregroundStyle(tint)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

func formatDuration(_ interval: TimeInterval) -> String {
    let seconds = max(0, Int(interval))
    if seconds < 60 { return "\(seconds)s" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes)m" }
    return "\(minutes / 60)h"
}

func compactIdentifier(_ id: String) -> String {
    let cleaned = id.replacingOccurrences(of: "wifi:", with: "").replacingOccurrences(of: "bt:", with: "")
    if cleaned.count <= 34 { return cleaned }
    return "\(cleaned.prefix(16))...\(cleaned.suffix(12))"
}

struct RadarGrid: View {
    let range: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(1..<5) { index in
                    ZStack(alignment: .top) {
                        Circle()
                            .stroke(Color.white.opacity(0.09), lineWidth: 1)
                        Text("\(Int(range * Double(index) / 4))m")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.35))
                            .padding(.top, 2)
                    }
                    .scaleEffect(Double(index) / 4)
                }
                Path { path in
                    let width = proxy.size.width
                    let height = proxy.size.height
                    path.move(to: CGPoint(x: 0, y: height / 2))
                    path.addLine(to: CGPoint(x: width, y: height / 2))
                    path.move(to: CGPoint(x: width / 2, y: 0))
                    path.addLine(to: CGPoint(x: width / 2, y: height))
                }
                .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [6, 8]))
            }
            .padding(28)
        }
    }
}

struct SignalTrail: View {
    let device: SignalDevice
    let mapRange: Double

    var body: some View {
        Circle()
            .stroke(device.kind.tint.opacity(0.13), lineWidth: 1)
            .frame(
                width: max(32, min(118, device.distanceMeters / mapRange * 130)),
                height: max(32, min(118, device.distanceMeters / mapRange * 130))
            )
    }
}

struct SignalDot: View {
    let device: SignalDevice
    let selected: Bool
    let label: String

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .fill(device.kind.tint.opacity(selected ? 0.28 : 0.14))
                    .frame(width: selected ? 74 : 46, height: selected ? 74 : 46)
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: selected ? 30 : 22, weight: .bold))
                    .foregroundStyle(device.kind.tint)
                    .shadow(color: device.kind.tint.opacity(0.8), radius: 16)
            }
            Text(label)
                .font(.system(size: selected ? 10 : 8, weight: .bold, design: .monospaced))
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.75), value: selected)
    }
}

SignalFusionApp.main()
