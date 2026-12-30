import CryptoKit
import Darwin
import Foundation

enum FileDigest {
    static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        _ = Darwin.fcntl(handle.fileDescriptor, F_NOCACHE, 1)
        var hasher = SHA256()
        while true {
            let shouldContinue: Bool = try autoreleasepool {
                let data = try handle.read(upToCount: 1_048_576) ?? Data()
                if data.isEmpty { return false }
                hasher.update(data: data)
                return true
            }
            if !shouldContinue { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func copyResuming(from source: URL, to partial: URL) throws {
        let sourceSize = try fileSize(source)
        var offset: UInt64 = 0
        if FileManager.default.fileExists(atPath: partial.path) {
            let partialSize = try fileSize(partial)
            if partialSize <= sourceSize, try prefixMatches(source, partial, length: partialSize) {
                offset = partialSize
            } else {
                try FileManager.default.removeItem(at: partial)
            }
        }
        if !FileManager.default.fileExists(atPath: partial.path) {
            guard FileManager.default.createFile(atPath: partial.path, contents: nil) else {
                throw RemoteError.connection("Could not create a temporary backup file.")
            }
        }

        let input = try FileHandle(forReadingFrom: source)
        let output = try FileHandle(forWritingTo: partial)
        defer {
            try? input.close()
            try? output.close()
        }
        _ = Darwin.fcntl(input.fileDescriptor, F_NOCACHE, 1)
        try input.seek(toOffset: offset)
        try output.seekToEnd()
        while true {
            let shouldContinue: Bool = try autoreleasepool {
                let data = try input.read(upToCount: 1_048_576) ?? Data()
                if data.isEmpty { return false }
                try output.write(contentsOf: data)
                return true
            }
            if !shouldContinue { break }
        }
        try output.synchronize()
    }

    private static func fileSize(_ url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = attributes[.size] as? NSNumber else {
            throw RemoteError.protocolError("Could not read the file size for \(url.lastPathComponent).")
        }
        return size.uint64Value
    }

    private static func prefixMatches(_ source: URL, _ partial: URL, length: UInt64) throws -> Bool {
        let input = try FileHandle(forReadingFrom: source)
        let existing = try FileHandle(forReadingFrom: partial)
        defer {
            try? input.close()
            try? existing.close()
        }
        _ = Darwin.fcntl(input.fileDescriptor, F_NOCACHE, 1)
        _ = Darwin.fcntl(existing.fileDescriptor, F_NOCACHE, 1)
        var remaining = length
        while remaining > 0 {
            let matches: Bool = try autoreleasepool {
                let count = Int(min(remaining, 1_048_576))
                let sourceData = try input.read(upToCount: count) ?? Data()
                let partialData = try existing.read(upToCount: count) ?? Data()
                guard sourceData.count == count, partialData == sourceData else { return false }
                remaining -= UInt64(count)
                return true
            }
            if !matches { return false }
        }
        return true
    }
}
