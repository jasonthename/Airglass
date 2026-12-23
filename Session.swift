import SwiftUI
import UniformTypeIdentifiers
import CoreWLAN
import CoreLocation
import OSLog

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
    @Published var autoResume = true
    @Published private(set) var reconnecting = false
    @Published private(set) var retryUntil = Date()
    @Published private(set) var clips: [Receipt] = []
    @Published private(set) var part = 1
    @Published private(set) var recoveryMessage: String?
    private var firstDestination: URL?
    private var identityTask: Task<ResumeTarget?, Never>?
    private var monitor: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var exportTail: Task<Void, Never>?
    private var stalled = false
    private var retryDeadline: ContinuousClock.Instant?
    var retryLimit: Duration = .seconds(300)
    var retryInterval: Duration = .seconds(2)
    var heartbeatInterval: Duration = .seconds(4)
    @Published var receipt: Receipt?
    @Published private(set) var exporting = false
    @Published var live: Phone?
    @Published var stopping = false
    private var recording: Recording?
    private var activity: NSObjectProtocol?
    private var quitReply: ((Bool) -> Void)?
    private let log = Logger(subsystem: "local.airglass.AndroidMirror", category: "Recording")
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
        receipt = nil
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
        var plan: Recording?
        if record {
            let picker = NSSavePanel()
            picker.title = "Save screen recording"
            picker.allowedContentTypes = [.mpeg4Movie]
            let date = DateFormatter()
            date.dateFormat = "yyyy-MM-dd HH.mm.ss"
            picker.nameFieldStringValue = "Airglass " + date.string(from: Date()) + ".mp4"
            guard picker.runModal() == .OK, let destination = picker.url else { return }
            do { plan = try Recording(destination: destination) }
            catch Recording.Failure.tools {
                error = "Recording requires FFmpeg. Run brew install ffmpeg in Terminal and retry."
                return
            } catch {
                self.error = "This save location is unavailable. Choose another folder."
                return
            }
        }
        launch(phone, plan: plan)
    }

    func launch(_ phone: Phone, plan: Recording?) {
        guard !locked else { return }
        epoch += 1
        receipt = nil
        clips = []
        part = 1
        recoveryMessage = nil
        firstDestination = plan?.destination
        error = nil
        record = plan != nil
        guard startProcess(phone, plan:plan) else {
            error = "Couldn’t launch scrcpy. Check its Homebrew installation."
            return
        }
        if plan != nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options:[.userInitiated, .idleSystemSleepDisabled], reason:"Recording and saving Android video")
            if autoResume {
                let token = epoch
                identityTask = Task { [bridge, services] in
                    let target = await ResumeTarget.identify(phone, services:services, using:bridge)
                    if self.epoch == token && target == nil && !Task.isCancelled {
                        self.recoveryMessage = "Auto-resume unavailable. Airglass couldn’t verify this phone’s identity."
                    }
                    return target
                }
                monitorConnection()
            }
        }
    }

    private func startProcess(_ phone: Phone, plan: Recording?) -> Bool {
        let process = bridge.mirror(phone, recording:plan?.capture)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] task in
            Task { @MainActor in await self?.finished(task) }
        }
        do {
            try process.run()
            running = process
            recording = plan
            live = phone
            if plan != nil { log.notice("Recording started, part \(self.part)") }
            return true
        } catch { return false }
    }

    // TCP can linger after a Wi-Fi outage. A static Android display can also
    // produce no frames, so require repeated failed device checks as well.
    private func monitorConnection() {
        monitor?.cancel()
        guard let running, let capture = recording?.capture, let phone = live else { return }
        monitor = Task { [weak self, bridge, identityTask, heartbeatInterval] in
            guard let target = await identityTask?.value else { return }
            var failures = 0
            var size = -1
            while !Task.isCancelled {
                do { try await Task.sleep(for:heartbeatInterval) } catch { return }
                guard running.isRunning else { return }
                let current = (try? capture.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
                defer { size = current }
                if current > size { failures = 0; continue }
                let id = await ResumeTarget.read(target.property, from:phone, using:bridge)
                guard !Task.isCancelled, let self, self.running === running,
                      running.isRunning, !self.stopping else { return }
                failures = id == target.value ? 0 : failures + 1
                if failures >= 3 {
                    let latest = (try? capture.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
                    if latest > current { failures = 0; continue }
                    self.stalled = true
                    self.interrupt(running)
                    return
                }
            }
        }
    }

    private func finished(_ process: Process) async {
        guard process === running else { return }
        monitor?.cancel()
        monitor = nil
        running = nil
        let code = process.terminationStatus
        let requested = stopping
        let end: RecordingEnd
        if requested { end = .requested }
        else if stalled { end = .disconnected }
        else if process.terminationReason == .uncaughtSignal { end = .interrupted }
        else if code == 2 { end = .disconnected }
        else if code == 0 { end = .mirrorClosed }
        else { end = .interrupted }
        stalled = false
        log.notice("Mirror ended, code \(code), stop requested: \(requested)")
        guard let plan = recording else {
            if code != 0 && !requested { error = "Mirror interrupted. Check Wireless debugging and your Wi-Fi, then try again." }
            live = nil
            stopping = false
            return
        }
        let hasData = ((try? plan.capture.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0) > 0
        let startupFailed = !requested && part > 1 && !hasData && code == 1 && process.terminationReason == .exit
        if !startupFailed || FileManager.default.fileExists(atPath:plan.capture.path) {
            enqueueExport(plan, end:end)
        }
        if (end == .disconnected || startupFailed), identityTask != nil, quitReply == nil {
            if hasData || retryDeadline == nil { retryDeadline = .now.advanced(by: retryLimit) }
            beginRecovery()
        } else {
            await finishSession()
        }
    }

    // Exports run in order, independently of the next mirror. Even a long
    // rotation conversion must not add to the outage.
    private func enqueueExport(_ plan: Recording, end: RecordingEnd) {
        let previous = exportTail
        exportTail = Task {
            await previous?.value
            let result = await Task.detached(priority:.utility) { try plan.finish() }.result
            switch result {
            case .success(let info):
                log.notice("Verified MP4, packets: \(info.frames)")
                clips.append(Receipt(end:end, movie:plan.destination, duration:info.duration, recovery:nil))
            case .failure(let failure):
                let kind = (failure as? Recording.Failure).map { String(describing:$0) } ?? "file access"
                log.error("Recording export failed: \(kind, privacy:.public)")
                let kept = FileManager.default.fileExists(atPath:plan.capture.path)
                clips.append(Receipt(end:end, movie:nil, duration:nil, recovery:kept ? plan.capture : nil))
            }
        }
    }

    private func beginRecovery() {
        if let retryDeadline {
            let interval = ContinuousClock.now.duration(to:retryDeadline).components
            retryUntil = Date().addingTimeInterval(Double(interval.seconds) + Double(interval.attoseconds) / 1e18)
        }
        reconnecting = true
        recoveryTask = Task {
            guard let target = await identityTask?.value, let firstDestination, let retryDeadline else {
                if !Task.isCancelled {
                    recoveryMessage = "Couldn’t verify the original phone. Reconnect manually."
                    await finishSession()
                }
                return
            }
            var attempt = 0
            while !Task.isCancelled && ContinuousClock.now < retryDeadline {
                do { try await Task.sleep(for:retryInterval) } catch { return }
                guard !Task.isCancelled, ContinuousClock.now < retryDeadline else { break }
                let found = await target.attempt(using:bridge, nearby:bonjour.services, attempt:attempt)
                attempt += 1
                guard !Task.isCancelled, reconnecting, ContinuousClock.now < retryDeadline else { break }
                guard let found else { continue }
                do {
                    let (next, index) = try Recording.nextPart(of:firstDestination, startingAt:part + 1)
                    part = index
                    guard startProcess(found, plan:next) else {
                        recoveryMessage = "Couldn’t restart scrcpy. Start a new recording manually."
                        break
                    }
                    selected = found.id
                    reconnecting = false
                    recoveryTask = nil
                    monitorConnection()
                    return
                } catch {
                    recoveryMessage = "Couldn’t create the next clip. Check the save folder."
                    break
                }
            }
            guard !Task.isCancelled else { return }
            if recoveryMessage == nil { recoveryMessage = "Retry time expired. Check Wireless debugging and reconnect. Pair again if Android asks." }
            await finishSession()
        }
    }

    private func finishSession() async {
        stopping = true
        reconnecting = false
        exporting = true
        recoveryTask = nil
        retryDeadline = nil
        identityTask?.cancel()
        identityTask = nil
        await exportTail?.value
        exportTail = nil
        receipt = clips.last
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        recording = nil
        live = nil
        exporting = false
        stopping = false
        if let reply = quitReply {
            quitReply = nil
            reply(!clips.isEmpty && clips.allSatisfy { $0.movie != nil })
        }
    }

    func stop() {
        guard !stopping else { return }
        if reconnecting {
            stopping = true
            recoveryTask?.cancel()
            reconnecting = false
            recoveryMessage = "Reconnection canceled. No further clips will start."
            Task { await finishSession() }
            return
        }
        guard let running else { return }
        stopping = true
        log.notice("Stop requested in Airglass")
        monitor?.cancel()
        interrupt(running)
    }

    private func interrupt(_ process: Process) {
        guard process.isRunning else { return }
        process.interrupt()
        DispatchQueue.main.asyncAfter(deadline:.now()+5) {
            if process.isRunning { process.terminate() }
        }
    }

    func requestTermination(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard recording != nil else {
            stop()
            return .terminateNow
        }
        if !stopping && !reconnecting {
            let prompt = NSAlert()
            prompt.messageText = "Stop recording and quit Airglass?"
            prompt.informativeText = "Airglass will stop the mirror and finish saving the MP4 before quitting."
            prompt.addButton(withTitle: "Keep Recording")
            prompt.addButton(withTitle: "Save and Quit")
            guard prompt.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
            guard recording != nil else { return .terminateNow }
        }
        quitReply = { ok in app.reply(toApplicationShouldTerminate: ok) }
        stop()
        return .terminateLater
    }
}
