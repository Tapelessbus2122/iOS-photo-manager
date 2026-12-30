import CryptoKit
import Foundation

enum AndroidPreviewEntryStatus: String, Hashable, Sendable {
    case processing = "PROCESSING"
    case ready = "READY"
    case unavailable = "UNAVAILABLE"
}

enum AndroidPreviewDerivativeKind: String, Hashable, Sendable {
    case thumbnail
    case review
}

struct AndroidPreviewDerivative: Identifiable, Hashable, Sendable {
    let photoID: String
    let kind: AndroidPreviewDerivativeKind
    let relativePath: String
    let item: RemoteItem
    let width: Int
    let height: Int

    var id: String { "\(photoID)-\(kind.rawValue)" }
    var size: Int64 { item.size }
    var path: String { item.path }
}

struct AndroidPreviewEntry: Identifiable, Hashable, Sendable {
    let photoID: String
    let original: RemoteItem
    let originalModifiedMilliseconds: Int64
    let status: AndroidPreviewEntryStatus
    let thumbnail: AndroidPreviewDerivative?
    let review: AndroidPreviewDerivative?
    let captureDateMilliseconds: Int64?
    let failureCode: String?

    var id: String { photoID }
    var originalRelativePath: String { String(original.path.dropFirst()) }
    var captureDate: Date? {
        captureDateMilliseconds.map { Date(timeIntervalSince1970: Double($0) / 1_000) }
    }
}

struct AndroidPreviewCatalog: Hashable, Sendable {
    static let maximumDataBytes = 16 * 1_024 * 1_024
    static let maximumEntryCount = 100_000

    let revision: String
    let updatedAtMilliseconds: Int64
    let entries: [AndroidPreviewEntry]

    var updatedAt: Date {
        Date(timeIntervalSince1970: Double(updatedAtMilliseconds) / 1_000)
    }

    static func parse(data: Data) throws -> AndroidPreviewCatalog {
        guard data.count <= maximumDataBytes else {
            throw AndroidPreviewCatalogError.inputTooLarge
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw AndroidPreviewCatalogError.invalidUTF8
        }

        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        guard let rawHeader = lines.first else { throw AndroidPreviewCatalogError.invalidHeader }
        let header = rawHeader.hasSuffix("\r") ? rawHeader.dropLast() : rawHeader
        let headerFields = header.split(separator: "\t", omittingEmptySubsequences: false)
        guard headerFields.count == 3, headerFields[0] == "PFCAT1" else {
            if headerFields.first == "PFCAT2" { throw AndroidPreviewCatalogError.unsupportedVersion }
            throw AndroidPreviewCatalogError.invalidHeader
        }
        let revision = String(headerFields[1])
        guard let revisionNumber = positiveInteger(revision), revisionNumber > 0,
              let updatedAtMilliseconds = nonNegativeInteger(String(headerFields[2])) else {
            throw AndroidPreviewCatalogError.invalidHeader
        }
        guard lines.count - 1 <= maximumEntryCount else {
            throw AndroidPreviewCatalogError.tooManyEntries
        }

        var entries: [AndroidPreviewEntry] = []
        entries.reserveCapacity(lines.count - 1)
        var photoIDs: Set<String> = []
        photoIDs.reserveCapacity(lines.count - 1)
        var originalPaths: Set<String> = []
        originalPaths.reserveCapacity(lines.count - 1)
        for (index, rawLine) in lines.dropFirst().enumerated() {
            let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
            let lineNumber = index + 2
            guard !line.isEmpty, line.utf8.count <= 16_384 else {
                throw AndroidPreviewCatalogError.invalidEntry(line: lineNumber, reason: "empty or oversized row")
            }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 15 else {
                throw AndroidPreviewCatalogError.invalidEntry(line: lineNumber, reason: "expected 15 columns")
            }
            let entry = try parseEntry(fields: fields.map(String.init), line: lineNumber)
            guard photoIDs.insert(entry.photoID).inserted,
                  originalPaths.insert(entry.originalRelativePath).inserted else {
                throw AndroidPreviewCatalogError.invalidEntry(line: lineNumber, reason: "duplicate photo or original path")
            }
            entries.append(entry)
        }
        return AndroidPreviewCatalog(
            revision: revision,
            updatedAtMilliseconds: updatedAtMilliseconds,
            entries: entries
        )
    }

    private static func nonNegativeInteger<S: StringProtocol>(_ value: S) -> Int64? {
        guard !value.isEmpty,
              value.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              value.count == 1 || value.first != "0" else { return nil }
        return Int64(value)
    }

    private static func positiveInteger<S: StringProtocol>(_ value: S) -> Int64? {
        guard let result = nonNegativeInteger(value), result > 0 else { return nil }
        return result
    }

