import UIKit
import Foundation

struct RenderedPhoto {
    let preview: UIImage
    let raster: Data
    let rows: Int
}

enum Rasterizer {
    static func render(_ image: UIImage, brightness: Double = 0, contrast: Double = 0,
                       dither: Bool = true) -> RenderedPhoto? {
        let width = M02Protocol.width, maxRows = 1024
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(CGFloat(width) / image.size.width, CGFloat(maxRows) / image.size.height)
        let w = max(1, Int((image.size.width * scale).rounded()))
        let h = max(1, Int((image.size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        let normalized = UIGraphicsImageRenderer(size: CGSize(width: width, height: h), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: h))
            image.draw(in: CGRect(x: (width-w)/2, y: 0, width: w, height: h))
        }
        guard let cg = normalized.cgImage else { return nil }
        var rgba = [UInt8](repeating: 255, count: width*h*4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: h, bitsPerComponent: 8,
                                      bytesPerRow: width*4, space: colorSpace, bitmapInfo: info) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: h))
            return true
        }
        guard drawn else { return nil }
        var gray = [Double](repeating: 0, count: width*h)
        let gain = contrast >= 0 ? 1 + contrast/50 : 1 + contrast/100
        for i in gray.indices {
            let lum = Double(rgba[i*4])*0.2126 + Double(rgba[i*4+1])*0.7152 + Double(rgba[i*4+2])*0.0722
            gray[i] = max(0, min(255, (lum-128)*gain+128+brightness))
        }
        var raster = Data(repeating: 0, count: (width/8)*h)
        for y in 0..<h {
            for x in 0..<width {
                let i = y*width+x, value = gray[i] < 128 ? 0 : 255
                let error = gray[i] - Double(value)
                if value == 0 { raster[i/8] |= UInt8(128 >> (i%8)) }
                let v = UInt8(value)
                rgba[i*4] = v; rgba[i*4+1] = v; rgba[i*4+2] = v; rgba[i*4+3] = 255
                if dither {
                    if x+1 < width { gray[i+1] += error*7/16 }
                    if y+1 < h {
                        if x > 0 { gray[i+width-1] += error*3/16 }
                        gray[i+width] += error*5/16
                        if x+1 < width { gray[i+width+1] += error/16 }
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let preview = CGImage(width: width, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                                    bytesPerRow: width*4, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: info),
                                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return RenderedPhoto(preview: UIImage(cgImage: preview), raster: raster, rows: h)
    }

    static func test() -> Data? {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 384, height: 64), format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 384, height: 64))
            UIColor.black.setFill(); context.fill(CGRect(x: 12, y: 7, width: 360, height: 2))
            context.fill(CGRect(x: 12, y: 55, width: 360, height: 2))
            let text = "POCKET PRINT" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 24), .foregroundColor: UIColor.black]
            let size = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: (384-size.width)/2, y: 17), withAttributes: attrs)
        }
        return render(image, dither: false)?.raster
    }
}
