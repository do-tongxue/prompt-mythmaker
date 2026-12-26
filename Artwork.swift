import AppKit

/// Build tool. The original avatar stays transparent in the app's UI.
@main
private enum Artwork {
    static func main() {
        do {
            guard CommandLine.arguments.count == 3 else {
                throw Failure("用法：Artwork Avatar.png AppIcon.icns")
            }
            let source = URL(fileURLWithPath: CommandLine.arguments[1])
            let destination = URL(fileURLWithPath: CommandLine.arguments[2])
            guard let image = CGImageSourceCreateWithURL(source as CFURL, nil),
                  let avatar = CGImageSourceCreateImageAtIndex(image, 0, nil) else {
                throw Failure("无法读取图像 \(source.path)")
            }
            try package(try compose(avatar), to: destination)
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func canvas(_ size: Int) throws -> CGContext {
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure("无法创建图像画布")
        }
        return context
    }

    private static func compose(_ avatar: CGImage) throws -> CGImage {
        let context = try canvas(1024)
        let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                          cornerWidth: 186, cornerHeight: 186, transform: nil)
        let top = CGColor(srgbRed: 1, green: 164/255, blue: 95/255, alpha: 1)
        let bottom = CGColor(srgbRed: 1, green: 115/255, blue: 58/255, alpha: 1)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -11), blur: 19,
                          color: CGColor(gray: 0, alpha: 0.24))
        context.addPath(tile)
        context.setFillColor(bottom)
        context.fillPath()
        context.restoreGState()

        context.addPath(tile)
        context.clip()
        let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924),
                                   end: CGPoint(x: 512, y: 100), options: [])
        context.addPath(tile)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.24))
        context.setLineWidth(8)
        context.strokePath()

        context.setFillColor(CGColor(srgbRed: 1, green: 0.97, blue: 0.81, alpha: 1))
        for (x, y, unit) in [(214, 745, 24), (798, 750, 18)] {
            let offset = unit / 2
            context.fill(CGRect(x: x - offset, y: y - 3 * offset, width: unit, height: 3 * unit))
            context.fill(CGRect(x: x - 3 * offset, y: y - offset, width: 3 * unit, height: unit))
        }
        let scale = 788 / CGFloat(max(avatar.width, avatar.height))
        let width = CGFloat(avatar.width) * scale
        let height = CGFloat(avatar.height) * scale
        context.interpolationQuality = .high
        context.draw(avatar, in: CGRect(x: 512 - width/2, y: 502 - height/2,
                                       width: width, height: height).integral)
        guard let output = context.makeImage() else { throw Failure("无法生成图标") }
        return output
    }

    private static func package(_ image: CGImage, to destination: URL) throws {
        // The big-endian length includes the eight-byte type and length header.
        func block(_ type: String, _ payload: Data) -> Data {
            var data = Data(type.utf8)
            withUnsafeBytes(of: UInt32(payload.count + 8).bigEndian) { data.append(contentsOf: $0) }
            data.append(payload)
            return data
        }
        let sizes = [
            ("ic04", 16), ("ic05", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512),
            ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512), ("ic10", 1024)
        ]
        var contents = Data()
        for (type, size) in sizes {
            let context = try canvas(size)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            if type == "ic04" || type == "ic05" {
                contents.append(block(type, try tinyIcon(context, size)))
            } else {
                guard let raster = context.makeImage(),
                      let png = NSBitmapImageRep(cgImage: raster).representation(using: .png, properties: [:])
                else { throw Failure("无法输出 \(size) 像素图标") }
                contents.append(block(type, png))
            }
        }
        try block("icns", contents).write(to: destination, options: .atomic)
    }

    // macOS reads the two small 1x sizes as planar ARGB. Use literal packets
    // of 128 bytes each, converting the canvas's premultiplied RGBA to ARGB.
    private static func tinyIcon(_ context: CGContext, _ size: Int) throws -> Data {
        guard let data = context.data else { throw Failure("无法读取小图标") }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var result = Data("ARGB".utf8)
        for channel in [3, 0, 1, 2] {
            for i in 0..<(size * size) {
                if i % 128 == 0 { result.append(127) }
                let pixel = bytes + (i / size) * context.bytesPerRow + (i % size) * 4
                let alpha = Int(pixel[3])
                let value = channel == 3 ? alpha : (255 * Int(pixel[channel]) + alpha/2) / max(alpha, 1)
                result.append(UInt8(clamping: value))
            }
        }
        return result
    }
}
