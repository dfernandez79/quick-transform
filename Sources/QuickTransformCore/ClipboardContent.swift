import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A result in the formats it has on the clipboard, as one item (design §10).
public struct ClipboardContent: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        public var type: UTType
        public var data: Data
    }

    /// The best format first. No type is there twice.
    public private(set) var items: [Item] = []

    /// Throws when image data can't be read, so it is never copied.
    public init(_ formats: [ResultFormat]) throws(ScriptError) {
        for format in formats {
            guard let type = format.contentType else { throw ScriptError("macOS doesn't know the type “\(format.type)”.") }
            if Self.isBitmap(type) {
                guard let png = Self.png(format.data, type: type) else { throw ScriptError("The \(format.type) data isn't an image that can be read.") }
                // Two bitmaps are the same picture. One that already was a PNG has lost nothing.
                if type == .png { items.removeAll { $0.type == .png } }
                add(.png, png)
            } else if type == .html {
                add(type, Self.markedUTF8(format.data))
            } else {
                add(type == .plainText ? .utf8PlainText : type, format.data)
            }
        }
        // For the apps that only take text. RTF is left out: its source means nothing to a person.
        if let text = formats.first(where: { $0.contentType.map { $0.conforms(to: .text) && !$0.conforms(to: .rtf) } ?? false }) {
            add(.utf8PlainText, text.data)
        }
    }

    /// Notes and other AppKit apps read HTML that doesn't name its encoding as
    /// Latin-1, which breaks every accent.
    private static func markedUTF8(_ html: Data) -> Data {
        guard let text = String(data: html, encoding: .utf8), !text.isEmpty,
              text.range(of: "charset", options: .caseInsensitive) == nil else { return html }
        return Data("<meta charset=\"utf-8\">".utf8) + html
    }

    private mutating func add(_ type: UTType, _ data: Data) {
        if !items.contains(where: { $0.type == type }) { items.append(Item(type: type, data: data)) }
    }

    /// The format to show or save as a picture.
    public var picture: Item? {
        items.first { $0.type == .png } ?? items.first { $0.type.conforms(to: .image) || $0.type == .pdf }
    }

    private static func isBitmap(_ type: UTType) -> Bool { type.conforms(to: .image) && !type.conforms(to: .svg) }

    /// The image as a PNG, turned the right way up. Nil if it can't be read.
    private static func png(_ data: Data, type: UTType) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        if CGImageSourceGetType(source) as String? == UTType.png.identifier { return data }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // cameras store photos sideways
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ]
        let output = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
