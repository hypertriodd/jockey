// Draws Jockey's app icon and writes an .iconset folder.
// Usage: swift Helpers/MakeIcon.swift <output.iconset>   (Build.command runs iconutil afterwards)
import AppKit

func hex(_ v: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed:CGFloat((v >> 16) & 255)/255,green:CGFloat((v >> 8) & 255)/255,blue:CGFloat(v & 255)/255,alpha:a)
}

/// Renders the icon on a 1024-point grid scaled to `px` pixels.
func render(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,
                               hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep:rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.scaleBy(x:CGFloat(px)/1024,y:CGFloat(px)/1024)

    // macOS icon grid: 824-point body inset 100, continuous-looking corners.
    let body = CGRect(x:100,y:100,width:824,height:824)
    let shape = NSBezierPath(roundedRect:body,xRadius:185,yRadius:185)

    // Drop shadow.
    cg.saveGState()
    cg.setShadow(offset:CGSize(width:0,height:-10),blur:28,color:hex(0x000000,0.35).cgColor)
    hex(0x2C3846).setFill(); shape.fill()
    cg.restoreGState()

    // Body gradient (palette sidebar → terminal).
    cg.saveGState()
    shape.addClip()
    NSGradient(colors:[hex(0x3E4E61),hex(0x2C3846),hex(0x1E2732)],atLocations:[0,0.55,1],
               colorSpace:.sRGB)!.draw(in:body,angle:-90)
    // Soft top sheen.
    NSGradient(colors:[hex(0xFFFFFF,0.10),hex(0xFFFFFF,0)])!
        .draw(in:CGRect(x:100,y:560,width:824,height:364),angle:-90)
    cg.restoreGState()

    // Hairline rim.
    hex(0xFFFFFF,0.12).setStroke()
    let rim = NSBezierPath(roundedRect:body.insetBy(dx:2,dy:2),xRadius:183,yRadius:183)
    rim.lineWidth = 4; rim.stroke()

    // ">" prompt chevron.
    let accent = hex(0x9BBADA)
    let chevron = NSBezierPath()
    chevron.move(to:CGPoint(x:300,y:650))
    chevron.line(to:CGPoint(x:480,y:512))
    chevron.line(to:CGPoint(x:300,y:374))
    chevron.lineWidth = 78
    chevron.lineCapStyle = .round
    chevron.lineJoinStyle = .round
    cg.saveGState()
    cg.setShadow(offset:.zero,blur:36,color:hex(0x9BBADA,0.45).cgColor)
    accent.setStroke(); chevron.stroke()
    cg.restoreGState()

    // "_" cursor block in the warm palette accent.
    let cursor = NSBezierPath(roundedRect:CGRect(x:540,y:335,width:200,height:78),xRadius:39,yRadius:39)
    hex(0xEBC59C).setFill(); cursor.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = URL(fileURLWithPath:CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        let png = render(size*scale).representation(using:.png,properties:[:])!
        try png.write(to:out.appendingPathComponent(name))
    }
}
