import SwiftUI
import CoreImage.CIFilterBuiltins

let ink = Color(red: 0.075, green: 0.095, blue: 0.13)
let blue = Color(red: 0.10, green: 0.36, blue: 0.94)
let secondaryText = Color(red: 0.32, green: 0.365, blue: 0.44)
let mist = Color(red: 0.915, green: 0.948, blue: 1)
let rule = Color.black.opacity(0.105)

struct GridPaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red:0.925,green:0.958,blue:1),Color(red:0.855,green:0.909,blue:1)], startPoint:.topLeading,endPoint:.bottomTrailing)
            Canvas { ctx, size in
                for x in stride(from: 8, to: Int(size.width), by: 17) {
                    for y in stride(from: 8, to: Int(size.height), by: 17) {
                        ctx.fill(Path(ellipseIn: CGRect(x:CGFloat(x),y:CGFloat(y),width:1.6,height:1.6)), with: .color(blue.opacity(0.16)))
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}

struct Finger: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x:91,y:138))
        p.addCurve(to: CGPoint(x:52,y:119),control1:CGPoint(x:78,y:124),control2:CGPoint(x:69,y:125))
        p.addLine(to:CGPoint(x:10,y:100))
        p.addCurve(to:CGPoint(x:16,y:78),control1:CGPoint(x:-8,y:92),control2:CGPoint(x:0,y:74))
        p.addLine(to:CGPoint(x:41,y:83))
        p.addLine(to:CGPoint(x:6,y:21))
        p.addCurve(to:CGPoint(x:26,y:9),control1:CGPoint(x:-4,y:5),control2:CGPoint(x:16,y:-7))
        p.addLine(to:CGPoint(x:50,y:47))
        p.addCurve(to:CGPoint(x:70,y:40),control1:CGPoint(x:51,y:37),control2:CGPoint(x:62,y:33))
        p.addCurve(to:CGPoint(x:90,y:35),control1:CGPoint(x:73,y:31),control2:CGPoint(x:85,y:29))
        p.addCurve(to:CGPoint(x:110,y:33),control1:CGPoint(x:95,y:26),control2:CGPoint(x:105,y:27))
        p.addCurve(to:CGPoint(x:130,y:88),control1:CGPoint(x:124,y:55),control2:CGPoint(x:121,y:65))
        p.addLine(to:CGPoint(x:139,y:103))
        p.closeSubpath()
        for (x,y) in [(50,47),(70,40),(90,35)] {
            p.move(to:CGPoint(x:x,y:y)); p.addLine(to:CGPoint(x:x+9,y:y+15))
        }
        return p
    }
}

enum Diagram: Int {
    case build, wireless, code, connect
    var title: String { ["Build number","Wireless debugging","Pairing code","Connection port"][rawValue] }
    var header: String { ["About phone","Developer options","Pair with device","Wireless debugging"][rawValue] }
}

