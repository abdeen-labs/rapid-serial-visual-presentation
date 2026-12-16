import Foundation

/// Encodes and decodes complexity score arrays as raw binary data
/// for compact external storage in SwiftData.
///
/// Each `Float` is stored as 4 bytes in native byte order. For a 100,000-word
/// document this produces ~400 KB — comparable to the word blob.
enum ComplexityStorage {

    /// Encodes a complexity score array into raw binary data.
    nonisolated static func encode(_ scores: [Float]) -> Data {
        scores.withUnsafeBytes { Data($0) }
    }

    /// Decodes raw binary data back into a complexity score array.
    ///
    /// `Data` from SwiftData's external blob store isn't guaranteed to be
    /// 4-byte aligned, so `loadUnaligned` is required — `load` would trap.
    nonisolated static func decode(_ data: Data) -> [Float] {
        guard !data.isEmpty else { return [] }
        let count = data.count / MemoryLayout<Float>.size
        guard count > 0 else { return [] }
        return [Float](unsafeUninitializedCapacity: count) { dst, initializedCount in
            data.withUnsafeBytes { src in
                if let srcBase = src.baseAddress, let dstBase = dst.baseAddress {
                    memcpy(dstBase, srcBase, count * MemoryLayout<Float>.size)
                }
            }
            initializedCount = count
        }
    }
}
