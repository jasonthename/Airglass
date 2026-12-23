import SwiftUI
import AppKit

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let session = Session()
    let receiver = PrivateReceiver()
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if receiver.live {
            let prompt = NSAlert()
            prompt.messageText = "Stop recording and quit Airglass?"
            prompt.informativeText = "Your current clip will be saved. Stop sharing on your phone to end retries."
            prompt.addButton(withTitle: "Keep recording")
            prompt.addButton(withTitle: "Save and quit")
            guard prompt.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        receiver.stop()
        return session.requestTermination(sender)
    }
}

#if !TESTING
@main
struct Airglass: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    var body: some Scene {
        Window("Airglass", id:"airglass") {
            Home(session:delegate.session, receiver:delegate.receiver)
                .preferredColorScheme(.light)
        }.windowStyle(.hiddenTitleBar).windowResizability(.contentSize)
        .commands { CommandGroup(replacing:.newItem) {} }
    }
}
#endif

struct Action: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:15,weight:.semibold)).foregroundStyle(.white)
            .frame(maxWidth:.infinity).frame(height:45)
            .background(blue.opacity(configuration.isPressed ? 0.76 : 1),in:RoundedRectangle(cornerRadius:12))
            .contentShape(Rectangle())
    }
}

struct Home: View {
    @ObservedObject var session: Session
    @ObservedObject var receiver: PrivateReceiver
    @State private var useSender = true
    @StateObject private var wifi = WiFi()
    @State private var network = false
    @State private var help = false
    @State private var confirmStop = false
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                Image(systemName:"rectangle.on.rectangle").font(.system(size:18,weight:.bold)).foregroundStyle(blue)
                Text("Airglass").font(.system(size:18,weight:.bold)).tracking(-0.45)
                Spacer()
                Picker("Connection", selection:$useSender) {
                    Text("Airglass app").tag(true)
                    Text("Wireless debugging").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width:280)
                    .disabled(receiver.running || session.locked || session.exporting || session.reconnecting)
                Spacer()
                if useSender {
                    Label(receiver.mac.isEmpty ? "Tailscale" : "Tailscale connected",systemImage:receiver.mac.isEmpty ? "network" : "lock.fill")
                        .font(.system(size:12.5,weight:.medium)).foregroundStyle(receiver.mac.isEmpty ? secondaryText : blue)
                        .padding(.horizontal,12).frame(height:31).background(mist,in:Capsule())
                } else {
                Button { wifi.refresh(); network.toggle() } label: {
                    HStack(spacing:7) {
                        Image(systemName:wifi.enabled ? "wifi" : "wifi.slash").foregroundStyle(blue)
                        Text(wifi.label).lineLimit(1).truncationMode(.middle)
                        if let strength = wifi.strength {
                            Circle().fill(secondaryText.opacity(0.5)).frame(width:3,height:3)
                            Text(strength).foregroundStyle(secondaryText)
                        }
                        Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))
                    }.font(.system(size:13,weight:.medium)).padding(.horizontal,12).frame(height:31)
                        .background(Color.black.opacity(0.04),in:Capsule())
                }.help("Wi-Fi name and signal strength").popover(isPresented:$network) { NetworkInfo(wifi:wifi) }
                Button { help.toggle() } label: {
                    Image(systemName:"questionmark.circle").font(.system(size:19)).foregroundStyle(secondaryText).frame(width:31,height:31)
                }.help("Connection help").sheet(isPresented:$help) { HelpSheet() }
                }
            }.padding(.leading,86).padding(.trailing,20).frame(height:60)
            if useSender {
                ReceiverFlow(m:receiver)
            } else {
            HStack(spacing:0) {
                ZStack {
                    GridPaper()
                    art
                }.frame(width:344).clipShape(RoundedRectangle(cornerRadius:21))
                VStack(alignment:.leading,spacing:0) {
                    steps
                    Spacer().frame(height:29)
                    switch session.page {
                    case .prepare: prepare
                    case .pair: pairing
                    case .mirror: mirror
                    }
                }.padding(.horizontal,38).padding(.vertical,21).frame(maxWidth:.infinity)
            }.padding(.leading,18).padding(.bottom,18)
            }
        }.font(.system(size:14)).foregroundStyle(ink).tint(blue).buttonStyle(.plain)
        .frame(width:848,height:596).background(.white).ignoresSafeArea()
        .onChange(of: session.live) { _, phone in
            if phone == nil { confirmStop = false }
            let window = NSApp.windows.first { $0.identifier?.rawValue == "airglass" || $0.title == "Airglass" }
            window?.standardWindowButton(.closeButton)?.isEnabled = phone == nil || !session.record
        }
        .onChange(of: session.reconnecting) { _, active in
            if active { confirmStop = false }
        }
        .onChange(of:useSender) { _, sender in
            if sender && session.page == .pair { session.go(.prepare) }
        }
        .task(id:useSender) { if !useSender { await session.poll() } }
        .task(id:useSender) {
            guard !useSender else { return }
            while !Task.isCancelled {
                wifi.refresh()
                try? await Task.sleep(nanoseconds:5_000_000_000)
            }
        }
    }
    @ViewBuilder var art: some View {
        if session.reconnecting {
            VStack(spacing:22) {
                Image(systemName:"wifi.exclamationmark").font(.system(size:62,weight:.medium))
                Text("Recording paused").font(.headline)
            }.foregroundStyle(blue)
        } else if session.exporting || session.receipt != nil {
            let failed = session.receipt != nil && session.clips.contains { $0.movie == nil }
            VStack(spacing:22) {
                Image(systemName: session.exporting ? "film.stack" : failed ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(.system(size:72,weight:.light))
                Text(session.exporting ? "Preparing MP4" : failed ? "Check recording" : session.clips.count > 1 ? "Clips saved" : "MP4 saved").font(.headline)
            }.foregroundStyle(failed ? Color.orange : blue)
        } else if session.page == .pair && session.qr {
            VStack(spacing:25) {
                if let code = session.pairingImage {
                    QRPanel(code:code)
                    Button { session.mode(true) } label: { Label("New QR code", systemImage:"arrow.clockwise") }
                } else if session.busy != nil { ProgressView() }
                else {
                    Image(systemName:"qrcode").font(.system(size:70))
                    Button("Generate new QR code") { session.mode(true) }.buttonStyle(.borderedProminent)
                }
            }.foregroundStyle(blue).fontWeight(.semibold)
        } else if session.page == .mirror && ((session.chosen != nil && !session.manual) || session.live != nil) {
            VStack(spacing:24) {
                DisplayDiagram()
                Label(session.live == nil ? "Connected over Wi-Fi" : (session.record ? "Recording" : "Mirroring"),systemImage:session.live == nil ? "wifi" : "circle.fill")
                    .fontWeight(.semibold).foregroundStyle(session.live != nil && session.record ? Color.red : blue)
            }
        } else {
            let kind: Diagram = session.page == .prepare ? (session.guide == 0 ? .build : .wireless) : session.page == .pair ? .code : .connect
            VStack(spacing:28) {
                PhoneDiagram(kind:kind).id(kind).transition(.opacity)
                HStack(spacing:14) {
                    if session.page == .prepare { arrow("left") }
                    Text(kind.title).font(.system(size:14,weight:.semibold)).frame(minWidth:146)
                    if session.page == .prepare { arrow("right") }
                }.frame(height:33)
            }
        }
    }
    func arrow(_ direction:String) -> some View {
        Button { withAnimation(.easeOut(duration:0.18)) { session.guide = 1 - session.guide } } label: {
            Image(systemName:"chevron."+direction).font(.system(size:13,weight:.semibold)).frame(width:32,height:32)
                .background(.white.opacity(0.86),in:Circle())
        }.accessibilityLabel(direction == "left" ? "Previous illustration" : "Next illustration")
    }
    var steps: some View {
        HStack(spacing:11) {
            ForEach(Page.allCases,id:\.rawValue) { p in
                let current = session.page.rawValue
                let done = p.rawValue < current
                let active = session.page == p
                if p != .prepare { Rectangle().fill(done || active ? blue.opacity(0.38) : rule).frame(height:1.4) }
                Button { if p != session.page { session.go(p) } } label: {
                    HStack(spacing:7) {
                        ZStack {
                            Circle().fill(active ? blue : done ? mist : Color.black.opacity(0.06))
                            if done { Image(systemName:"checkmark").font(.system(size:11,weight:.bold)).foregroundStyle(blue) }
                            else { Text("\(p.rawValue+1)").foregroundStyle(active ? Color.white : secondaryText) }
                        }.frame(width:24,height:24)
                        Text(p.label).fixedSize().foregroundStyle(active ? blue : secondaryText)
                    }.font(.system(size:13,weight:.semibold))
                }.disabled(session.locked)
            }
        }
    }
    func title(_ text:String) -> some View {
        Text(text).font(.system(size:30,weight:.bold)).tracking(-0.8).padding(.bottom,9).lineLimit(1).minimumScaleFactor(0.82)
    }
    func detail(_ text:LocalizedStringKey) -> some View {
        Text(text).font(.system(size:14.5)).foregroundStyle(secondaryText).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
    }
    func guideRow(_ index:Int, _ icon:String, _ name:String, _ body:LocalizedStringKey) -> some View {
        Button { withAnimation(.easeOut(duration:0.18)) { session.guide = index } } label: {
            HStack(alignment:.top,spacing:14) {
                Image(systemName:icon).font(.system(size:17,weight:.medium)).foregroundStyle(blue)
                    .frame(width:35,height:35).background(mist,in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:6) {
                    Text(name).font(.system(size:16,weight:.semibold))
                    detail(body)
                }.frame(maxWidth:.infinity,alignment:.leading)
                Image(systemName:"chevron.right").font(.system(size:11,weight:.bold)).foregroundStyle(session.guide == index ? blue : secondaryText.opacity(0.45)).padding(.top,5)
            }.contentShape(Rectangle())
        }.help("Show illustration")
    }
    var prepare: some View {
        Group {
            title("Set up your phone")
            detail("Connect your Android and Mac to the same Wi-Fi network, then open **Settings** on your phone.")
            Spacer()
            guideRow(0,"gearshape","Enable developer options","Open **About phone** and tap **Build number** seven times. On Samsung, look under **Software information**. Enter your PIN if asked.")
            Spacer()
            guideRow(1,"wifi","Turn on wireless debugging","Search Settings for **Developer options**. Turn on **Wireless debugging**, then tap its name to open it.")
            Spacer()
            alerts
            primary("Continue to pairing","arrow.right") { session.go(.pair) }
            link("Already paired? Connect") { session.go(.mirror) }
        }
    }
    @ViewBuilder var pairing: some View {
        title("Pair your phone")
        Picker("Pairing method",selection:Binding(get:{session.qr},set:{session.mode($0)})) {
            Text("QR code").tag(true)
            Text("Pairing code").tag(false)
        }.pickerStyle(.segmented).labelsHidden().controlSize(.large).disabled(session.locked).padding(.bottom,21)
        if session.qr {
            detail("On the **Wireless debugging** screen, tap **Pair device with QR code**. Use the scanner that opens to scan the code on the left.")
            Spacer().frame(height:19)
            detail("Keep this code private. Pairing gives this Mac debugging access to your phone.")
            Spacer()
            if session.ticket != nil || session.busy != nil {
                HStack(spacing:10) {
                    if session.busy != nil { ProgressView().controlSize(.small) }
                    else { Image(systemName:"qrcode.viewfinder").foregroundStyle(blue) }
                    Text(session.busy ?? "Ready to scan with your phone").fontWeight(.medium)
                }.frame(maxWidth:.infinity).frame(height:48).background(mist,in:RoundedRectangle(cornerRadius:12))
            } else if session.error == nil { detail("QR code expired. Generate a new one to continue.") }
            Spacer()
            alerts
            primary("Use a pairing code","number",enabled: !session.locked) { session.mode(false) }
        } else {
            detail("Tap **Pair device with pairing code**. Keep the dialog open and copy both values from it.")
            Spacer().frame(height:16)
            field("Pairing IP address & port","192.168.1.8:37123",$session.pairText)
            if let first = session.suggested.first, session.pairText.isEmpty {
                Menu("Use a detected address") {
                    ForEach(Array(Set(session.suggested)),id:\.self) { endpoint in
                        Button(endpoint.address) { session.pairText = endpoint.address }
                    }
                }.menuStyle(.borderlessButton).fixedSize().help("Check that your phone shows \(first.address)").padding(.top,4)
            }
            VStack(alignment:.leading,spacing:5) {
                Text("Six-digit pairing code").fontWeight(.medium)
                SecureField("000000",text:$session.code).textFieldStyle(.roundedBorder).controlSize(.large).font(.system(size:15,design:.monospaced))
                    .onChange(of:session.code) { _,new in
                        session.code = String(new.filter { $0.isASCII && $0.isNumber }.prefix(6))
                    }
            }.padding(.top,12).disabled(session.locked)
            Spacer()
            alerts
            primary(session.busy ?? "Pair phone","link",enabled:session.pairingEndpoint != nil && session.validCode && !session.locked) {
                if let target = session.pairingEndpoint {
                    let code = session.code
                    Task { await session.pair(target,secret:code) }
                }
            }
        }
        link("Already paired? Connect") { session.go(.mirror) }
    }
    @ViewBuilder var recoveryPanel: some View {
        title("Reconnecting…")
        detail("Recording paused. Airglass will look for the same phone for up to five minutes. Recording resumes in a new clip as soon as it reconnects.")
        Spacer()
        HStack(spacing:10) {
            ProgressView().controlSize(.small)
            Text("Waiting for Wireless debugging").fontWeight(.medium)
            Spacer()
            Text(timerInterval:Date()...max(Date(),session.retryUntil), countsDown:true)
                .monospacedDigit().frame(width:58).foregroundStyle(blue)
        }
        let completed = session.clips.compactMap(\.movie)
        if completed.isEmpty {
            Text("Earlier captures are kept separately.").foregroundStyle(secondaryText).padding(.top,12)
        } else {
            Button { NSWorkspace.shared.activateFileViewerSelecting(completed) } label: {
                Label("Show saved clips in Finder", systemImage:"folder")
            }.foregroundStyle(blue).padding(.top,12)
        }
        Spacer()
        detail("Keep the Mac open and both devices on the same Wi-Fi. If Android revoked access, cancel and pair again.")
        Spacer()
        Button { session.stop() } label: {
            Label("Cancel reconnect",systemImage:"xmark")
        }.buttonStyle(Action())
    }
    @ViewBuilder func multipleClips(_ last: Receipt) -> some View {
        let saved = session.clips.filter { $0.movie != nil }.count
        let files = session.clips.compactMap { $0.movie ?? $0.recovery }
        title("\(saved) of \(session.clips.count) clips saved")
        detail(LocalizedStringKey(session.recoveryMessage ?? last.end.explanation))
        ScrollView {
            VStack(spacing:10) {
                ForEach(Array(session.clips.indices), id:\.self) { i in
                    let clip = session.clips[i]
                    let url = clip.movie ?? clip.recovery
                    Button {
                        if let movie = clip.movie { NSWorkspace.shared.open(movie) }
                        else if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    } label: {
                        HStack {
                            Image(systemName:clip.movie == nil ? "exclamationmark.triangle" : "play.circle")
                            Text(url?.lastPathComponent ?? "No footage received").lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(clip.movie != nil ? clip.length : clip.recovery == nil ? "Failed" : "MKV")
                        }.padding(10).background(mist,in:RoundedRectangle(cornerRadius:9))
                    }.disabled(url == nil)
                }
            }
        }.padding(.vertical,16)
        if !files.isEmpty {
            Button { NSWorkspace.shared.activateFileViewerSelecting(files) } label: {
                Label("Show clips in Finder",systemImage:"folder")
            }.foregroundStyle(blue).padding(.bottom,15)
        }
        primary("Done","checkmark") { session.receipt = nil }
    }
    @ViewBuilder var mirror: some View {
        if session.reconnecting {
            recoveryPanel
        } else if session.exporting {
            title("Saving your recording")
            detail("Airglass is preparing a QuickTime-compatible MP4 and checking the frame count and duration.")
            Spacer()
            ProgressView().controlSize(.large).frame(maxWidth:.infinity)
            Spacer()
            detail("Long recordings with screen rotations take more time. Keep your Mac open until saving finishes.")
        } else if let receipt = session.receipt, session.clips.count > 1 {
            multipleClips(receipt)
        } else if let receipt = session.receipt {
            title(receipt.movie != nil ? "Recording saved" : "MP4 couldn’t be saved")
            detail(LocalizedStringKey(session.recoveryMessage ?? receipt.end.explanation))
            Spacer()
            if let url = receipt.movie {
                Label("MP4  ·  " + receipt.length, systemImage: "film").font(.headline)
                Text(url.lastPathComponent).lineLimit(2).truncationMode(.middle).padding(.vertical,8)
                Button { NSWorkspace.shared.open(url) } label: {
                    Label("Play recording", systemImage: "play.circle")
                }.foregroundStyle(blue)
            } else if receipt.recovery != nil {
                detail("We kept the original MKV capture. Check your free disk space and save folder. You can try playing the capture in VLC.")
            } else {
                detail("No capture file was created. Check your connection and choose a writable folder.")
            }
            if let url = receipt.movie ?? receipt.recovery {
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                    Label("Show in Finder",systemImage:"folder")
                }.foregroundStyle(blue).padding(.top,12)
            }
            Spacer()
            primary("Done","checkmark") { session.receipt = nil }
        } else if let phone = session.live {
            title(session.stopping ? "Stopping mirror…" : "Mirroring your phone")
            detail("**\(phone.model)** is open in a separate window. Use your phone to control it.")
            Spacer()
            if session.record {
                Label("Recording clip " + String(session.part), systemImage:"record.circle").foregroundStyle(.red).fontWeight(.semibold).padding(.bottom,16)
                if let warning = session.recoveryMessage {
                    detail(LocalizedStringKey(warning))
                } else if session.autoResume {
                    detail("If Wi-Fi drops, Airglass will try to resume in a new clip for five minutes.")
                }
                detail("Keep the Mac open. Closing the mirror ends the recording.").padding(.top,10)
            } else {
                detail("When you’re finished, turn off **Wireless debugging** on your phone.")
            }
            Spacer()
            Button {
                if session.record { confirmStop = true } else { session.stop() }
            } label: {
                Label(session.record ? "Stop & save recording" : "Stop mirroring", systemImage:"stop.fill")
            }.buttonStyle(Action()).disabled(session.stopping)
             .alert("End this recording?", isPresented: $confirmStop) {
                Button("Keep recording", role:.cancel) {}.keyboardShortcut(.defaultAction)
                Button("Stop & save") { session.stop() }
             } message: {
                Text("This stops the mirror and saves everything captured so far.")
             }
        } else if !session.manual && !session.phones.isEmpty && (session.chosen != nil || session.paired == nil) {
            title("Ready to mirror")
            detail("Your screen will open in a separate window. Control your phone directly. Audio stays on the phone.")
            Spacer()
            Text("Connected device").fontWeight(.semibold).padding(.bottom,5)
            Picker("Device",selection:$session.selected) {
                if session.chosen == nil { Text("Choose a phone").tag("") }
                ForEach(session.phones) { phone in
                    Text(phone.model + "  ·  " + (phone.endpoint(in:session.services)?.address ?? phone.service)).tag(phone.id)
                }
            }.labelsHidden().controlSize(.large).frame(maxWidth:.infinity)
            Toggle("Record screen to MP4",isOn:$session.record).toggleStyle(.switch).controlSize(.small).padding(.vertical,13)
            if session.record {
                Toggle("Resume in a new clip after a disconnect",isOn:$session.autoResume)
                    .toggleStyle(.switch).controlSize(.small).padding(.bottom,9)
                    .help("Look for this phone for five minutes. Recording resumes only if Android still authorizes this Mac.")
            }
            detail("View only  ·  1920 px max  ·  30 fps max  ·  8 Mbps")
            Spacer()
            alerts
            primary(session.record ? "Choose file & mirror" : "Start mirroring","rectangle.on.rectangle",enabled:session.chosen != nil) { session.startMirror() }
            link("Connect another phone") { session.manual = true; session.paired = nil; session.connectText = ""; session.error = nil }
        } else {
            title(session.paired == nil ? "Connect your phone" : "Phone paired")
            detail("Airglass looks for connected phones automatically. To connect manually, go to the main **Wireless debugging** screen.")
            Spacer()
            field("Connection IP address & port","192.168.1.8:41235",$session.connectText)
            HStack(alignment:.top,spacing:8) {
                Image(systemName:"info.circle").foregroundStyle(blue)
                detail("Use the port next to **IP address & port**. It usually differs from the pairing port.")
            }.padding(.top,13)
            Spacer()
            alerts
            primary(session.busy ?? "Connect","link",enabled:Endpoint(session.connectText) != nil && !session.locked) {
                Task { await session.connect() }
            }
            if !session.phones.isEmpty {
                link("Show connected phones") { session.manual = false; session.paired = nil; session.error = nil }
            } else { link("Pair a phone") { session.go(.pair) } }
        }
    }
    @ViewBuilder var alerts: some View {
        if let text = session.bridge.issue ?? session.error ?? session.scanError {
            Text(text).font(.system(size:13,weight:.medium)).foregroundStyle(Color(red:0.73,green:0.19,blue:0.07))
                .fixedSize(horizontal:false,vertical:true).padding(.vertical,6)
        }
    }
    func field(_ label:String,_ example:String,_ text:Binding<String>) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).fontWeight(.medium)
            TextField(example,text:text).textFieldStyle(.roundedBorder).controlSize(.large)
                .font(.system(size:15,design:.monospaced)).disabled(session.locked).onChange(of:text.wrappedValue) { _,_ in session.error = nil }
        }
    }
    func primary(_ text:String,_ icon:String,enabled:Bool = true,_ run:@escaping ()->Void) -> some View {
        Button(action:run) { HStack(spacing:9) { Text(text); Image(systemName:icon).font(.system(size:14,weight:.semibold)) } }
            .buttonStyle(Action()).disabled(!enabled).opacity(enabled ? 1:0.48).keyboardShortcut(.defaultAction)
    }
    func link(_ text:String,_ run:@escaping ()->Void) -> some View {
        Button(action:run) { Text(text).font(.system(size:13.5,weight:.medium)).foregroundStyle(blue).frame(maxWidth:.infinity).contentShape(Rectangle()) }
            .padding(.top,15).disabled(session.locked)
    }
}

