import SwiftUI
import UniformTypeIdentifiers
import CoreWLAN
import CoreLocation

@MainActor
final class WiFi: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var ssid: String?
    @Published var rssi: Int?
    @Published var enabled = true
    @Published var status = CLAuthorizationStatus.notDetermined
    private let manager = CLLocationManager()
    private let client = CWWiFiClient.shared()
    override init() {
        super.init()
        manager.delegate = self
        refresh()
    }
    func refresh() {
        status = manager.authorizationStatus
        let interface = client.interface()
        enabled = interface?.powerOn() ?? false
        let name = interface?.ssid()
        ssid = (name?.isEmpty == false && name != "<redacted>") ? name : nil
        let value = interface?.rssiValue() ?? 0
        rssi = (-110 ... -1).contains(value) ? value : nil
    }
    var strength: String? {
        guard let value = rssi else { return nil }
        return value >= -55 ? "Excellent" : value >= -67 ? "Good" : value >= -75 ? "Fair" : "Weak"
    }
    var label: String {
        if let ssid { return ssid }
        return !enabled ? "Wi-Fi off" : rssi == nil ? "Check Wi-Fi" : "Wi-Fi"
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.refresh() }
    }
    func reveal() {
        if status == .notDetermined { manager.requestWhenInUseAuthorization() }
        else { NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!) }
    }
}

enum Page: Int, CaseIterable { case prepare, pair, mirror
    var label: String { ["Prepare", "Pair", "Mirror"][rawValue] }
}

