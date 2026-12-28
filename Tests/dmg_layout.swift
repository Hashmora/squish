import AppKit
import CoreGraphics
let cs = CGColorSpace(name:CGColorSpace.sRGB)!
let c=CGContext(data:nil,width:1200,height:720,bitsPerComponent:8,bytesPerRow:0,space:cs,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
c.scaleBy(x:2,y:2)
let colors=[CGColor(red:0.97,green:0.98,blue:0.99,alpha:1),CGColor(red:0.90,green:0.92,blue:0.95,alpha:1)]
c.drawLinearGradient(CGGradient(colorsSpace:cs,colors:colors as CFArray,locations:[0,1])!,start:CGPoint(x:0,y:360),end:CGPoint(x:600,y:0),options:[])
c.setStrokeColor(CGColor(red:0.36,green:0.41,blue:0.49,alpha:0.75))
c.setLineCap(.round);c.setLineJoin(.round);c.setLineWidth(4)
c.move(to:CGPoint(x:270,y:205));c.addLine(to:CGPoint(x:330,y:205));c.move(to:CGPoint(x:315,y:220));c.addLine(to:CGPoint(x:330,y:205));c.addLine(to:CGPoint(x:315,y:190));c.strokePath()
let ctx=NSGraphicsContext(cgContext:c,flipped:false);NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=ctx
func text(_ str:String,_ size:CGFloat,_ y:CGFloat,_ color:NSColor,_ weight:NSFont.Weight){
 let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color]
 let a=NSAttributedString(string:str,attributes:attrs);let width=a.size().width;a.draw(at:NSPoint(x:(600-width)/2,y:y))
}
text("Squish",28,300,NSColor(srgbRed:0.17,green:0.21,blue:0.27,alpha:1),.semibold)
text("Drag Squish to Applications",16,60,NSColor(srgbRed:0.28,green:0.32,blue:0.39,alpha:1),.medium)
text("Version 1.3",11,35,NSColor(srgbRed:0.44,green:0.48,blue:0.54,alpha:1),.regular)
NSGraphicsContext.restoreGraphicsState()
let im=NSBitmapImageRep(cgImage:c.makeImage()!);im.size=NSSize(width:600,height:360)
try im.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
