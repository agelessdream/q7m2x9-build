import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// 使用受 CoreGraphics 支持的 RGBX 上下文，输出无透明通道的 PNG。
let source = URL(fileURLWithPath:"App/brand.png") as CFURL
let target = URL(fileURLWithPath:"App/Assets.xcassets/AppIcon.appiconset/AppIcon.png") as CFURL
guard let file = CGImageSourceCreateWithURL(source,nil),
      let image = CGImageSourceCreateImageAtIndex(file,0,nil),
      let ctx = CGContext(data:nil,width:1024,height:1024,bitsPerComponent:8,bytesPerRow:4096,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),
      let dest = CGImageDestinationCreateWithURL(target,UTType.png.identifier as CFString,1,nil) else {
    fatalError("Cannot initialize app icon")
}
let area = CGRect(x:0,y:0,width:1024,height:1024)
ctx.setFillColor(gray:1,alpha:1)
ctx.fill(area)
ctx.interpolationQuality = .high
ctx.draw(image,in:area)
guard let rgb = ctx.makeImage() else { fatalError("Cannot render app icon") }
CGImageDestinationAddImage(dest,rgb,nil)
guard CGImageDestinationFinalize(dest) else { fatalError("Cannot write app icon") }
