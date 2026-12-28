import AppKit
import CoreGraphics

let output = CommandLine.arguments[1]
let folder = URL(fileURLWithPath:output)
let cs = CGColorSpace(name:CGColorSpace.sRGB)!
func color(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat,_ a:CGFloat=1)->CGColor { CGColor(red:r,green:g,blue:b,alpha:a) }
func poly(_ points:[CGPoint])->CGPath {
 let p=CGMutablePath();p.addLines(between:points);p.closeSubpath();return p
}
func fill(_ c: CGContext,_ path:CGPath,_ color:CGColor){c.addPath(path);c.setFillColor(color);c.fillPath()}
func gradient(_ c:CGContext,_ path:CGPath,_ a:CGColor,_ b:CGColor,_ start:CGPoint,_ end:CGPoint){
 c.saveGState();c.addPath(path);c.clip();c.drawLinearGradient(CGGradient(colorsSpace:cs,colors:[a,b] as CFArray,locations:[0,1])!,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation]);c.restoreGState()
}
func pt(_ x:CGFloat,_ y:CGFloat)->CGPoint { CGPoint(x:x,y:y) }
func render(_ size:Int)->CGImage {
 let c=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:cs,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
 c.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
 // macOS-style tile: symmetrical transparent margin and restrained gradient.
 let tile=CGPath(roundedRect:CGRect(x:100,y:100,width:824,height:824),cornerWidth:185,cornerHeight:185,transform:nil)
 c.saveGState();c.setShadow(offset:CGSize(width:0,height:-10),blur:20,color:color(0,0,0,0.24));fill(c,tile,color(0.20,0.21,0.23));c.restoreGState()
 gradient(c,tile,color(0.31,0.36,0.43),color(0.13,0.17,0.22),pt(180,900),pt(880,110))
 // Packaging: top plane, distinct right and front faces.
 let top=poly([pt(224,646),pt(510,760),pt(800,646),pt(512,534)])
 let left=poly([pt(224,646),pt(512,534),pt(512,260),pt(224,375)])
 let right=poly([pt(512,534),pt(800,646),pt(800,375),pt(512,260)])
 c.saveGState();c.setShadow(offset:CGSize(width:0,height:-12),blur:15,color:color(0,0,0,0.25));fill(c,poly([pt(224,646),pt(510,760),pt(800,646),pt(800,375),pt(512,260),pt(224,375)]),color(0.3,0.18,0.07));c.restoreGState()
 gradient(c,top,color(1,0.84,0.58),color(0.83,0.62,0.34),pt(390,765),pt(600,535))
 gradient(c,left,color(0.92,0.69,0.40),color(0.71,0.48,0.25),pt(250,640),pt(550,250))
 gradient(c,right,color(0.74,0.47,0.23),color(0.56,0.33,0.15),pt(805,646),pt(512,260))
 // Tape stays on top, not under or across the compression arrow.
 let tape=poly([pt(335,690),pt(420,724),pt(711,612),pt(626,579)])
 gradient(c,tape,color(0.99,0.94,0.74),color(0.93,0.79,0.51),pt(400,730),pt(650,575))
 // Compact double chevrons on the front plane, offset from top tape.
 c.saveGState()
 c.translateBy(x:375,y:449);c.concatenate(CGAffineTransform(a:1,b:-0.39,c:0,d:1,tx:0,ty:0))
 c.setLineCap(.round);c.setLineJoin(.round);c.setLineWidth(28);c.setStrokeColor(color(0.28,0.16,0.08))
 c.move(to:pt(-57,39));c.addLine(to:pt(0,-18));c.addLine(to:pt(57,39));c.strokePath()
 c.move(to:pt(-57,-30));c.addLine(to:pt(0,-87));c.addLine(to:pt(57,-30));c.strokePath()
 c.restoreGState()
 return c.makeImage()!
}
let sizes=[16,32,64,128,256,512,1024]
for n in sizes {
 let data=NSBitmapImageRep(cgImage:render(n)).representation(using:.png,properties:[:])!
 try data.write(to:folder.appendingPathComponent("icon_\(n).png"))
}
