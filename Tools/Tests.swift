import Foundation
import CoreImage
import Vision

@main
struct Tests {
    @MainActor static func main() async throws {
        let receiver = PrivateReceiver()
        receiver.mac = "100.64.0.2"
        receiver.phones = [AndroidPeer(HostName:"Test",TailscaleIPs:["100.65.0.3"],OS:"android",Online:false)]
        precondition(!receiver.known && !receiver.ready)
        receiver.chosen = "100.65.0.3"
        precondition(receiver.known && !receiver.ready)
        receiver.phones[0].Online = true
        precondition(receiver.ready)
        receiver.previewOpen = true
        receiver.receive("[RTMP] [conn 100.65.0.3:45678] is publishing to path 'live/airglass'")
        precondition(receiver.live && receiver.received)
        receiver.receive("[RTMP] [conn 100.65.0.4:45679] closed: no permission")
        precondition(receiver.live)
        receiver.receive("[RTMP] [conn 100.65.0.3:45678] closed: EOF")
        precondition(!receiver.live && !receiver.previewOpen)
        print("PASS  Tailscale selection, offline listener, publisher identity and disconnect")
        let bad = ["", "192.168.1.10", "127.0.0.1:0", "192.168.1.5:65000 foo", "300.1.2.3:33333", "host:5555", "10.0.0.2:65536", "10.0.0.4:-1","--help"]
        for value in bad { precondition(Endpoint(value) == nil, value) }
        precondition(Endpoint(" 192.168.1.10:41235 ")?.address == "192.168.1.10:41235")
        precondition(Endpoint("[fd00::1]:45678")?.port == 45678)
        let services = Service.parse("""
        List of discovered mdns services
        adb-example _adb-tls-connect._tcp. 192.168.1.8:41235
        adb-other _adb-tls-pairing._tcp 192.168.1.8:37123
        adb-wrong _adb._tcp 192.168.1.7:5555
        """)
        let ready = """
        List of devices attached
        ABC123 device usb:0-1 model:Usb
        emulator-5554 device product:sdk
        192.168.1.8:41235 device model:Galaxy_S26_Ultra
        adb-example._adb-tls-connect._tcp device model:Galaxy_S26_Ultra
        192.168.1.9:41235 offline
        192.168.1.10:41235 unauthorized
        """
        let phones = Phone.parse(ready,services:services)
        precondition(phones.count == 1 && phones[0].model == "Galaxy S26 Ultra")
        precondition(services.count == 2)
        precondition(!Reply(success:true,output:"failed to connect to 192.168.1.8:33333").connected)
        print("PASS  Address validation, multiple transports, unauthorized and offline states")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        func file(_ name:String) -> URL { dir.appendingPathComponent(name) }
        func write(_ name:String, _ text:String) throws {
            try Data(text.utf8).write(to:file(name))
        }
        try write("adb",#"""
        #!/bin/sh
        cd "$(dirname "$0")"
        case "$1" in
        devices) if [ -f connected ]; then cat phones; else echo "List of devices attached"; fi;;
        mdns) cat services;;
        pair) read -r code
          if [ "$#" -eq 2 ] && [ "$code" = "$(cat expected)" ] && [ "$2" = '192.168.1.8:37123' ]; then
             echo "Successfully paired to $2 [guid=adb-example]"
          else echo 'Failed: incorrect pairing code'; exit 1; fi;;
        connect) if [ "$2" = '192.168.1.8:41235' ]; then touch connected; echo "connected to $2"; else echo 'failed to connect'; fi;;
        esac
        """#)
        try write("scrcpy", "#!/bin/sh\nexit 0\n")
        for name in ["adb","scrcpy"] { try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:file(name).path) }
        try write("phones",ready)
        try write("services","adb-example _adb-tls-connect._tcp 192.168.1.8:41235")
        try write("expected","012345")
        let tools = Bridge(adb:file("adb").path,scrcpy:file("scrcpy").path)
        let session = Session(tools)
        session.go(.pair)
        session.mode(false)
        session.pairText = "192.168.1.8:37123"
        session.code = "012345"
        precondition(session.validCode)
        await session.pair(session.pairingEndpoint!,secret:"999999")
        precondition(session.error != nil && session.code.isEmpty)
        await session.pair(session.pairingEndpoint!,secret:"012345")
        precondition(session.chosen == phones.first && session.page == .mirror)
        let command = tools.mirror(session.chosen!,recording:file("My screen.mkv"))
        let args = command.arguments!
        for arg in ["--serial=192.168.1.8:41235","--no-control","--no-audio","--max-size=1920","--max-fps=30","--video-bit-rate=8M","--record-format=mkv","--video-codec=h264","--record="+file("My screen.mkv").path] {
            precondition(args.contains(arg))
        }
        session.startMirror()
        precondition(session.live != nil)
        try await Task.sleep(nanoseconds:500_000_000)
        precondition(session.live == nil)
        print("PASS  Mocked wrong code, leading zero, pairing, automatic connection, scrcpy start and exit, capture arguments")
        let qr = Session(tools)
        qr.go(.pair)
        let ticket = qr.ticket!
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let bitmap = qr.pairingImage!
        let canvas = CIImage(cgImage:bitmap).composited(over:CIImage(color:.white).cropped(to:CGRect(x:-50,y:-50,width:bitmap.width+100,height:bitmap.height+100)))
        try VNImageRequestHandler(ciImage:canvas).perform([request])
        precondition(request.results?.first?.payloadStringValue == ticket.payload)
        precondition(ticket.match(services) == nil)
        try write("services","")
        let nativePair = Service(name:ticket.name, pairing:true, target:Endpoint("192.168.1.8:37123")!)
        await qr.scan(additionalServices:[Service(name:"studio-other",pairing:true,target:nativePair.target)])
        precondition(qr.ticket?.name == ticket.name)

        try write("expected",ticket.password)
        await qr.scan(additionalServices:[nativePair])
        precondition(qr.pairingImage == nil && qr.ticket == nil && qr.page == .mirror && qr.chosen?.service == "adb-example")
        qr.connectText = "192.168.1.8:37123"
        await qr.connect()
        precondition(qr.error?.contains("pairing port") == true)
        print("PASS  Native discovery fallback when adb reports no services")
        let multiple = Session(tools)
        await multiple.scan()
        precondition(multiple.page == .mirror && multiple.phones.count == 2 && multiple.chosen == nil)
        try write("services","adb-example _adb-tls-connect._tcp 192.168.1.8:41235")
        let reconnect = Session(tools)
        await reconnect.scan()
        precondition(reconnect.page == .mirror && reconnect.chosen != nil)
        print("PASS  QR image decoded by Vision, exact service match, mocked QR pairing, pairing-port guard, reopen")
        try await RecordingTests.run(in:dir)
        try await ReconnectTests.run(in:dir)
    }
}
