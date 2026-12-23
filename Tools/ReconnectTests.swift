import Foundation

/// The fixture adb never communicates with a real device. Change its connection
/// port and authorization while actual child processes and MP4 exports run.
@MainActor
enum ReconnectTests {
    static func wait(_ message: String, until ready: () -> Bool) async throws {
        for _ in 0..<300 {
            if ready() { return }
            try await Task.sleep(for:.milliseconds(50))
        }
        fatalError(message)
    }

    static func run(in directory: URL) async throws {
        func url(_ name: String) -> URL { directory.appendingPathComponent(name) }
        func put(_ name: String, _ string: String) throws {
            try string.write(to:url(name), atomically:true, encoding:.utf8)
        }
        func read(_ name:String) -> String {
            (try? String(contentsOf:url(name), encoding:.utf8)) ?? ""
        }
        try put("test-adb", #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        mode=$(cat mode)
        case "$1" in
        -s)
          case "$2" in
            192.0.2.10:31111) if [ "$mode" = stall ]; then exit 1; fi; echo ORIGIN123 ;;
            192.0.2.50:35555) echo OTHER456 ;;
            192.0.2.20:32222)
              if [ "$mode" = wrong ]; then echo OTHER456; else echo ORIGIN123; fi ;;
            adb-ORIGIN123-third._adb-tls-connect._tcp) echo ORIGIN123 ;;
            *) exit 1 ;;
          esac ;;
        mdns)
          echo "adb-ORIGIN123-two _adb-tls-connect._tcp 192.0.2.20:32222"
          echo "adb-ORIGIN123-wrong _adb-tls-pairing._tcp 192.0.2.15:30000" ;;
        devices)
          echo "192.0.2.50:35555 device model:Same_Model"
          case "$mode" in
            wrong) echo "192.0.2.20:32222 device model:Same_Model" ;;
            revoked) echo "192.0.2.20:32222 unauthorized" ;;
            online) if [ -f joined ]; then echo "192.0.2.20:32222 device model:Same_Model"; fi ;;
            third) echo "adb-ORIGIN123-third._adb-tls-connect._tcp device model:Same_Model" ;;
          esac ;;
        connect)
          echo "$2" >> attempts
          if [ "$mode" = slow ]; then sleep 0.7; fi
          if [ "$2" = 192.0.2.20:32222 ] && { [ "$mode" = online ] || [ "$mode" = slow ]; }; then
            touch joined; echo "connected to $2"
          else echo "failed to connect to $2"; fi ;;
        pair) echo "unexpected pairing attempt" >> launches; exit 1 ;;
        esac
        """#)
        try put("test-mirror", #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        echo "$1" >> launches
        for arg in "$@"; do
          case "$arg" in
            --record=*) cp portrait.mkv "${arg#--record=}" ;;
          esac
        done
        if [ -f manual ]; then
          trap 'exit 0' INT TERM
          while true; do sleep 0.1; done
        fi
        case "$1" in
          --serial=192.0.2.10:31111) exit 2 ;;
          --serial=192.0.2.20:32222) echo third > mode; exit 2 ;;
          *) exit 0 ;;
        esac
        """#)
        for name in ["test-adb","test-mirror"] {
            try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:url(name).path)
        }
        let bridge = Bridge(adb:url("test-adb").path, scrcpy:url("test-mirror").path)
        let original = Phone(id:"192.0.2.10:31111",model:"Same Model")
        func start(_ name:String, limit:Duration = .seconds(10), enabled:Bool = true) throws -> Session {
            try put("attempts","")
            try put("launches","")
            let session = Session(bridge)
            session.autoResume = enabled
            session.retryInterval = .milliseconds(100)
            session.retryLimit = limit
            session.heartbeatInterval = .milliseconds(200)
            session.launch(original, plan:try Recording(destination:url(name+".mp4")))
            return session
        }

        try put("mode","wrong")
        try put("Flight - Part 02.mp4","unrelated recording")
        let session = try start("Flight")
        try await wait("Waiting for attempt on changed port") { !read("attempts").isEmpty && session.clips.count == 1 }
        precondition(session.reconnecting && read("launches").split(separator:"\n").count == 1)
        let first = try Data(contentsOf:url("Flight.mp4"))
        try put("mode","online")
        try await wait("Multiple reconnects should end when the mirror closes") { session.live == nil }
        precondition(session.clips.map { $0.movie?.lastPathComponent } ==
            ["Flight.mp4","Flight - Part 03.mp4","Flight - Part 04.mp4"])
        precondition(session.clips.map(\.end) == [.disconnected,.disconnected,.mirrorClosed])
        precondition(read("launches").split(separator:"\n") == ["--serial=192.0.2.10:31111","--serial=192.0.2.20:32222","--serial=adb-ORIGIN123-third._adb-tls-connect._tcp"])
        precondition(read("attempts").split(separator:"\n").allSatisfy { $0 == "192.0.2.20:32222" })
        precondition(read("Flight - Part 02.mp4") == "unrelated recording")
        let firstAfter = try Data(contentsOf:url("Flight.mp4"))
        precondition(first == firstAfter && !first.isEmpty)
        print("PASS  Identity check, IP and port change, two drops, native adb reconnect, numbered clips and no overwrite")

        try put("mode","revoked")
        let timeout = try start("Revoked",limit:.seconds(1))
        try await wait("Retry deadline ignored") { timeout.live == nil }
        precondition(timeout.recoveryMessage?.contains("expired") == true && timeout.receipt?.movie != nil)
        precondition(read("launches").split(separator:"\n").count == 1)
        try put("mode","slow")
        let cancel = try start("Cancel")
        try await wait("Missing in-flight connection") { !read("attempts").isEmpty }
        cancel.stop()
        try put("mode","online")
        try await wait("Cancel should finish saving") { cancel.live == nil }
        try await Task.sleep(for:.seconds(1))
        precondition(cancel.receipt?.movie != nil && !cancel.reconnecting && read("launches").split(separator:"\n").count == 1)
        let disabled = try start("Disabled",enabled:false)
        try await wait("Disabled reconnect should end on disconnect") { disabled.live == nil }
        precondition(read("attempts").isEmpty && disabled.clips.count == 1)
        try put("manual","")
        let manual = try start("Manual")
        try await wait("Mock process not ready") { !read("launches").isEmpty }
        try await Task.sleep(for:.milliseconds(200))
        manual.stop()
        try await wait("Manual stop never completed") { manual.live == nil }
        precondition(manual.receipt?.end == .requested && read("attempts").isEmpty)
        print("PASS  Revoked permission, retry timeout, cancellation during connect, opt-out and manual stop")

        let stalled = try start("Stalled")
        try await wait("No active test mirror") { !read("launches").isEmpty }
        try await Task.sleep(for:.seconds(1))
        precondition(stalled.live != nil && !stalled.reconnecting)
        try put("mode","stall")
        try await wait("Unresponsive transport did not trigger retries") { stalled.reconnecting }
        stalled.stop()
        try await wait("Stalled capture did not save") { stalled.live == nil }
        precondition(stalled.receipt?.end == .disconnected && stalled.receipt?.movie != nil)
        print("PASS  Healthy static screen stays live, stalled transport enters recovery")
    }
}
