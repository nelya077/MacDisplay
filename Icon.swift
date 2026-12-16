import AppKit

let directory = "MacDisplay.iconset"
try FileManager.default.createDirectory(atPath:directory,withIntermediateDirectories:true)
typealias Path = NSBezierPath
func color(_ hex:Int, _ alpha:CGFloat = 1) -> NSColor {
    NSColor(srgbRed:CGFloat(hex>>16)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:alpha)
}
func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat) -> Path {
    Path(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
}
func gradient(_ p:Path,_ stops:[Int],_ angle:CGFloat = -90) {
    NSGradient(colors:stops.map {color($0)})!.draw(in:p,angle:angle)
}
func rim(_ p:Path,_ width:CGFloat,_ alpha:CGFloat) {
    color(0xffffff,alpha).setStroke()
    p.lineWidth=width
    p.stroke()
}
func shadow(_ p:Path,_ blur:CGFloat,_ offset:CGFloat,_ alpha:CGFloat) {
    NSGraphicsContext.saveGraphicsState()
    let s=NSShadow()
    s.shadowColor=color(0x061745,alpha)
    s.shadowBlurRadius=blur
    s.shadowOffset=NSSize(width:0,height:-offset)
    s.set()
    color(0x1944ac).setFill()
    p.fill()
    NSGraphicsContext.restoreGraphicsState()
}
func render(_ pt:Int,_ scale:Int) throws {
    let n=pt*scale
    let image=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let context=NSGraphicsContext(bitmapImageRep:image)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=context
    let factor=CGFloat(n)/1024
    context.cgContext.scaleBy(x:factor,y:factor)
    let base=rect(100,100,824,824,190)
    shadow(base,25*factor,16*factor,0.35)
    gradient(base,[0x3c414a,0x292d35,0x1d2129,0x151820,0x101217],-67)
    NSGraphicsContext.saveGraphicsState()
    base.addClip()
    NSGradient(colors:[color(0xd9e4f6,0.18),color(0xd9e4f6,0)])!.draw(fromCenter:NSPoint(x:215,y:915),radius:0,toCenter:NSPoint(x:215,y:915),radius:488,options:[])
    NSGradient(colors:[color(0x8f9db6,0.12),color(0x8f9db6,0)])!.draw(fromCenter:NSPoint(x:883,y:110),radius:0,toCenter:NSPoint(x:883,y:110),radius:572,options:[])
    let lens=Path()
    lens.move(to:NSPoint(x:80,y:135))
    lens.curve(to:NSPoint(x:955,y:535),controlPoint1:NSPoint(x:650,y:135),controlPoint2:NSPoint(x:840,y:360))
    lens.line(to:NSPoint(x:950,y:55))
    lens.line(to:NSPoint(x:80,y:55))
    lens.close()
    NSGradient(colors:[color(0xbdc9dc,0.13),color(0x77849a,0.04)])!.draw(in:lens,angle:82)
    rim(lens,3,0.12)
    rim(base,18,0.07)
    rim(base,6,0.28)
    NSGraphicsContext.restoreGraphicsState()

    let neck=rect(450,263,124,138,9)
    shadow(neck,14*factor,9*factor,0.28)
    gradient(neck,[0xe6f4ff,0xb6cbed,0x617aaa,0x31416a],90)
    let stand=rect(363,239,298,pt<=16 ? 47:35,17)
    shadow(stand,13*factor,9*factor,0.43)
    gradient(stand,[0xffffff,0xecf5ff,0xb8cdef])
    rim(stand,2,0.55)

    let shell=rect(189,344,646,441,63)
    shadow(shell,30*factor,22*factor,0.51)
    gradient(shell,[0xffffff,0xd3e0fa,0xffffff,0xc0d7fa],-54)
    rim(shell,3,0.95)
    let inset:CGFloat=pt<=16 ? 38 : pt<=32 ? 29:22
    let panel=rect(189+inset,344+inset,646-2*inset,441-2*inset,63-inset)
    NSGraphicsContext.saveGraphicsState()
    panel.addClip()
    gradient(panel,[0x19268d,0x3157ec,0x22bffc,0xa0fffd],-53)
    let veil=Path()
    veil.move(to:NSPoint(x:172,y:720))
    veil.curve(to:NSPoint(x:869,y:420),controlPoint1:NSPoint(x:538,y:750),controlPoint2:NSPoint(x:470,y:333))
    veil.line(to:NSPoint(x:869,y:320))
    veil.line(to:NSPoint(x:172,y:320))
    veil.close()
    gradient(veil,[0xc5ffff,0x43f3ff,0x148bff,0x0d3aba],-80)
    rim(veil,4,0.48)
    let wave=Path()
    wave.move(to:NSPoint(x:180,y:398))
    wave.curve(to:NSPoint(x:857,y:729),controlPoint1:NSPoint(x:542,y:355),controlPoint2:NSPoint(x:508,y:718))
    wave.line(to:NSPoint(x:860,y:312))
    wave.line(to:NSPoint(x:180,y:312))
    wave.close()
    gradient(wave,[0x4227bb,0x6535fb,0xd876ff,0xffdbec],42)
    rim(wave,4,0.64)
    let swell=Path()
    swell.move(to:NSPoint(x:287,y:302))
    swell.curve(to:NSPoint(x:880,y:571),controlPoint1:NSPoint(x:603,y:332),controlPoint2:NSPoint(x:696,y:584))
    swell.line(to:NSPoint(x:900,y:280))
    swell.close()
    gradient(swell,[0x111796,0x4821e5,0xa74dff,0xff97df],46)
    rim(swell,3,0.45)
    rim(panel,4,0.38)
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    let name="icon_\(pt)x\(pt)"+(scale==1 ? "" : "@2x")+".png"
    try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:directory+"/"+name))
}
for pt in [16,32,128,256,512] {for scale in [1,2] {try render(pt,scale)}}