struct PhoneDiagram: View {
    let kind: Diagram
    private let line = Color(red:0.055,green:0.065,blue:0.08)
    private var tapY: CGFloat { kind == .build ? 231 : kind == .wireless ? 178 : 216 }
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width:286,height:370)
            RoundedRectangle(cornerRadius: 27).fill(line).frame(width:183,height:349).offset(x:56,y:15)
            RoundedRectangle(cornerRadius: 27).fill(.white).overlay(RoundedRectangle(cornerRadius: 27).stroke(line,lineWidth:3.6))
                .frame(width:181,height:347).offset(x:53,y:12)
            ForEach([79,139], id:\.self) { y in
                Capsule().fill(line).frame(width:4,height:y == 79 ? 45 : 22).offset(x:236,y:CGFloat(y))
            }
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:4) {
                    Text("9:41").font(.system(size:10,weight:.bold))
                    Spacer()
                    Circle().frame(width:8,height:8)
                    Spacer()
                    Image(systemName:"wifi").font(.system(size:9,weight:.bold))
                    Image(systemName:"battery.100percent").font(.system(size:10))
                }.padding(.horizontal,8).frame(height:25)
                HStack(spacing:5) {
                    Image(systemName:"arrow.left").font(.system(size:14,weight:.semibold))
                    Text(kind.header).font(.system(size:14,weight:.bold)).minimumScaleFactor(0.78).lineLimit(1)
                }.frame(height:46)
                Group {
                    if kind == .build {
                        fakeRow("Device name")
                        fakeRow("Android version")
                        fakeRow("Model")
                        selected("Build number",detail:"")
                        fakeRow("Status")
                    } else if kind == .wireless {
                        fakeRow("Developer options")
                        Text("DEBUGGING").font(.system(size:9,weight:.bold)).foregroundColor(secondaryText).frame(height:30)
                        selected("Wireless debugging",detail:"",toggle:true)
                        fakeRow("USB debugging")
                        fakeRow("Debug app")
                    } else if kind == .code {
                        Text("Wi-Fi pairing code").font(.system(size:12,weight:.medium)).frame(height:40)
                        Text("123 456").font(.system(size:28,weight:.semibold,design:.monospaced)).tracking(2).frame(height:42)
                        selected("IP address & port",detail:"192.168.1.8:37123").padding(.top,12)
                        Text("EXAMPLE").font(.system(size:10,weight:.bold)).tracking(1.5).foregroundColor(secondaryText).padding(.top,15)
                    } else {
                        fakeRow("Device name")
                        selected("IP address & port",detail:"192.168.1.8:41235").padding(.top,10)
                        fakeRow("Pair with QR code")
                        fakeRow("Pair with code")
                        Text("EXAMPLE").font(.system(size:10,weight:.bold)).tracking(1.5).foregroundColor(secondaryText).padding(.top,13)
                    }
                }
                Spacer()
                Capsule().frame(width:60,height:4).frame(maxWidth:.infinity)
            }.frame(width:157,height:328).offset(x:65,y:19)
            if kind == .build || kind == .wireless {
                let y = tapY + 5
                Path { p in
                    p.move(to:CGPoint(x:192,y:y-17)); p.addLine(to:CGPoint(x:192,y:y-30))
                    p.move(to:CGPoint(x:180,y:y-16)); p.addLine(to:CGPoint(x:173,y:y-26))
                    p.move(to:CGPoint(x:204,y:y-16)); p.addLine(to:CGPoint(x:211,y:y-26))
                }.stroke(line,style:StrokeStyle(lineWidth:2.6,lineCap:.round))
                Finger().fill(.white).overlay(Finger().stroke(line, style:StrokeStyle(lineWidth:3.5,lineCap:.round,lineJoin:.round)))
                    .frame(width:140,height:140).scaleEffect(0.87,anchor:.topLeading).offset(x:177,y:y-1)
                if kind == .build {
                    Text("×7").font(.system(size:25,weight:.bold,design:.rounded)).foregroundStyle(.white)
                        .frame(width:55,height:55).background(blue,in:Circle())
                        .overlay(Circle().stroke(.white,lineWidth:3)).rotationEffect(.degrees(-9)).offset(x:15,y:195)
                }
            } else {
                Image(systemName:"arrow.left").font(.system(size:44,weight:.bold)).foregroundStyle(blue).offset(x:229,y:kind == .code ? 181:147)
            }
        }.foregroundStyle(line).frame(width:286,height:370)
        .accessibilityElement(children:.ignore).accessibilityLabel(kind.title + " on Android")
    }
    func fakeRow(_ name: String) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(name).font(.system(size:11,weight:.medium))
            Capsule().fill(line.opacity(0.18)).frame(width:CGFloat(name.count*4+19),height:4)
        }.padding(.leading,7).frame(height:41)
    }
    func selected(_ name: String, detail: String,toggle: Bool = false) -> some View {
        HStack(spacing:3) {
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.system(size:11.5,weight:.bold)).minimumScaleFactor(0.82).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(.system(size:12,weight:.bold,design:.monospaced)).foregroundStyle(blue) }
            }
            Spacer(minLength:0)
            if toggle { Capsule().fill(blue).frame(width:29,height:17).overlay(Circle().fill(.white).frame(width:13,height:13).offset(x:5)) }
        }.padding(.horizontal,7).frame(height:detail.isEmpty ? 39 : 54).background(Color(red:0.81,green:0.89,blue:1),in:RoundedRectangle(cornerRadius:8))
            .overlay(RoundedRectangle(cornerRadius:8).stroke(blue,lineWidth:1.8))
    }
}

func qrImage(_ payload: String) -> CGImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(payload.utf8)
    filter.correctionLevel = "M"
    guard let image = filter.outputImage else { return nil }
    let scaled = image.transformed(by:CGAffineTransform(scaleX:10,y:10))
    return CIContext(options:[.useSoftwareRenderer:true]).createCGImage(scaled, from:scaled.extent)
}

struct QRPanel: View {
    let ticket: Ticket
    @State private var code: CGImage?
    var body: some View {
        Group {
            if let code {
                Image(decorative:code,scale:1).interpolation(.none).resizable()
            } else { ProgressView() }
        }.frame(width:220,height:220).padding(24).background(.white,in:RoundedRectangle(cornerRadius:20))
            .shadow(color:blue.opacity(0.12),radius:15,y:7)
            .onAppear { code = qrImage(ticket.payload) }
            .accessibilityLabel("Scan this QR code from Wireless debugging")
    }
}

struct DisplayDiagram: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius:14).fill(.white).overlay(RoundedRectangle(cornerRadius:14).stroke(ink,lineWidth:4))
                .frame(width:236,height:151).offset(y:-9)
            UnevenRoundedRectangle(bottomLeadingRadius:12,bottomTrailingRadius:12).fill(ink).frame(width:268,height:10).offset(y:69)
            Image(systemName:"wifi").font(.system(size:52,weight:.semibold)).foregroundStyle(blue).offset(x:-15,y:-8)
            RoundedRectangle(cornerRadius:15).fill(.white).overlay(RoundedRectangle(cornerRadius:15).stroke(ink,lineWidth:4))
                .frame(width:78,height:153).overlay(VStack { Circle().frame(width:6,height:6); Spacer(); Image(systemName:"checkmark.circle.fill").font(.system(size:35)).foregroundStyle(blue); Spacer(); Capsule().frame(width:25,height:3) }.padding(8)).offset(x:95,y:39)
        }.foregroundStyle(ink).frame(width:280,height:245).accessibilityHidden(true)
    }
}
