import AppKit
import Foundation

/// Immutable LZFSE-compressed RGBA8 pixel buffer shared across history snapshots
/// so untouched layers take zero additional memory.
final class CompressedLayerPixels {
    let width: Int
    let height: Int
    let compressedData: Data
    let byteCount: Int

    init?(layer: Layer) {
        guard let ptr = layer.context.data else { return nil }
        let count = layer.width * layer.height * 4
        let raw = Data(bytesNoCopy: ptr, count: count, deallocator: .none)
        guard let compressed = try? (raw as NSData).compressed(using: .lzfse) as Data else {
            return nil
        }
        self.width = layer.width
        self.height = layer.height
        self.compressedData = compressed
        self.byteCount = count
    }

    func restore(into layer: Layer) {
        guard layer.width == width, layer.height == height, let dst = layer.context.data else {
            return
        }
        guard let decompressed = try? (compressedData as NSData).decompressed(using: .lzfse) as Data,
              decompressed.count == byteCount
        else {
            return
        }
        decompressed.withUnsafeBytes { buf in
            if let src = buf.baseAddress {
                memcpy(dst, src, byteCount)
            }
        }
    }
}

struct LayerSnapshot {
    let id: UUID
    let name: String
    let opacity: CGFloat
    let isVisible: Bool
    let blendMode: LayerBlendMode
    let pixelRevision: UInt64
    let pixels: CompressedLayerPixels
}

struct HistoryEntry {
    let label: String
    let width: Int
    let height: Int
    let activeLayerIndex: Int
    let layers: [LayerSnapshot]
}

/// Manages clickable undo/redo history for a document using deduplicated LZFSE layer blobs.
final class HistoryManager {
    private(set) var entries: [HistoryEntry] = []
    private(set) var currentIndex: Int = -1

    /// Cap history to keep memory bounded while feeling unlimited.
    private let maxEntries = 100

    /// Cache of last compressed blob per (layerID, pixelRevision) to avoid re-compressing unchanged layers.
    private var blobCache: [UUID: (revision: UInt64, blob: CompressedLayerPixels)] = [:]

    var canUndo: Bool { currentIndex > 0 }
    var canRedo: Bool { currentIndex >= 0 && currentIndex < entries.count - 1 }

    func record(label: String, document: DabDocument) {
        // Discard redo tail if we branched from an earlier history point
        if currentIndex < entries.count - 1 {
            entries.removeSubrange((currentIndex + 1)..<entries.count)
        }

        var snapshots: [LayerSnapshot] = []
        snapshots.reserveCapacity(document.layers.count)

        for layer in document.layers {
            let blob: CompressedLayerPixels
            if let cached = blobCache[layer.id],
               cached.revision == layer.pixelRevision,
               cached.blob.width == layer.width,
               cached.blob.height == layer.height {
                blob = cached.blob
            } else if let fresh = CompressedLayerPixels(layer: layer) {
                blobCache[layer.id] = (layer.pixelRevision, fresh)
                blob = fresh
            } else {
                continue
            }

            snapshots.append(LayerSnapshot(
                id: layer.id,
                name: layer.name,
                opacity: layer.opacity,
                isVisible: layer.isVisible,
                blendMode: layer.blendMode,
                pixelRevision: layer.pixelRevision,
                pixels: blob
            ))
        }

        entries.append(HistoryEntry(
            label: label,
            width: document.width,
            height: document.height,
            activeLayerIndex: document.activeLayerIndex,
            layers: snapshots
        ))

        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        currentIndex = entries.count - 1
    }

    func jump(to index: Int, document: DabDocument) -> Bool {
        guard entries.indices.contains(index), index != currentIndex else { return false }
        let entry = entries[index]
        currentIndex = index

        document.width = entry.width
        document.height = entry.height

        var restoredLayers: [Layer] = []
        restoredLayers.reserveCapacity(entry.layers.count)

        for snap in entry.layers {
            guard let layer = Layer(
                id: snap.id,
                name: snap.name,
                width: entry.width,
                height: entry.height,
                opacity: snap.opacity,
                isVisible: snap.isVisible,
                blendMode: snap.blendMode
            ) else { continue }
            snap.pixels.restore(into: layer)
            layer.pixelRevision = snap.pixelRevision
            blobCache[layer.id] = (snap.pixelRevision, snap.pixels)
            restoredLayers.append(layer)
        }

        document.layers = restoredLayers
        document.activeLayerIndex = min(max(0, entry.activeLayerIndex), max(0, restoredLayers.count - 1))
        document.selection = nil
        document.isDirty = index > 0
        return true
    }

    func undo(document: DabDocument) -> Bool {
        guard canUndo else { return false }
        return jump(to: currentIndex - 1, document: document)
    }

    func redo(document: DabDocument) -> Bool {
        guard canRedo else { return false }
        return jump(to: currentIndex + 1, document: document)
    }
}
