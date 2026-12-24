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
    }

    @Test func choosesAPicture() throws {
        #expect(try ClipboardContent([.init(type: "image/svg+xml", data: Data("<svg/>".utf8)), .init(type: "image/png", data: png)]).picture?.type == .png)
        #expect(try ClipboardContent([.init(type: "image/svg+xml", data: Data("<svg/>".utf8))]).picture?.type == .svg)
        #expect(try ClipboardContent([.init(type: "text/html", data: Data("<b>".utf8))]).picture == nil)
    }
}
