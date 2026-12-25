import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import QuickTransformCore

@Suite("Clipboard formats")
struct ClipboardContentTests {
    let png = FakeProvider.pixel

    /// 4 × 2 pixels.
    func image(_ type: UTType, orientation: Int = 1) -> Data {
        let context = CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// 300 × 300 pixels of noise, too large for a decoder to read at once.
    func noise(_ type: UTType) -> Data {
        var seed: UInt32 = 1
        var pixels = (0..<300 * 300 * 4).map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return UInt8(seed >> 24)
        }
        let context = CGContext(data: &pixels, width: 300, height: 300, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImageDestinationEmbedThumbnail: true] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    @Test(arguments: [UTType.png, .jpeg]) func imagesThatWereCutOffAreErrors(_ type: UTType) throws {
        let data = noise(type)
        func read(_ data: Data) throws -> [Int?] {
            size(try #require(try ClipboardContent([.init(type: type.preferredMIMEType!, data: data)]).items.first).data)
        }
        for part in [data.prefix(data.count / 2), data.prefix(data.count - 100), data.dropLast(type == .png ? 12 : 2)] {
            #expect(throws: ScriptError.self) { try read(Data(part)) }
        }
        #expect(try read(data) == [300, 300])
        #expect(try read(data + Data("more\u{0}".utf8)) == [300, 300])
    }

    /// A file that says it is a huge picture.
    @Test func hugeImagesAreErrors() {
        var bytes = png
        bytes.replaceSubrange(16..<24, with: [0, 1, 0, 0, 0, 1, 0, 0]) // 65536 × 65536
        var checksum = UInt32.max // of the header, which ImageIO checks
        for byte in bytes[12..<29] {
            checksum ^= UInt32(byte)
            for _ in 0..<8 { checksum = checksum & 1 == 1 ? checksum >> 1 ^ 0xEDB8_8320 : checksum >> 1 }
        }
        bytes.replaceSubrange(29..<33, with: withUnsafeBytes(of: (~checksum).bigEndian, Array.init))
        bytes.append(Data(count: 8 << 20)) // ImageIO refuses a size that the file is far too small for
        #expect { try ClipboardContent([.init(type: "image/png", data: bytes)]) } throws: { ($0 as? ScriptError)?.message.contains("million pixels") == true }
    }

    func size(_ data: Data) -> [Int?] {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return [info?[kCGImagePropertyPixelWidth] as? Int, info?[kCGImagePropertyPixelHeight] as? Int]
    }

    func types(_ formats: (String, Data)...) throws -> [String] {
        try ClipboardContent(formats.map { ResultFormat(type: $0.0, data: $0.1) }).items.map(\.type.identifier)
    }

    @Test func bitmapsBecomePNG() throws {
        #expect(try ClipboardContent([.init(type: "image/png", data: png)]).items == [.init(type: .png, data: png)])
        for (name, type) in [("image/jpeg", UTType.jpeg), ("image/tiff", .tiff), ("image/gif", .gif)] {
            let item = try #require(try ClipboardContent([.init(type: name, data: image(type))]).items.first)
            #expect(item.type == .png)
            #expect(item.data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
            #expect(size(item.data) == [4, 2])
        }
    }

    @Test func sidewaysPhotosAreTurned() throws {
        let item = try #require(try ClipboardContent([.init(type: "image/jpeg", data: image(.jpeg, orientation: 6))]).items.first)
        #expect(size(item.data) == [2, 4])
    }

    @Test func aWrongLabelIsFixed() throws {
        let item = try #require(try ClipboardContent([.init(type: "image/png", data: image(.jpeg))]).items.first)
        #expect(item.data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func unreadableImagesAreErrors() {
        for data in [Data(), Data("no".utf8), png.prefix(20)] {
            #expect(throws: ScriptError.self) { try ClipboardContent([.init(type: "image/png", data: data)]) }
        }
        #expect(throws: ScriptError.self) { try ClipboardContent([.init(type: "image/nonsense", data: png)]) }
    }

    @Test func otherFormatsAreKept() throws {
        let svg = Data("<svg/>".utf8)
        #expect(try types(("image/svg+xml", svg)) == ["public.svg-image", "public.utf8-plain-text"])
        #expect(try types(("text/html", Data("<b>".utf8)), ("text/plain", Data("b".utf8))) == ["public.html", "public.utf8-plain-text"])
        #expect(try types(("application/pdf", Data("%PDF".utf8))) == ["com.adobe.pdf"])
        #expect(try types(("text/rtf", Data(#"{\rtf1 a}"#.utf8))) == ["public.rtf"])
        #expect(try types(("image/svg+xml", svg), ("image/png", png)) == ["public.svg-image", "public.png", "public.utf8-plain-text"])
        let own = try ClipboardContent([.init(type: "text/html", data: Data("<b>".utf8)), .init(type: "text/plain", data: Data("mine".utf8))])
        #expect(own.items.last?.data == Data("mine".utf8))
    }

    @Test func htmlSaysItIsUTF8() throws {
        func html(_ text: String) throws -> [String] {
            try ClipboardContent([.init(type: "text/html", data: Data(text.utf8))]).items.map { String(decoding: $0.data, as: UTF8.self) }
        }
        #expect(try html("<b>ñ</b>") == ["<meta charset=\"utf-8\"><b>ñ</b>", "<b>ñ</b>"])
        let own = "<html><head><META CHARSET=utf-8></head>ñ</html>"
        #expect(try html(own) == [own, own])
        let old = #"<meta http-equiv="Content-Type" content="text/html; charset=utf-8">ñ"#
        #expect(try html(old) == [old, old])
        for other in ["<p>ñ charset</p>", "<p>charset=utf-8</p>", "<!-- <meta charset=utf-8> -->ñ", #"<meta name="description" content="a charset=x">ñ"#] {
            #expect(try html(other).first == "<meta charset=\"utf-8\">" + other)
        }
    }

    @Test func choosesAPicture() throws {
        #expect(try ClipboardContent([.init(type: "image/svg+xml", data: Data("<svg/>".utf8)), .init(type: "image/png", data: png)]).picture?.type == .png)
        #expect(try ClipboardContent([.init(type: "image/svg+xml", data: Data("<svg/>".utf8))]).picture?.type == .svg)
        #expect(try ClipboardContent([.init(type: "text/html", data: Data("<b>".utf8))]).picture == nil)
    }
}
