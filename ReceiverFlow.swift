import SwiftUI
import AppKit

struct ReceiverFlow: View {
    @ObservedObject var m: PrivateReceiver
    @State private var confirm = false
    var body: some View {
        HStack(spacing:0) {
            ZStack {
                GridPaper()
                VStack(spacing:24) {
                    if m.page == 1 {
                        DisplayDiagram()
                    } else {
                        SenderIllustration(network:m.page == 0, ip:m.mac, live:m.live)
                    }
                    Label(m.page == 0 ? "Tailscale on both devices" : m.page == 1 ? "Private connection" : m.live ? m.status : "Airglass on Android",
                          systemImage:m.page == 0 ? "network" : m.page == 1 ? "lock.fill" : m.live ? "circle.fill" : "iphone")
                        .font(.system(size:14, weight:.semibold)).foregroundStyle(m.live && m.record ? .red : blue)
                }
            }.frame(width:344).clipShape(RoundedRectangle(cornerRadius:21))
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:11) {
                    ForEach(0..<3) { i in
                        if i>0 { Rectangle().fill(i<=m.page ? blue.opacity(0.35):rule).frame(height:1.5) }
                        Button { m.page=i } label: {
                            HStack(spacing:7) {
                                ZStack {
                                    Circle().fill(m.page==i ? blue : i<m.page ? mist : Color.black.opacity(0.06))
                                    if i<m.page { Image(systemName:"checkmark").foregroundStyle(blue) }
                                    else { Text(String(i+1)).foregroundStyle(i==m.page ? .white : secondaryText) }
                                }.frame(width:24,height:24)
                                Text(["Connect","Receiver","Share"][i]).fixedSize().foregroundStyle(i==m.page ? blue:secondaryText)
                            }.font(.system(size:13,weight:.semibold))
                        }.fixedSize().disabled(m.running || i==2)
                    }
                }.padding(.bottom,28)
                if m.page == 0 {
                    heading("Connect with Tailscale")
                    detail("Use mobile data or Wi-Fi. Leave your phone’s USB port free for a controller.")
                    Spacer()
                    row("lock.shield","Join the same network","Connect Tailscale on your phone and Mac with the same account.")
                    Button("Open Tailscale") {
                        NSWorkspace.shared.open(URL(fileURLWithPath:"/Applications/Tailscale.app"))
                    }.foregroundStyle(blue).fontWeight(.semibold).padding(.leading,48).padding(.top,7)
                    Spacer()
                    row("arrow.down.app","Install Airglass on Android","Transfer the APK to your phone and open it to install. Android 12L or later is required.")
                    if let url=Bundle.main.url(forResource:"Airglass",withExtension:"apk") {
                        Button("Show Android APK in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            .foregroundStyle(blue).fontWeight(.semibold).padding(.leading,48).padding(.top,7)
                    }
                    Spacer()
                    status
                    action("Choose phone","arrow.right") { m.page=1 }
                } else if m.page == 1 {
                    heading("Set up the receiver")
                    detail("Only the phone you choose can send video to this Mac. Keep Tailscale connected on both devices.")
                    Spacer()
                    if !m.phones.isEmpty {
                        Text("Android phone").fontWeight(.medium).padding(.bottom,6)
                        Picker("Android phone",selection:$m.chosen) {
                            ForEach(m.phones,id:\.ip) { p in Text("\(p.HostName)  ·  \(p.ip)\(p.Online ? "" : "  (offline)")").tag(p.ip) }
                        }.labelsHidden().controlSize(.large).frame(maxWidth:.infinity)
                    } else {
                        detail("Waiting for an Android device. Check that both devices appear in Tailscale.")
                    }
                    Spacer()
                    Toggle("Save MP4 clips on this Mac",isOn:$m.record).toggleStyle(.switch).padding(.bottom,8)
                    detail(m.record ? "Each reconnection starts a new clip in Movies › Airglass Receiver." : "Preview only. No new clips will be saved.")
                    Spacer()
                    preview
                    Spacer()
                    status
                    action("Start receiver","antenna.radiowaves.left.and.right",enabled:m.known) { m.start() }
                } else {
                    heading(m.live ? m.record ? "Recording your screen" : "Mirroring your screen" : m.received ? "Waiting to resume" : "Start sharing")
                    if m.live {
                        detail("Control your phone directly. Stop sharing on Android to end the session. Keep the phone unlocked.")
                    } else if m.received {
                        detail("Airglass is still listening. If Android ended screen sharing, tap Start sharing again on the phone.")
                    } else {
                        detail("Open Airglass on Android. Check the address below, tap Start sharing and choose an app or your whole screen.")
                    }
                    Spacer()
                    VStack(alignment:.leading,spacing:6) {
                        Text("Mac’s Tailscale IP").font(.system(size:13,weight:.medium)).foregroundStyle(secondaryText)
                        Text(m.mac).font(.system(size:22,weight:.semibold,design:.monospaced)).textSelection(.enabled)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(15).background(mist,in:RoundedRectangle(cornerRadius:13))
                    Spacer()
                    preview
                    HStack {
                        if m.record {
                            Button { NSWorkspace.shared.open(m.folder) } label: { Label("Show clips",systemImage:"folder") }
                        }
                        Spacer()
                        if m.live && !m.previewOpen { Button("Open preview") { m.preview() } }
                    }.foregroundStyle(blue).fontWeight(.medium).padding(.top,14)
                    Spacer()
                    status
                    action("Stop receiver","stop.fill") { if m.live && m.record {confirm=true} else {m.stop()} }
                        .alert("Stop recording?",isPresented:$confirm) {
                            Button("Keep recording",role:.cancel){}
                            Button("Stop and save"){m.stop()}
                        } message:{Text("Stop sharing on your phone too, or it will keep trying to connect.")}
                }
            }.padding(.horizontal,38).padding(.vertical,21).frame(maxWidth:.infinity)
        }.padding(.leading,18).padding(.bottom,18)
        .task {while !Task.isCancelled { await m.refresh(); try? await Task.sleep(for:.seconds(4)) }}
        .onChange(of:m.live) { _,active in
            NSApp.windows.first(where:{$0.identifier?.rawValue=="airglass" || $0.title=="Airglass"})?.standardWindowButton(.closeButton)?.isEnabled = !active || !m.record
        }
    }
    var preview: some View {
        Picker("Preview",selection:$m.direct) {
            Text("Direct · low delay").tag(true)
            Text("Standard").tag(false)
        }.pickerStyle(.segmented).controlSize(.large).onChange(of:m.direct) { _,_ in
            if m.live {m.closePlayer();m.preview()}
        }
    }
    var status: some View {
        HStack(spacing:9) {
            Circle().fill(!m.failure.isEmpty || (m.live && m.record) ? Color.red : m.running || m.ready ? .green : .orange).frame(width:9,height:9)
            Text(m.failure.isEmpty ? m.status:m.failure).font(.system(size:13.5,weight:.medium)).lineLimit(2)
            Spacer()
            if !m.running {
                Button {Task {await m.refresh()}} label: {Image(systemName:"arrow.clockwise").foregroundStyle(blue)}.help("Refresh phones")
            }
        }.padding(.bottom,13)
    }
    func heading(_ s:String)->some View {Text(s).font(.system(size:29,weight:.bold)).tracking(-0.8).lineLimit(1).minimumScaleFactor(0.8).padding(.bottom,9)}
    func detail(_ s:String)->some View {Text(s).font(.system(size:14.5)).foregroundStyle(secondaryText).lineSpacing(3).fixedSize(horizontal:false,vertical:true)}
    func row(_ symbol:String,_ name:String,_ body:String)->some View {
        HStack(alignment:.top,spacing:13) {
            Image(systemName:symbol).foregroundStyle(blue).font(.system(size:17,weight:.medium)).frame(width:35,height:35).background(mist,in:RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading,spacing:5){ Text(name).font(.system(size:16,weight:.semibold));detail(body) }
        }
    }
    func action(_ name:String,_ symbol:String,enabled:Bool=true,_ run:@escaping ()->Void)->some View {
        Button(action:run){HStack{Text(name);Image(systemName:symbol)}}.buttonStyle(Action()).disabled(!enabled).opacity(enabled ? 1:0.45).keyboardShortcut(.defaultAction)
    }
}
struct SenderIllustration: View {
    let network:Bool
    let ip:String
    let live:Bool
    var body:some View {
        ZStack {
            RoundedRectangle(cornerRadius:30).fill(.white).overlay(RoundedRectangle(cornerRadius:30).stroke(ink,lineWidth:4))
            VStack(alignment:.leading,spacing:13) {
                Circle().frame(width:7,height:7).frame(maxWidth:.infinity)
                Spacer().frame(height:5)
                Text(network ? "Tailscale":"Airglass").font(.system(size:19,weight:.bold))
                if network {
                    HStack{
                        Text("Connected").font(.system(size:12,weight:.semibold))
                        Spacer()
                        Capsule().fill(blue).frame(width:31,height:18).overlay(Circle().fill(.white).frame(width:13).offset(x:6))
                    }.padding(9).background(mist,in:RoundedRectangle(cornerRadius:9))
                    Divider()
                    ForEach(["This phone","Your Mac"],id:\.self){ device in
                        HStack(spacing:9) {
                            Image(systemName: device=="Your Mac" ? "laptopcomputer" : "iphone").font(.system(size:18))
                            Text(device).font(.system(size:13,weight:.medium))
                            Spacer()
                            Circle().fill(.green).frame(width:7)
                        }.frame(height:33)
                    }
                } else {
                    Text("Mac’s Tailscale IP").font(.system(size:11,weight:.medium))
                    Text(ip).font(.system(size:13,weight:.bold,design:.monospaced)).foregroundStyle(blue)
                        .frame(maxWidth:.infinity).padding(.vertical,11).background(mist,in:RoundedRectangle(cornerRadius:8))
                    Text("Stream quality").font(.system(size:11,weight:.medium))
                    Text("720p      ·      1080p").font(.system(size:12,weight:.medium)).frame(maxWidth:.infinity).padding(.vertical,8).background(Color.black.opacity(0.05),in:RoundedRectangle(cornerRadius:7))
                    Text(live ? "Stop sharing":"Start sharing").font(.system(size:13,weight:.semibold)).foregroundStyle(.white)
                        .frame(maxWidth:.infinity).frame(height:38).background(live ? Color.red:blue,in:RoundedRectangle(cornerRadius:9))
                }
                Spacer()
                Capsule().frame(width:55,height:4).frame(maxWidth:.infinity)
            }.padding(.horizontal,15).padding(.vertical,12)
        }.frame(width:193,height:354).foregroundStyle(ink).accessibilityHidden(true)
    }
}
