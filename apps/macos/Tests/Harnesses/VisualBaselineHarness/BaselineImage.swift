import AppKit
import CryptoKit

/// sRGB、每像素 4 字节的位图, 便于逐像素比较与写成 PNG。
final class BaselineImage: Equatable {
    let width: Int
    let height: Int
    private let context: CGContext

    init(size: CGSize) {
        width = Int(size.width)
        height = Int(size.height)
        context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }

    convenience init?(png url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.init(size: CGSize(width: image.width, height: image.height))
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    func draw(_ body: (NSRect) -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        body(NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
    }

    var pixels: UnsafeBufferPointer<UInt8> {
        UnsafeBufferPointer(
            start: context.data!.assumingMemoryBound(to: UInt8.self), count: width * height * 4
        )
    }

    /// 按像素内容命名: 相同画面共用一个基线文件。
    var digest: String {
        var hash = SHA256()
        hash.update(data: Data("\(width)x\(height)".utf8))
        hash.update(data: Data(pixels))
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    var png: Data {
        let data = NSMutableData()
        let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, [
            kCGImagePropertyPNGDictionary: [
                // IMAGEIO_PNG_ALL_FILTERS: 逐行选择滤镜, 体积更小。
                kCGImagePropertyPNGCompressionFilter: 0xF8,
            ],
        ] as CFDictionary)
        CGImageDestinationFinalize(target)
        return data as Data
    }

    static func == (left: BaselineImage, right: BaselineImage) -> Bool {
        left.width == right.width && left.height == right.height
            && memcmp(left.context.data!, right.context.data!, left.width * left.height * 4) == 0
    }

    struct Difference {
        var pixels = 0
        var strongest = 0
        var area = CGRect.null
    }

    /// 尺寸相同的两张图的差异, 并在返回图上用红色标出变化的像素。
    func difference(from other: BaselineImage) -> (Difference, BaselineImage) {
        let marked = BaselineImage(size: CGSize(width: width, height: height))
        let target = marked.context.data!.assumingMemoryBound(to: UInt8.self)
        let (mine, theirs) = (pixels, other.pixels)
        var result = Difference()
        for offset in stride(from: 0, to: width * height * 4, by: 4) {
            let delta = (0..<4).map { abs(Int(mine[offset + $0]) - Int(theirs[offset + $0])) }.max()!
            let shade = UInt8(255 - (255 - Int(mine[offset])) / 5)
            (target[offset], target[offset + 1], target[offset + 2]) = delta > 0
                ? (230, 0, 0) : (shade, shade, shade)
            target[offset + 3] = 255
            guard delta > 0 else { continue }
            result.pixels += 1
            result.strongest = max(result.strongest, delta)
            let pixel = offset / 4
            result.area = result.area.union(
                CGRect(x: pixel % width, y: pixel / width, width: 1, height: 1)
            )
        }
        return (result, marked)
    }
}
