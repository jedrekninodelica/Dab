import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum DabFileFormatError: LocalizedError {
    case invalidFile
    case unsupportedFormat
    case encodeFailed
    case decodeFailed

    var errorDescription: String? {
        switch self {
        case .invalidFile: return "The file is not a valid Dab project or image."
        case .unsupportedFormat: return "Unsupported file format. Use .dab, .png, or .jpg."
        case .encodeFailed: return "Failed to encode image data."
        case .decodeFailed: return "Failed to decode image data."
        }
    }
}

enum ExportFormat {
    case dab
    case png
    case jpeg(quality: CGFloat)
    case tiff
    case heic(quality: CGFloat)
    case bmp
    case gif
}

/// Handles reading and writing PNG, JPEG, and the native single-file .dab format.
///
/// .dab binary layout:
///   [4 bytes]  ASCII magic "DAB1"
///   [4 bytes]  UInt32 (big-endian) JSON manifest byte length
///   [N bytes]  UTF-8 JSON manifest (width, height, activeLayerIndex, layer metadata)
///   For each layer in manifest order:
///     [4 bytes] UInt32 (big-endian) PNG byte length
///     [M bytes] PNG-encoded RGBA8 layer image
enum FileFormat {
    private static let magic = Data("DAB1".utf8)

    private struct Manifest: Codable {
        let version: Int
        let width: Int
        let height: Int
        let activeLayerIndex: Int
        let layers: [LayerMeta]
    }

    private struct LayerMeta: Codable {
        let id: UUID
        let name: String
        let opacity: CGFloat
        let isVisible: Bool
        let blendMode: LayerBlendMode
    }

    static func open(url: URL) throws -> DabDocument {
        let ext = url.pathExtension.lowercased()
        if ext == "dab" {
            return try openDab(url: url)
        } else {
            return try openRasterImage(url: url)
        }
    }

    static func save(_ document: DabDocument, to url: URL, format: ExportFormat? = nil) throws {
        let resolvedFormat: ExportFormat
        if let format {
            resolvedFormat = format
        } else {
            switch url.pathExtension.lowercased() {
            case "dab": resolvedFormat = .dab
            case "jpg", "jpeg": resolvedFormat = .jpeg(quality: 0.9)
            case "tif", "tiff": resolvedFormat = .tiff
            case "heic": resolvedFormat = .heic(quality: 0.9)
            case "bmp": resolvedFormat = .bmp
            case "gif": resolvedFormat = .gif
            default: resolvedFormat = .png
            }
        }

        switch resolvedFormat {
        case .dab:
            try saveDab(document, to: url)
        case .png:
            try saveRaster(document, to: url, utType: .png, flattenWhite: false, quality: nil)
        case .jpeg(let quality):
            try saveRaster(document, to: url, utType: .jpeg, flattenWhite: true, quality: quality)
        case .tiff:
            try saveRaster(document, to: url, utType: .tiff, flattenWhite: false, quality: nil)
        case .heic(let quality):
            try saveRaster(document, to: url, utType: .heic, flattenWhite: false, quality: quality)
        case .bmp:
            try saveRaster(document, to: url, utType: .bmp, flattenWhite: true, quality: nil)
        case .gif:
            try saveRaster(document, to: url, utType: .gif, flattenWhite: false, quality: nil)
        }
    }

    // MARK: - Raster Images (PNG / JPEG)

    private static func openRasterImage(url: URL) throws -> DabDocument {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw DabFileFormatError.decodeFailed
        }

        let width = cgImage.width
        let height = cgImage.height
        guard let layer = Layer(name: "Background", width: width, height: height) else {
            throw DabFileFormatError.decodeFailed
        }
        layer.draw(image: cgImage)

