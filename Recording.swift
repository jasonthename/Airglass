import Foundation

/// scrcpy changes the H.264 dimensions when Android rotates. Keep a recoverable
/// capture next to the destination until a constant-size movie has been verified.
struct Recording: Sendable {
    let destination: URL
    let capture: URL
    private let staging: URL
    private let ffmpeg: URL
    private let ffprobe: URL
    private let original: FileIdentity?

    enum Failure: Error { case tools, probe, export, verification, changedDestination }
    struct Metadata {
        let sizes: Set<String>
        let frames: Int
        let duration: Double?
    }

    init(destination: URL, allowReplacement: Bool = true) throws {
        let fm = FileManager.default
        guard let bin = ["/opt/homebrew/bin", "/usr/local/bin"].first(where: {
            fm.isExecutableFile(atPath: $0 + "/ffmpeg") && fm.isExecutableFile(atPath: $0 + "/ffprobe")
        }) else { throw Failure.tools }
        ffmpeg = URL(fileURLWithPath: bin + "/ffmpeg")
        ffprobe = URL(fileURLWithPath: bin + "/ffprobe")
        self.destination = destination
        original = try Self.fileIdentity(destination)
        if !allowReplacement && original != nil { throw Failure.changedDestination }
        let folder = destination.deletingLastPathComponent()
        let key = UUID().uuidString
        capture = folder.appendingPathComponent("Airglass Capture " + key + ".mkv")
        staging = folder.appendingPathComponent(".Airglass-" + key + ".mp4")
    }

    // Detect another process writing to the selected name during a session.
    private struct FileIdentity: Equatable {
        let inode: UInt64
        let modified: Date
        let size: UInt64
    }
    private static func fileIdentity(_ url: URL) throws -> FileIdentity? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let inode = attributes[.systemFileNumber] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date,
              let size = attributes[.size] as? NSNumber else { throw Failure.changedDestination }
        return FileIdentity(inode: inode.uint64Value, modified: modified, size: size.uint64Value)
    }

    private func run(_ tool: URL, _ arguments: [String], failure: Failure) throws -> Data {
        let p = Process()
        p.executableURL = tool
        p.arguments = arguments
        p.standardInput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let output = Pipe()
        p.standardOutput = output
        try p.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw failure }
        return data
    }

    // Every new scrcpy encoder configuration starts with a keyframe.
    func inspect(_ url: URL) throws -> Metadata {
        let data = try run(ffprobe, [
            "-v", "error", "-select_streams", "v:0", "-skip_frame", "nokey", "-show_frames",
            "-count_packets", "-show_entries", "frame=width,height:stream=nb_read_packets:format=duration",
            "-of", "compact=p=0:nk=0", url.path
        ], failure: .probe)
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        let sizes = Set(lines.filter { $0.hasPrefix("width=") }.map {
            $0.split(separator: "|").prefix(2).joined(separator: "|")
        })
        func value(_ prefix: String) -> String {
            lines.first(where: { $0.hasPrefix(prefix) }).map { String($0.dropFirst(prefix.count)) } ?? ""
        }
        guard !sizes.isEmpty, let frames = Int(value("nb_read_packets=")), frames > 0 else { throw Failure.probe }
        return Metadata(sizes: sizes, frames: frames, duration: Double(value("duration=")))
    }

    /// Run off the main actor. Never discard the capture on a failed export.
    func finish() throws -> Metadata {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: staging) }
        let source = try inspect(capture)
        var args = ["-nostdin", "-v", "error", "-xerror", "-n", "-noautorotate", "-display_rotation:v:0", "0",
                    "-i", capture.path, "-map", "0:v:0", "-map_metadata", "-1", "-an"]
        if source.sizes.count == 1 {
            args += ["-c:v", "copy"]
        } else {
            // Reinitialize filters on size changes, preserve timestamps and fit
            // both orientations inside a single canvas without stretching.
            let fit = "scale=1920:1080:force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos"
            args += ["-vf", fit + ",pad=1920:1080:(ow-iw)/2:(oh-ih)/2:black,setsar=1,format=yuv420p",
                     "-c:v", "libx264", "-threads", "6", "-preset", "veryfast", "-crf", "16",
                     "-fps_mode", "vfr", "-enc_time_base", "1:90000"]
        }
        args += ["-movflags", "+faststart", staging.path]
        _ = try run(ffmpeg, args, failure: .export)
        let result = try inspect(staging)
        guard result.sizes.count == 1, source.frames == result.frames,
              let duration = result.duration, duration > 0,
              source.duration.map({ abs(duration - $0) < 0.5 }) ?? true else { throw Failure.verification }
        guard try Self.fileIdentity(destination) == original else { throw Failure.changedDestination }
        if original == nil {
            try fm.moveItem(at: staging, to: destination)
        } else {
            _ = try fm.replaceItemAt(destination, withItemAt: staging)
        }
        try? fm.removeItem(at: capture)
        return result
    }
}

enum RecordingEnd {
    case requested, mirrorClosed, disconnected, interrupted
    var explanation: String {
        switch self {
        case .requested: return "Recording stopped in Airglass."
        case .mirrorClosed: return "The mirror window closed, ending this recording."
        case .disconnected: return "The phone disconnected. Check Wi-Fi and Wireless debugging before reconnecting."
        case .interrupted: return "The mirror stopped unexpectedly. Check the phone connection and available disk space."
        }
    }
}

struct Receipt {
    let end: RecordingEnd
    let movie: URL?
    let duration: Double?
    let recovery: URL?
    var length: String {
        let seconds = Int((duration ?? 0).rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
