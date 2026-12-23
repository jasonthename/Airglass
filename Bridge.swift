import Foundation
import Network

struct Endpoint: Equatable, Hashable {
    let host: String
    let port: UInt16
    var address: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }
    init?(_ input: String) {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colon = s.lastIndex(of: ":") else { return nil }
        let p = s[s.index(after: colon)...]
        guard p.allSatisfy({ $0.isASCII && $0.isNumber }), let n = UInt16(p), n > 0 else { return nil }
        var h = String(s[..<colon])
        if h.hasPrefix("[") && h.hasSuffix("]") {
            h = String(h.dropFirst().dropLast())
            guard IPv6Address(h) != nil else { return nil }
        } else {
            guard IPv4Address(h) != nil else { return nil }
        }
        host = h
        port = n
    }
}

struct Service: Equatable {
    let name: String
    let pairing: Bool
    let target: Endpoint
    static func parse(_ output: String) -> [Self] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard words.count >= 3, let target = Endpoint(words[2]) else { return nil }
            let kind = words[1].trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard ["_adb-tls-pairing._tcp","_adb-tls-connect._tcp"].contains(kind) else { return nil }
            return Self(name: words[0], pairing: kind.contains("pairing"), target: target)
        }
    }
}

struct Phone: Identifiable, Equatable {
    let id: String
    let model: String
    var service: String { id.components(separatedBy: "._adb-tls-connect._tcp")[0] }
    func endpoint(in services: [Service]) -> Endpoint? {
        Endpoint(id) ?? services.first { !$0.pairing && $0.name == service }?.target
    }
    static func parse(_ text: String, services: [Service]) -> [Self] {
        var seen = Set<String>()
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 2, parts[1] == "device",
                  parts[0].contains("._adb-tls-connect._tcp") || Endpoint(parts[0]) != nil else { return nil }
            let model = parts.first { $0.hasPrefix("model:") }.map {
                String($0.dropFirst(6)).replacingOccurrences(of: "_", with: " ")
            } ?? "Android"
            let phone = Self(id: parts[0], model: model)
            guard seen.insert(phone.endpoint(in: services)?.address ?? phone.id).inserted else { return nil }
            return phone
        }
    }
}

struct Ticket {
    let name = "studio-" + UUID().uuidString.prefix(12)
    let password = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20))
    let expires = Date().addingTimeInterval(120)
    var payload: String { "WIFI:T:ADB;S:\(name);P:\(password);;" }
    func match(_ services: [Service]) -> Endpoint? {
        services.first { $0.pairing && $0.name == name }?.target
    }
}

struct Reply {
    let success: Bool
    let output: String
    var paired: Bool { success && output.lowercased().contains("successfully paired") }
    var connected: Bool {
        success && output.split(whereSeparator: \.isNewline).contains {
            $0.hasPrefix("connected to ") || $0.hasPrefix("already connected to ")
        }
    }
}

struct Bridge {
    let adb: String
    let scrcpy: String

    init() {
        let sdk = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Android/sdk/platform-tools"
        func locate(_ name: String, _ base: [String]) -> String {
            base.map { $0 + "/" + name }.first(where: FileManager.default.isExecutableFile) ?? ""
        }
        adb = locate("adb", [sdk, "/opt/homebrew/bin","/usr/local/bin"])
        scrcpy = locate("scrcpy", ["/opt/homebrew/bin","/usr/local/bin"])
    }
    #if TESTING
    init(adb: String, scrcpy: String) { self.adb = adb; self.scrcpy = scrcpy }
    #endif
    var issue: String? {
        if adb.isEmpty { return "Install Android SDK Platform-Tools in Android Studio, then reopen Airglass." }
        if scrcpy.isEmpty { return "Install scrcpy with Homebrew, then reopen Airglass." }
        return nil
    }
    func process(_ path: String, _ args: [String]) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        var vars = ProcessInfo.processInfo.environment
        vars["ADB"] = adb
        vars["PATH"] = URL(fileURLWithPath: adb).deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = vars
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        return p
    }
    func command(_ arguments: [String], secret: String? = nil, timeout: Double = 10) async -> Reply {
        guard !adb.isEmpty else { return Reply(success: false, output: "adb unavailable") }
        return await Task.detached(priority: .userInitiated) {
            let proc = process(adb, arguments)
            let stream = Pipe(), input = Pipe()
            proc.standardOutput = stream
            proc.standardError = stream
            if secret != nil { proc.standardInput = input }
            do { try proc.run() } catch { return Reply(success: false, output: error.localizedDescription) }
            if let secret {
                try? input.fileHandleForWriting.write(contentsOf: Data((secret + "\n").utf8))
                try? input.fileHandleForWriting.close()
            }
            let limit = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now()+timeout, execute: limit)
            let data = stream.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            limit.cancel()
            return Reply(success: proc.terminationStatus == 0, output: String(decoding: data, as: UTF8.self))
        }.value
    }
    func mirror(_ phone: Phone, recording: URL?) -> Process {
        var args = ["--serial=" + phone.id, "--window-title=Airglass  ·  " + phone.model,
                    "--no-control", "--no-audio", "--max-size=1920", "--max-fps=30", "--video-bit-rate=8M"]
        if let recording { args += ["--video-codec=h264", "--record-format=mkv", "--record=" + recording.path] }
        return process(scrcpy, args)
    }
}
