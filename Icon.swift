import AppKit
let folder = URL(fileURLWithPath:CommandLine.arguments[1])
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let side=n*scale
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side,pixelsHigh:side,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
        let factor=Double(side)/1024
        NSGraphicsContext.current!.cgContext.scaleBy(x:factor,y:factor)
        let box=NSBezierPath(roundedRect:NSRect(x:72,y:72,width:880,height:880),xRadius:203,yRadius:203)
        NSGradient(starting:NSColor(red:0.43,green:0.38,blue:1,alpha:1),ending:NSColor(red:0.19,green:0.12,blue:0.65,alpha:1))!.draw(in:box,angle:-90)
        for i in 0...2 {
            let d=CGFloat(i)*45
            NSColor.white.withAlphaComponent([0.38,0.65,1][i]).setFill()
            NSBezierPath(roundedRect:NSRect(x:302-d,y:460-CGFloat(i)*110,width:420+2*d,height:320),xRadius:67,yRadius:67).fill()
        }
        NSColor(red:0.32,green:0.25,blue:0.85,alpha:1).setFill()
        let arrow=NSBezierPath()
        arrow.move(to:NSPoint(x:465,y:314)); arrow.line(to:NSPoint(x:465,y:486)); arrow.line(to:NSPoint(x:605,y:400)); arrow.close(); arrow.fill()
        NSGraphicsContext.restoreGraphicsState()
        let name="icon_\(n)x\(n)"+(scale==2 ? "@2x":"")+".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name))
    }
}