@MainActor
final class Session: ObservableObject {
    let bridge: Bridge
    private let bonjour = Bonjour()
    @Published var page = Page.prepare
    @Published var guide = 0
    @Published var qr = true
    @Published private(set) var ticket: Ticket?
    private(set) var pairingImage: CGImage?
    private func issueTicket(_ enabled: Bool) {
        ticket = nil
        pairingImage = nil
        guard enabled else { return }
        let next = Ticket()
        guard let image = qrImage(next.payload) else {
            error = "Couldn’t draw the QR code. Try a new code or use six-digit pairing."
            return
        }
        pairingImage = image
        ticket = next
    }
    @Published var pairText = ""
    @Published var code = ""
    @Published var connectText = ""
    @Published var phones: [Phone] = []
    @Published var services: [Service] = []
    @Published var selected = ""
    @Published var busy: String?
    @Published var error: String?
    @Published var scanError: String?
    @Published var paired: Endpoint?
    @Published var manual = false
    @Published var record = false
    @Published var saved: URL?
    @Published var live: Phone?
    @Published var stopping = false
    private var recURL: URL?
    private var running: Process?
    private var didStart = false
    private var autoConnect: String?
    private var pairedName: String?
    private var epoch = 0
    init(_ tools: Bridge = Bridge()) { bridge = tools }
    var locked: Bool { busy != nil || live != nil }
    var chosen: Phone? { phones.first { $0.id == selected } }
    var pairingEndpoint: Endpoint? { Endpoint(pairText) }
    var validCode: Bool { code.count == 6 && code.allSatisfy { $0.isASCII && $0.isNumber } }
    var suggested: [Endpoint] {
        services.filter { $0.pairing && !$0.name.hasPrefix("studio-") }.map(\.target)
    }
    func go(_ next: Page) {
        guard !locked else { return }
        epoch += 1
        page = next
        code = ""
        error = nil
        issueTicket(next == .pair && qr)
        manual = false
        if next == .pair { paired = nil; connectText = ""; pairText = ""; autoConnect = nil; pairedName = nil }
    }
    func mode(_ useQR: Bool) {
        guard !locked else { return }
        epoch += 1
        qr = useQR
        error = nil
        code = ""
        issueTicket(qr)
    }
    func poll() async {
        bonjour.start()
        defer { bonjour.stop() }
        while !Task.isCancelled {
            if busy == nil && live == nil { await scan() }
            let delay: UInt64 = page == .pair ? 1 : page == .mirror ? 2 : 5
            let start = epoch
            for _ in 0..<(delay*2) {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled || epoch != start { break }
            }
        }
    }
    func scan(additionalServices: [Service] = []) async {
        if bridge.issue != nil { return }
        let revision = epoch
        let devices = await bridge.command(["devices","-l"])
        guard epoch == revision, !locked, !Task.isCancelled else { return }
        guard devices.success else {
            phones = []
            scanError = "Can’t reach adb. Close and reopen Airglass to retry."
            return
        }
        let discovery = await bridge.command(["mdns","services"])
        guard epoch == revision, !locked, !Task.isCancelled else { return }
        var discovered = bonjour.services + additionalServices
        for service in Service.parse(discovery.output) where !discovered.contains(service) {
            discovered.append(service)
        }
        services = discovered
        scanError = bonjour.unavailable && services.isEmpty && page == .pair && qr
            ? "Check Local Network access for Airglass in System Settings or use a pairing code." : nil
        phones = Phone.parse(devices.output, services: services)
        if !didStart {
            didStart = true
            if !phones.isEmpty && page == .prepare && epoch == 0 && guide == 0 { go(.mirror) }
        }
        if chosen == nil {
            if let paired {
                selected = phones.first { $0.service == pairedName }?.id
                    ?? phones.first { $0.endpoint(in: services)?.host == paired.host }?.id ?? ""
            } else { selected = phones.count == 1 ? phones[0].id : "" }
        }
        if chosen != nil && !manual && paired != nil {
            paired = nil
            error = nil
        }
        if page == .pair, qr, let ticket {
            if Date() >= ticket.expires { issueTicket(false) }
            else if let target = ticket.match(services) { await pair(target, secret: ticket.password) }
        } else if page == .mirror, let paired, !manual, chosen == nil,
                  let match = services.first(where: { !$0.pairing && $0.target.host == paired.host }),
                  autoConnect != match.target.address {
            autoConnect = match.target.address
            connectText = match.target.address
            await connect()
        }
    }
    func pair(_ target: Endpoint, secret: String) async {
        guard !locked else { return }
        epoch += 1
        issueTicket(false)
        busy = "Phone found. Pairing…"
        error = nil
        code = ""
        let reply = await bridge.command(["pair",target.address], secret: secret, timeout: 18)
        busy = nil
        if reply.paired {
            paired = target
            if let range = reply.output.range(of: "[guid=") {
                pairedName = String(reply.output[range.upperBound...].prefix(while: { $0 != "]" }))
            }
            selected = ""
            pairText = target.address
            connectText = target.host.contains(":") ? "[\(target.host)]:" : target.host + ":"
            go(.mirror)
            await scan()
        } else {
            error = qr ? "Couldn’t pair. Generate a new QR code or use a pairing code." :
                "Pairing failed. Reopen the pairing dialog and check its port and new code."
        }
    }
    func connect() async {
        guard !locked, let target = Endpoint(connectText) else { return }
        if paired == target || pairingEndpoint == target {
            error = "That’s the pairing port. Use IP address & port on the main Wireless debugging screen."
            return
        }
        epoch += 1
        busy = "Connecting…"
        error = nil
        let reply = await bridge.command(["connect",target.address], timeout: 15)
        if reply.connected {
            let result = await bridge.command(["devices","-l"])
            phones = Phone.parse(result.output, services: services)
            selected = phones.first { $0.endpoint(in: services) == target }?.id ?? ""
            if chosen != nil { manual = false; paired = nil }
            else { error = "Waiting for authorization. Check your phone, then retry or pair again." }
        } else {
            error = "Couldn’t connect. Check the network and connection port, or pair again."
        }
        busy = nil
    }
    func startMirror() {
        guard !locked, let phone = chosen else { return }
        var url: URL?
        if record {
            let picker = NSSavePanel()
            picker.title = "Save screen recording"
            picker.allowedContentTypes = [.mpeg4Movie]
            let date = DateFormatter()
            date.dateFormat = "yyyy-MM-dd HH.mm.ss"
            picker.nameFieldStringValue = "Airglass " + date.string(from: Date()) + ".mp4"
            guard picker.runModal() == .OK, let destination = picker.url else { return }
            url = destination
        }
        epoch += 1
        saved = nil
        error = nil
        let process = bridge.mirror(phone, recording: url)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] task in
            Task { @MainActor in self?.finished(task) }
        }
        do {
            try process.run()
            running = process
            recURL = url
            live = phone
        } catch { self.error = "Couldn’t launch scrcpy. Check its Homebrew installation." }
    }
    private func finished(_ process: Process) {
        guard process === running else { return }
        if let recURL, let size = try? recURL.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 {
            saved = recURL
        }
        if process.terminationStatus != 0 && !stopping {
            error = "Mirror interrupted. Check Wireless debugging and your Wi-Fi, then try again."
        } else if record && saved == nil { error = "No recording was saved. Check the destination and try again." }
        recURL = nil
        live = nil
        running = nil
        stopping = false
    }
    func stop() {
        guard let running, running.isRunning, !stopping else { return }
        stopping = true
        running.interrupt()
        DispatchQueue.main.asyncAfter(deadline: .now()+4) {
            if running.isRunning { running.terminate() }
        }
    }
    func quit() {
        stop()
        if let running, running.isRunning { running.waitUntilExit() }
    }
}
