import SwiftUI
import AppKit

struct AndroidPeer: Decodable {
    var HostName: String
    var TailscaleIPs: [String]?
    var OS: String
    var Online: Bool
    var ip: String { TailscaleIPs?.first(where: { $0.hasPrefix("100.") }) ?? "" }
}
struct Net: Decodable {
    var BackendState: String
    var TailscaleIPs: [String]?
    var Peer: [String: AndroidPeer]?
}
func inspectNetwork() -> Net? {
    let p = Process(), pipe = Pipe()
    let paths = ["/usr/local/bin/tailscale","/opt/homebrew/bin/tailscale","/Applications/Tailscale.app/Contents/MacOS/Tailscale"]
    guard let cli = paths.first(where: FileManager.default.isExecutableFile) else {return nil}
    p.executableURL = URL(fileURLWithPath:cli)
    p.arguments = ["status","--json"]
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do {
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return try JSONDecoder().decode(Net.self, from: data)
    } catch { return nil }
}

@MainActor final class PrivateReceiver: ObservableObject {
    @Published var mac = ""
    @Published var phones: [AndroidPeer] = []
    @Published var chosen = ""
    @Published var status = "Checking Tailscale…"
    @Published var running = false
    @Published var live = false
    @Published var previewOpen = false
    @Published var direct = true
    @Published var failure = ""
    @Published var page = 0
    @Published var record = true
    @Published var received = false
    private var server: Process?
    private var player: Process?
    private var buffer = ""
    private var polling = false
    private var publisher: String?
    let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Airglass Receiver")

    var folder: URL { home.appendingPathComponent("live/airglass") }
    var known: Bool { !mac.isEmpty && phones.contains { $0.ip == chosen } }
    var ready: Bool { known && phones.contains { $0.ip == chosen && $0.Online } }
    func refresh() async {
        guard !running, !polling else { return }
        polling = true
        defer { polling = false }
        let net = await Task.detached { inspectNetwork() }.value
        guard !running else { return }
        guard let net, net.BackendState == "Running", let ip = net.TailscaleIPs?.first(where: { $0.hasPrefix("100.") }) else {
            mac = ""; phones = []; chosen = ""; status = "Connect Tailscale on this Mac"
            return
        }
        mac = ip
        phones = (net.Peer ?? [:]).values.filter { $0.OS.lowercased() == "android" && !$0.ip.isEmpty }.sorted { $0.HostName < $1.HostName }
        if !phones.contains(where: { $0.ip == chosen }) {
            chosen = phones.first(where: { $0.Online })?.ip ?? phones.first?.ip ?? ""
        }
        status = ready ? "Phone online" : known ? "Phone offline · you can start listening now" : "Waiting for Android on Tailscale"
    }
    func start() {
        guard !running, known else { return }
        received = false; publisher = nil
        failure = ""; buffer = ""
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let config = try String(contentsOf: Bundle.main.url(forResource:"template",withExtension:"yml")!, encoding:.utf8)
                .replacingOccurrences(of:"MAC_TAILSCALE_IP",with: mac)
                .replacingOccurrences(of:"PHONE",with:chosen)
                .replacingOccurrences(of:"DIRECTORY",with:home.path.replacingOccurrences(of:"'",with:"''"))
                .replacingOccurrences(of:"record: true",with:record ? "record: true" : "record: false")
            let file = home.appendingPathComponent(".airglass.yml")
            try config.write(to:file,atomically:true,encoding:.utf8)
            let p = Process(), pipe = Pipe()
            p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/mediamtx")
            p.arguments = [file.path]
            p.standardOutput = pipe
            p.standardError = pipe
            pipe.fileHandleForReading.readabilityHandler = { [weak self, weak p] handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; return }
                let msg = String(decoding:data,as:UTF8.self)
                DispatchQueue.main.async {
                    guard let self, let p, self.server === p else { return }
                    self.buffer += msg
                    while let i = self.buffer.firstIndex(of:"\n") {
                        let line = String(self.buffer[..<i])
                        self.buffer.removeSubrange(...i)
                        self.receive(line)
                    }
                }
            }
            p.terminationHandler = { [weak self] proc in
                DispatchQueue.main.async {
                    guard let self, self.server === proc else { return }
                    self.server = nil; self.running = false; self.live = false; self.closePlayer()
                    self.status = "Receiver stopped"; self.page = 1
                    if self.failure.isEmpty { self.failure = "Close any other Airglass Receiver window, then try again." }
                }
            }
            try p.run()
            server = p; running = true; page = 2; status = "Starting receiver…"
        } catch { failure = error.localizedDescription }
    }
    func receive(_ s: String) {
        if s.contains("[RTMP] started") { status = "Listening for video" }
        if s.contains("is publishing to path") {
            publisher = s.components(separatedBy:"[conn ").last?.components(separatedBy:"]").first
            live = true; received = true; status = record ? "Recording" : "Mirroring"; failure = ""; preview()
        } else if s.contains("[recorder] recording stopped") || (s.contains("[RTMP]") && s.contains("closed:") && live && publisher.map { s.contains("[conn "+$0+"]") } == true) {
            publisher = nil; live = false; closePlayer(); status = "Ready to reconnect"
        } else if s.contains("ERR") || (s.contains("[recorder]") && s.contains("WAR")) {
            failure = s.contains("address already in use") ? "Close the separate Airglass Receiver, then start again." : String(s.suffix(140))
        }
    }
    func preview() {
        guard live && !previewOpen else { return }
        let p = Process()
        if direct {
            p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Airglass Direct.app/Contents/MacOS/Direct")
            p.arguments = ["--once"]
        } else {
            p.executableURL = URL(fileURLWithPath:"/opt/homebrew/bin/ffplay")
            p.arguments = ["-hide_banner","-loglevel","error","-rtsp_transport","tcp","-an","-autoexit","-framedrop","-flags","low_delay","-probesize","65536","-analyzeduration","150000","-window_title","Airglass • Live preview","-i","rtsp://127.0.0.1:18554/live/airglass"]
        }
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] proc in DispatchQueue.main.async {
            if let self, self.player === proc { self.player = nil; self.previewOpen = false }
        } }
        do { try p.run(); player = p; previewOpen = true }
        catch { failure = "Preview unavailable. " + error.localizedDescription }
    }
    func closePlayer() {
        if let player, player.isRunning { player.terminate() }
        player = nil; previewOpen = false
    }
    func stop() {
        page = 1
        let previous = server
        server = nil
        if let previous, previous.isRunning { previous.interrupt(); previous.waitUntilExit() }
        failure = ""
        closePlayer()
        running = false; live = false; status = "Receiver stopped"
    }
}