    private static func parseEntry(fields: [String], line: Int) throws -> AndroidPreviewEntry {
        func invalid(_ reason: String) throws -> Never {
            throw AndroidPreviewCatalogError.invalidEntry(line: line, reason: reason)
        }
        func integer(_ value: String, _ name: String, positive: Bool = false) throws -> Int64 {
            let parsed = positive ? positiveInteger(value) : nonNegativeInteger(value)
            guard let result = parsed else { try invalid("invalid \(name)") }
            return result
        }
        func dimension(_ value: String, _ name: String) throws -> Int {
            guard let parsed = positiveInteger(value), parsed <= 16_384 else {
                try invalid("invalid \(name)")
            }
            return Int(parsed)
        }
        func optionalDerivative(kind: AndroidPreviewDerivativeKind,
                                pathIndex: Int,
                                photoID: String) throws -> AndroidPreviewDerivative? {
            let encodedPath = fields[pathIndex]
            let sizeField = fields[pathIndex + 1]
            let widthField = fields[pathIndex + 2]
            let heightField = fields[pathIndex + 3]
            if encodedPath.isEmpty, sizeField.isEmpty, widthField.isEmpty, heightField.isEmpty {
                return nil
            }
            guard !encodedPath.isEmpty, !sizeField.isEmpty, !widthField.isEmpty, !heightField.isEmpty else {
                try invalid("incomplete \(kind.rawValue) derivative")
            }
            let size = try integer(sizeField, "\(kind.rawValue) size", positive: true)
            let width = try dimension(widthField, "\(kind.rawValue) width")
            let height = try dimension(heightField, "\(kind.rawValue) height")
            let relativePath = try AndroidPreviewHub.decodeRelativePath(encodedPath)
            let expected = AndroidPreviewHub.derivativeRelativePath(photoID: photoID, kind: kind)
            guard relativePath == expected, size <= 64 * 1_024 * 1_024 else {
                try invalid("non-canonical or oversized \(kind.rawValue) derivative")
            }
            return AndroidPreviewDerivative(
                photoID: photoID,
                kind: kind,
                relativePath: relativePath,
                item: RemoteItem(
                    name: "\(photoID).jpg",
                    path: "/" + relativePath,
                    isDirectory: false,
                    size: size,
                    modified: nil
                ),
                width: width,
                height: height
            )
        }

        let photoID = fields[0]
        guard photoID.count == 64,
              photoID.unicodeScalars.allSatisfy({ ($0.value >= 48 && $0.value <= 57) || ($0.value >= 97 && $0.value <= 102) }) else {
            try invalid("invalid photoID")
        }
        let originalRelativePath = try AndroidPreviewHub.decodeRelativePath(fields[1])
        guard originalRelativePath != AndroidPreviewHub.bridgeDirectory,
              !originalRelativePath.hasPrefix(AndroidPreviewHub.bridgeDirectory + "/") else {
            try invalid("original path is inside the reserved bridge directory")
        }
        let originalSize = try integer(fields[2], "original size")
        let originalModifiedMilliseconds = try integer(fields[3], "original modification date", positive: true)
        let expectedID = AndroidPreviewHub.photoID(
            relativePath: originalRelativePath,
            size: originalSize,
            modifiedMilliseconds: originalModifiedMilliseconds
        )
        guard photoID == expectedID else { try invalid("photoID does not match original identity") }
        guard let status = AndroidPreviewEntryStatus(rawValue: fields[4]) else {
            try invalid("unknown status")
        }
        let original = RemoteItem(
            name: AndroidPreviewHub.lastPathComponent(originalRelativePath),
            path: "/" + originalRelativePath,
            isDirectory: false,
            size: originalSize,
            modified: Date(timeIntervalSince1970: Double(originalModifiedMilliseconds) / 1_000)
        )
        let thumbnail = try optionalDerivative(kind: .thumbnail, pathIndex: 5, photoID: photoID)
        let review = try optionalDerivative(kind: .review, pathIndex: 9, photoID: photoID)
        let captureDateMilliseconds: Int64?
        if fields[13].isEmpty {
            captureDateMilliseconds = nil
        } else {
            captureDateMilliseconds = try integer(fields[13], "capture date", positive: true)
        }
        let failureCode = fields[14].isEmpty ? nil : fields[14]
        if let failureCode {
            guard failureCode.count <= 64,
                  let first = failureCode.unicodeScalars.first,
                  (65...90).contains(first.value),
                  failureCode.unicodeScalars.allSatisfy({
                      (65...90).contains($0.value) || (48...57).contains($0.value) || $0 == "_"
                  }) else { try invalid("invalid failure code") }
        }
        switch status {
        case .ready:
            guard thumbnail != nil, review != nil, failureCode == nil else {
                try invalid("READY row must contain two derivatives and no failure")
            }
        case .processing:
            guard thumbnail == nil, review == nil, failureCode == nil else {
                try invalid("PROCESSING row cannot reference derivatives or failure")
            }
        case .unavailable:
            guard thumbnail == nil, review == nil else {
                try invalid("UNAVAILABLE row cannot reference derivatives")
            }
        }
        return AndroidPreviewEntry(
            photoID: photoID,
            original: original,
            originalModifiedMilliseconds: originalModifiedMilliseconds,
            status: status,
            thumbnail: thumbnail,
            review: review,
            captureDateMilliseconds: captureDateMilliseconds,
            failureCode: failureCode
        )
    }
}

