import AppKit
let folder = URL(fileURLWithPath:CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let px = size * scale
        let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:image)
        let context = NSGraphicsContext.current!.cgContext
        context.scaleBy(x:CGFloat(px)/1024,y:CGFloat(px)/1024)
        func panel(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
        }
        let base = panel(100,100,824,824,187)
        context.setShadow(offset:CGSize(width:0,height:-10),blur:20,color:NSColor.black.withAlphaComponent(0.25).cgColor)
        NSColor.systemBlue.setFill()
        base.fill()
        context.setShadow(offset:.zero,blur:0)
        let dark = NSColor(srgbRed:0.05,green:0.2,blue:0.87,alpha:1)
        let sky = NSColor(srgbRed:0.19,green:0.65,blue:1,alpha:1)
        NSGradient(starting:dark,ending:sky)!.draw(in:base,angle:78)
        NSColor.white.withAlphaComponent(0.4).setStroke()
        base.lineWidth=5
        base.stroke()
        context.setShadow(offset:CGSize(width:0,height:-9),blur:14,color:dark.cgColor)
        NSColor.white.setStroke()
        let screen = panel(237,386,526,334,51)
        screen.lineWidth=45
        screen.stroke()
        NSColor.white.setFill()
        panel(310,290,263,39,19).fill()
        let phone=panel(575,262,210,365,43)
        NSGradient(starting:dark,ending:sky)!.draw(in:phone,angle:65)
        phone.lineWidth=39
        phone.stroke()
        context.setShadow(offset:.zero,blur:0)
        panel(639,297,82,17,8).fill()
        for radius:CGFloat in [76,138] {
            let wave=NSBezierPath()
            wave.appendArc(withCenter:NSPoint(x:411,y:478),radius:radius,startAngle:47,endAngle:133)
            wave.lineWidth=31
            wave.lineCapStyle = .round
            wave.stroke()
        }
        NSBezierPath(ovalIn:NSRect(x:389,y:460,width:44,height:44)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try image.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(file))
    }
}