struct NetworkInfo: View {
    @ObservedObject var wifi: WiFi
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Mac Wi-Fi").font(.headline)
            Text(wifi.ssid ?? (wifi.enabled ? "Network name unavailable" : "Wi-Fi is off")).font(.title3.bold())
            if let db = wifi.rssi, let label = wifi.strength {
                Label("\(label) signal  ·  \(db) dBm",systemImage:"wifi")
            }
            if wifi.enabled && wifi.ssid == nil {
                Text("macOS may hide the network name without Location Services access. Pairing works without it.").fixedSize(horizontal:false,vertical:true)
                Button(wifi.status == .notDetermined ? "Allow network name access" : "Open Location Services") { wifi.reveal() }.buttonStyle(.bordered)
            }
            Button("Open Wi-Fi Settings") { NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.wifi-settings-extension")!) }.foregroundStyle(blue)
        }.frame(width:255,alignment:.leading).padding(20).font(.system(size:13.5))
    }
}

struct HelpSheet: View {
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            Text("Connection help").font(.title.bold())
            tip("Can’t find Wireless debugging?", "On Android 11 or later, search Settings for Build number. Tap it seven times, then look under System or Developer options. Names vary by manufacturer.")
            tip("Phone isn’t showing up?", "Use the same trusted Wi-Fi on both devices. Allow Local Network access in Mac Privacy & Security if prompted. Guest networks and VPNs can block discovery. Try a pairing code and enter the connection address manually.")
            tip("Which port should I use?", "Pair with the address in the pairing dialog. Connect with the address on the main Wireless debugging screen. Check it again whenever Wi-Fi changes.")
            tip("Already paired?", "Turn on Wireless debugging and choose Mirror. If needed, tap this Mac under Paired devices on the phone, choose Forget, then pair again.")
            tip("Finished mirroring?", "Choose Stop & save recording and wait for the MP4, then switch off Wireless debugging. To revoke this Mac’s access, choose Forget on the phone. Protected content may appear black.")
            HStack { Spacer(); Button("Done") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
        }.frame(width:425).padding(26)
    }
    func tip(_ heading:String,_ text:String) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(heading).font(.headline)
            Text(text).font(.system(size:13.5)).lineSpacing(2).foregroundStyle(secondaryText).fixedSize(horizontal:false,vertical:true)
        }
    }
}