        return DabDocument(
            title: url.lastPathComponent,
            fileURL: url,
            width: width,
            height: height,
            layers: [layer]
        )
    }

    private static func saveRaster(
        _ document: DabDocument,
        to url: URL,
        utType: UTType,
        flattenWhite: Bool,
        quality: CGFloat?
    ) throws {
        guard let composite = document.compositeImage(backgroundFill: flattenWhite ? .white : nil),
              let dest = CGImageDestinationCreateWithURL(
                url as CFURL,
                utType.identifier as CFString,
                1,
                nil
              )
        else {
            throw DabFileFormatError.encodeFailed
        }
        var options: [CFString: Any] = [:]
        if let q = quality {
            options[kCGImageDestinationLossyCompressionQuality] = max(0.05, min(1.0, q))
        }
        CGImageDestinationAddImage(dest, composite, options.isEmpty ? nil : options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw DabFileFormatError.encodeFailed
        }
    }

    // MARK: - Native .dab Project Format

    private static func saveDab(_ document: DabDocument, to url: URL) throws {
        let metas = document.layers.map {
            LayerMeta(
                id: $0.id,
                name: $0.name,
                opacity: $0.opacity,
                isVisible: $0.isVisible,
                blendMode: $0.blendMode
            )
        }
        let manifest = Manifest(
            version: 1,
            width: document.width,
            height: document.height,
            activeLayerIndex: document.activeLayerIndex,
            layers: metas
        )
        let manifestData = try JSONEncoder().encode(manifest)

        var output = Data()
        output.append(magic)
        appendUInt32(UInt32(manifestData.count), to: &output)
        output.append(manifestData)

        for layer in document.layers {
            guard let png = layer.pngData() else {
                throw DabFileFormatError.encodeFailed
            }
            appendUInt32(UInt32(png.count), to: &output)
            output.append(png)
        }

        try output.write(to: url, options: .atomic)
    }

    private static func openDab(url: URL) throws -> DabDocument {
        let data = try Data(contentsOf: url)
        guard data.count >= 8, data.prefix(4) == magic else {
            throw DabFileFormatError.invalidFile
        }

        var cursor = 4
        guard let manifestLen = readUInt32(from: data, at: &cursor) else {
            throw DabFileFormatError.invalidFile
        }
        let manifestEnd = cursor + Int(manifestLen)
        guard manifestEnd <= data.count else {
            throw DabFileFormatError.invalidFile
        }
        let manifestData = data.subdata(in: cursor..<manifestEnd)
        cursor = manifestEnd

        let manifest = try JSONDecoder().decode(Manifest.self, from: manifestData)
        var layers: [Layer] = []
        layers.reserveCapacity(manifest.layers.count)

        for meta in manifest.layers {
            guard let pngLen = readUInt32(from: data, at: &cursor) else {
                throw DabFileFormatError.invalidFile
            }
            let pngEnd = cursor + Int(pngLen)
            guard pngEnd <= data.count else {
                throw DabFileFormatError.invalidFile
            }
            let pngData = data.subdata(in: cursor..<pngEnd)
            cursor = pngEnd

            guard let layer = Layer.fromPNGData(
                pngData,
                id: meta.id,
                name: meta.name,
                width: manifest.width,
                height: manifest.height,
                opacity: meta.opacity,
                isVisible: meta.isVisible,
                blendMode: meta.blendMode
            ) else {
                throw DabFileFormatError.decodeFailed
            }
            layers.append(layer)
        }

        let doc = DabDocument(
            title: url.lastPathComponent,
            fileURL: url,
            width: manifest.width,
            height: manifest.height,
            layers: layers
        )
        doc.activeLayerIndex = min(max(0, manifest.activeLayerIndex), max(0, layers.count - 1))
        return doc
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
    }

    private static func readUInt32(from data: Data, at cursor: inout Int) -> UInt32? {
        guard cursor + 4 <= data.count else { return nil }
        let b0 = UInt32(data[cursor]) << 24
        let b1 = UInt32(data[cursor + 1]) << 16
        let b2 = UInt32(data[cursor + 2]) << 8
        let b3 = UInt32(data[cursor + 3])
        cursor += 4
        return b0 | b1 | b2 | b3
    }
}
