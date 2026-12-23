import Foundation
import AVFoundation

enum RecordingTests {
    static func generate(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["ffmpeg", "-v", "error", "-nostdin"] + arguments
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
    }

    @MainActor static func run(in directory: URL) async throws {
        func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
        let fm = FileManager.default
        let portrait = file("portrait.mkv")
        let landscape = file("landscape.mkv")
        for (source, target) in [("red:s=180x320", portrait), ("blue:s=320x180", landscape)] {
            try generate(["-f","lavfi","-i","color=c=" + source + ":r=10:d=1",
                          "-c:v","libx264","-bf","0","-pix_fmt","yuv420p",target.path])
        }
        let list = file("concat.txt")
        try "file portrait.mkv\nfile landscape.mkv\nfile portrait.mkv\n".write(to:list, atomically:true, encoding:.utf8)
        let fixture = file("mixed.mkv")
        try generate(["-f","concat","-i",list.path,"-c","copy",fixture.path])

        let single = try Recording(destination:file("single.mp4"))
        try fm.copyItem(at:portrait,to:single.capture)
        let singleResult = try single.finish()
        precondition(singleResult.sizes == ["width=180|height=320"] && singleResult.frames == 10)
        precondition(!fm.fileExists(atPath:single.capture.path))
        print("PASS  Single orientation preserves native dimensions")

        // Simulate scrcpy disconnecting after a capture with two rotations.
        let mirror = file("mock-disconnect")
        try #"""
        #!/bin/sh
        for arg in "$@"; do
          case "$arg" in
            --record=*) cp "$(dirname "$0")/mixed.mkv" "${arg#--record=}" ;;
          esac
        done
        exit 2
        """#.write(to:mirror, atomically:true, encoding:.utf8)
        try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:mirror.path)
        let session = Session(Bridge(adb:"/usr/bin/false",scrcpy:mirror.path))
        let rotated = try Recording(destination:file("movie with spaces.mp4"))
        session.launch(Phone(id:"192.0.2.1:30001",model:"Test"), plan:rotated)
        for _ in 0..<300 where session.live != nil { try await Task.sleep(nanoseconds:100_000_000) }
        precondition(session.receipt?.movie == rotated.destination && session.receipt?.end == .disconnected)
        let result = try rotated.inspect(rotated.destination)
        precondition(result.sizes == ["width=1920|height=1080"] && result.frames == 30)
        precondition(abs((result.duration ?? 0) - 3) < 0.1)
        let decoder = AVAssetImageGenerator(asset:AVURLAsset(url:rotated.destination))
        decoder.requestedTimeToleranceBefore = .zero
        decoder.requestedTimeToleranceAfter = .zero
        for second in [0.5,1.5,2.5] {
            let (frame, _) = try await decoder.image(at:CMTime(seconds:second,preferredTimescale:600))
            precondition(frame.width == 1920 && frame.height == 1080)
            var pixel = [UInt8](repeating:0,count:4)
            let center = frame.cropping(to:CGRect(x:960,y:540,width:1,height:1))!
            pixel.withUnsafeMutableBytes { p in
                let context = CGContext(data:p.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                                        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
                context.draw(center,in:CGRect(x:0,y:0,width:1,height:1))
            }
            precondition(second == 1.5 ? pixel[2] > 180 : pixel[0] > 180)
        }
        print("PASS  Simulated disconnect saves portrait → landscape → portrait, decoded by AVFoundation")

        let bad = try Recording(destination:file("existing.mp4"))
        try Data("invalid movie".utf8).write(to:bad.capture)
        do { _ = try bad.finish(); preconditionFailure("Invalid recording accepted") }
        catch Recording.Failure.probe {}
        precondition(fm.fileExists(atPath:bad.capture.path) && !fm.fileExists(atPath:bad.destination.path))

        let conflict = try Recording(destination:file("conflict.mp4"))
        try fm.copyItem(at:portrait,to:conflict.capture)
        let sentinel = Data("separate file".utf8)
        try sentinel.write(to:conflict.destination)
        do { _ = try conflict.finish(); preconditionFailure("Changed destination replaced") }
        catch Recording.Failure.changedDestination {}
        let saved = try Data(contentsOf:conflict.destination)
        precondition(saved == sentinel && fm.fileExists(atPath:conflict.capture.path))
        let replacement = try Recording(destination:conflict.destination)
        try fm.copyItem(at:portrait,to:replacement.capture)
        _ = try replacement.finish()
        let verified = try replacement.inspect(replacement.destination)
        precondition(verified.frames == 10)
        print("PASS  Export failure retains capture, competing writes are protected, approved replacement works")
    }
}
