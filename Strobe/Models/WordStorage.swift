import Foundation

/// Encodes and decodes word arrays as newline-delimited UTF-8 data
/// for compact external storage in SwiftData.
enum WordStorage {
    /// Encodes a word array into newline-delimited UTF-8 data in a single pass
    /// without building an intermediate joined String.
    nonisolated static func encode(_ words: [String]) -> Data {
        guard !words.isEmpty else { return Data() }
        var totalBytes = words.count - 1
        for word in words {
            totalBytes += word.utf8.count
        }
        var data = Data(count: totalBytes)
        data.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            var offset = 0
            for (index, word) in words.enumerated() {
                if index > 0 {
                    base[offset] = 0x0A
                    offset += 1
                }
                let copied = word.utf8.withContiguousStorageIfAvailable { src -> Int in
                    let count = src.count
                    if count > 0, let srcBase = src.baseAddress {
                        memcpy(base + offset, srcBase, count)
                    }
                    return count
                }
                if let copied {
                    offset += copied
                } else {
                    for byte in word.utf8 {
                        base[offset] = byte
                        offset += 1
                    }
                }
            }
        }
        return data
    }

    /// Decodes newline-delimited UTF-8 data back into a word array by scanning
    /// for 0x0A bytes directly, avoiding full-blob String allocation and
    /// grapheme-cluster splitting.
    nonisolated static func decode(_ data: Data) -> [String] {
        guard !data.isEmpty else { return [] }
        return data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> [String] in
            guard let base = buffer.baseAddress else { return [] }
            let count = buffer.count
            var words: [String] = []
            words.reserveCapacity(count / 6 + 1)
            var position = 0
            while true {
                let remaining = count - position
                let newline: UnsafeMutableRawPointer? = remaining > 0
                    ? memchr(base + position, 0x0A, remaining)
                    : nil
                let end = newline.map { base.distance(to: UnsafeRawPointer($0)) } ?? count
                words.append(String(decoding: UnsafeRawBufferPointer(rebasing: buffer[position..<end]), as: UTF8.self))
                guard newline != nil else { break }
                position = end + 1
            }
            return words
        }
    }

    /// The words at `range` of the data, as ``decode(_:)`` would give them,
    /// without building the rest: the words before the range are only
    /// counted by their newlines. Words past the end are left out.
    nonisolated static func decode(_ data: Data, range: Range<Int>) -> [String] {
        let range = max(0, range.lowerBound)..<max(0, range.upperBound)
        guard !data.isEmpty, !range.isEmpty else { return [] }
        return data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> [String] in
            guard let base = buffer.baseAddress else { return [] }
            var words: [String] = []
            words.reserveCapacity(min(range.count, 1024))
            var position = 0
            var index = 0
            while index < range.upperBound {
                let newline: UnsafeMutableRawPointer? = position < buffer.count
                    ? memchr(base + position, 0x0A, buffer.count - position)
                    : nil
                let end = newline.map { base.distance(to: UnsafeRawPointer($0)) } ?? buffer.count
                if index >= range.lowerBound {
                    words.append(String(decoding: UnsafeRawBufferPointer(rebasing: buffer[position..<end]), as: UTF8.self))
                }
                guard newline != nil else { break }
                position = end + 1
                index += 1
            }
            return words
        }
    }
}