enum AndroidPreviewCatalogError: LocalizedError, Equatable {
    case inputTooLarge
    case invalidUTF8
    case invalidHeader
    case unsupportedVersion
    case tooManyEntries
    case invalidEntry(line: Int, reason: String)

    var errorDescription: String? {
        switch self {
        case .inputTooLarge: return "The Android preview catalog is too large."
        case .invalidUTF8: return "The Android preview catalog is not valid UTF-8."
        case .invalidHeader: return "The Android preview catalog header is invalid."
        case .unsupportedVersion: return "The Android preview catalog version is not supported."
        case .tooManyEntries: return "The Android preview catalog contains too many entries."
        case .invalidEntry(let line, let reason): return "Invalid Android preview catalog row \(line): \(reason)."
        }
    }
}

enum AndroidPreviewHub {
    static let catalogPath = "/.photoforge-bridge/catalog-v1.tsv"
    static let bridgeDirectory = ".photoforge-bridge"

    static func loadCatalog(provider: RemoteProvider) async throws -> AndroidPreviewCatalog {
        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-android-catalog-\(UUID().uuidString).tsv")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        if let remoteSize = try await provider.fileSize(at: catalogPath),
           remoteSize > Int64(AndroidPreviewCatalog.maximumDataBytes) {
            throw AndroidPreviewCatalogError.inputTooLarge
        }
        try await provider.download(path: catalogPath, to: temporaryURL) { _ in }
        let attributes = try FileManager.default.attributesOfItem(atPath: temporaryURL.path)
        if let size = (attributes[.size] as? NSNumber)?.int64Value,
           size > Int64(AndroidPreviewCatalog.maximumDataBytes) {
            throw AndroidPreviewCatalogError.inputTooLarge
        }
        return try AndroidPreviewCatalog.parse(data: Data(contentsOf: temporaryURL))
    }

    static func photoID(relativePath: String, size: Int64, modifiedMilliseconds: Int64) -> String {
        var identity = Data(relativePath.utf8)
        identity.append(0)
        identity.append(contentsOf: String(size).utf8)
        identity.append(0)
        identity.append(contentsOf: String(modifiedMilliseconds).utf8)
        return SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
    }

    static func derivativeRelativePath(photoID: String, kind: AndroidPreviewDerivativeKind) -> String {
        let directory = kind == .thumbnail ? "thumbnails-v1" : "reviews-v1"
        return "\(bridgeDirectory)/\(directory)/\(photoID).jpg"
    }

    static func encodeRelativePath(_ path: String) -> String {
        Data(path.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decodeRelativePath(_ encoded: String) throws -> String {
        func invalid() throws -> Never {
            throw RemoteError.protocolError("Invalid Base64URL relative path")
        }
        guard !encoded.isEmpty, encoded.utf8.count <= 2_048,
              encoded.unicodeScalars.allSatisfy({
                  ($0.value >= 48 && $0.value <= 57) ||
                  ($0.value >= 65 && $0.value <= 90) ||
                  ($0.value >= 97 && $0.value <= 122) ||
                  $0 == "-" || $0 == "_"
              }) else { try invalid() }
        let standard = encoded.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding = String(repeating: "=", count: (4 - standard.count % 4) % 4)
        guard let data = Data(base64Encoded: standard + padding),
              data.count <= 4_096,
              encodeRelativePath(String(decoding: data, as: UTF8.self)) == encoded,
              let path = String(data: data, encoding: .utf8) else { try invalid() }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.hasPrefix("/"), !path.hasSuffix("/"), !path.contains("\\"),
              !path.contains("\0"), !path.contains("\r"), !path.contains("\n"),
              path.count <= 1_024, path.utf8.count <= 4_096,
              !components.isEmpty, components.count <= 128,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw RemoteError.protocolError("Unsafe relative path in Android preview catalog")
        }
        return path
    }

    static func lastPathComponent(_ path: String) -> String {
        String(path.split(separator: "/").last ?? "")
    }
}
