import Foundation

struct OffloadManifestEntry: Codable, Hashable, Identifiable, Sendable {
    var id: String { relativePath }
    let relativePath: String
    let sizeBytes: Int64
    let sha256: String
    let fileModificationDate: Date?
    let hashDate: Date
}

struct OffloadManifest: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let createdAt: Date
    let transferKind: TransferHistoryKind
    let sourceTitle: String
    let destinationTitle: String
    let destinationRootPath: String?
    let destinationLocationKind: String
    let externalDriveID: UUID?
    let appName: String
    let appVersion: String
    let entries: [OffloadManifestEntry]

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        transferKind: TransferHistoryKind,
        sourceTitle: String,
        destinationTitle: String,
        destinationRootPath: String? = nil,
        destinationLocationKind: String,
        externalDriveID: UUID? = nil,
        appName: String = "PhotoForge",
        appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.19.0",
        entries: [OffloadManifestEntry]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.transferKind = transferKind
        self.sourceTitle = sourceTitle
        self.destinationTitle = destinationTitle
        self.destinationRootPath = destinationRootPath
        self.destinationLocationKind = destinationLocationKind
        self.externalDriveID = externalDriveID
        self.appName = appName
        self.appVersion = appVersion
        self.entries = entries
    }

    var fileCount: Int { entries.count }
    var totalBytes: Int64 { entries.reduce(0) { $0 + $1.sizeBytes } }

    var suggestedBaseFilename: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        let stamp = formatter.string(from: createdAt)
        let prefix = id.uuidString.prefix(6)
        return "PhotoForge_\(stamp)_\(prefix)"
    }

    @MainActor
    func resolvedStorageLocation() -> StorageLocation? {
        switch destinationLocationKind {
        case "local":
            return .local
        case "external":
            if let externalDriveID,
               let drive = ExternalDriveStore.shared.drives.first(where: { $0.id == externalDriveID }) {
                return .external(drive)
            }
            return nil
        default:
            return nil
        }
    }
}

enum OffloadManifestError: LocalizedError {
    case unreadableManifest
    case noEntriesFound

    var errorDescription: String? {
        switch self {
        case .unreadableManifest:
            return "The manifest file could not be read as ASC MHL XML or SHA-256 CSV."
        case .noEntriesFound:
            return "No file checksum entries were found inside the manifest."
        }
    }
}

enum OffloadManifestCodec {
    private static let isoFormatterLock = NSLock()
    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    private static let mhlDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return formatter
    }()

    private static func formatISO(_ date: Date) -> String {
        isoFormatterLock.lock()
        defer { isoFormatterLock.unlock() }
        return isoFormatter.string(from: date)
    }

    private static func parseISO(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        isoFormatterLock.lock()
        defer { isoFormatterLock.unlock() }
        if let d = isoFormatter.date(from: trimmed) { return d }
        return mhlDateFormatter.date(from: trimmed)
    }

    static func encodeASCMHL(_ manifest: OffloadManifest) -> String {
        var lines: [String] = []
        lines.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        lines.append("<hashlist version=\"1.1\">")
        lines.append("  <creatorinfo>")
        lines.append("    <creationdate>\(xmlEscape(formatISO(manifest.createdAt)))</creationdate>")
        lines.append("    <hostname>\(xmlEscape(ProcessInfo.processInfo.hostName))</hostname>")
        lines.append("    <application>\(xmlEscape(manifest.appName))</application>")
        lines.append("    <applicationversion>\(xmlEscape(manifest.appVersion))</applicationversion>")
        lines.append("    <tool>PhotoForge Verified Offload</tool>")
        lines.append("  </creatorinfo>")

        for entry in manifest.entries {
            lines.append("  <hash>")
            lines.append("    <file>\(xmlEscape(entry.relativePath))</file>")
            lines.append("    <size>\(entry.sizeBytes)</size>")
            if let modified = entry.fileModificationDate {
                lines.append("    <lastmodificationdate>\(xmlEscape(formatISO(modified)))</lastmodificationdate>")
            }
            lines.append("    <sha256>\(xmlEscape(entry.sha256.lowercased()))</sha256>")
            lines.append("    <hashdate>\(xmlEscape(formatISO(entry.hashDate)))</hashdate>")
            lines.append("  </hash>")
        }

        lines.append("</hashlist>")
        return lines.joined(separator: "\n") + "\n"
    }

    static func encodeCSV(_ manifest: OffloadManifest) -> String {
        var rows: [String] = []
        rows.append("relative_path,size_bytes,sha256,hash_algorithm,modified_utc,hashed_utc,source,destination")
        for entry in manifest.entries {
            let modText = entry.fileModificationDate.map(formatISO) ?? ""
            let cols = [
                csvEscape(entry.relativePath),
                String(entry.sizeBytes),
                csvEscape(entry.sha256.lowercased()),
                "SHA-256",
                csvEscape(modText),
                csvEscape(formatISO(entry.hashDate)),
                csvEscape(manifest.sourceTitle),
                csvEscape(manifest.destinationTitle)
            ]
            rows.append(cols.joined(separator: ","))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }

    static func parse(data: Data, fileExtension: String? = nil) throws -> [OffloadManifestEntry] {
        let ext = fileExtension?.lowercased() ?? ""
        if ext == "mhl" || ext == "xml" {
            let entries = parseASCMHL(data: data)
            guard !entries.isEmpty else { throw OffloadManifestError.noEntriesFound }
            return entries
        }
        if ext == "csv" {
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                throw OffloadManifestError.unreadableManifest
            }
            let entries = parseCSV(text)
            guard !entries.isEmpty else { throw OffloadManifestError.noEntriesFound }
            return entries
        }

        let xmlEntries = parseASCMHL(data: data)
        if !xmlEntries.isEmpty {
            return xmlEntries
        }
        if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
            let csvEntries = parseCSV(text)
            if !csvEntries.isEmpty {
                return csvEntries
            }
        }
        throw OffloadManifestError.unreadableManifest
    }

    private static func parseASCMHL(data: Data) -> [OffloadManifestEntry] {
        let delegate = MHLXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return [] }
        return delegate.entries
    }

    private static func parseCSV(_ text: String) -> [OffloadManifestEntry] {
        let table = parseCSVRows(text)
        guard table.count >= 2 else { return [] }

        let headers = table[0].map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: " ", with: "_")
        }

        guard let pathCol = headers.firstIndex(where: {
            ["relative_path", "path", "file", "file_path", "filename"].contains($0)
        }),
        let hashCol = headers.firstIndex(where: {
            ["sha256", "sha-256", "hash", "checksum", "digest"].contains($0)
        }) else {
            return []
        }

        let sizeCol = headers.firstIndex(where: { ["size_bytes", "size", "bytes"].contains($0) })
        let modCol = headers.firstIndex(where: { ["modified_utc", "lastmodificationdate", "modified"].contains($0) })
        let hashDateCol = headers.firstIndex(where: { ["hashed_utc", "hashdate"].contains($0) })

        var results: [OffloadManifestEntry] = []
        let now = Date()
        for row in table.dropFirst() {
            guard pathCol < row.count, hashCol < row.count else { continue }
            let path = normalizeRelativePath(row[pathCol])
            let hash = row[hashCol].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !path.isEmpty, hash.count >= 32 else { continue }
            let size: Int64 = (sizeCol.flatMap { $0 < row.count ? Int64(row[$0].trimmingCharacters(in: .whitespacesAndNewlines)) : nil }) ?? 0
            let modDate = modCol.flatMap { $0 < row.count ? parseISO(row[$0]) : nil }
            let hDate = hashDateCol.flatMap { $0 < row.count ? parseISO(row[$0]) : nil } ?? now
            results.append(
                OffloadManifestEntry(
                    relativePath: path,
                    sizeBytes: size,
                    sha256: hash,
                    fileModificationDate: modDate,
                    hashDate: hDate
                )
            )
        }
        return results
    }

    private static func parseCSVRows(_ input: String) -> [[String]] {
        let normalized = input
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        var iterator = normalized.makeIterator()

        while let ch = iterator.next() {
            if inQuotes {
                if ch == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" {
                            currentField.append("\"")
                        } else if next == "," {
                            currentRow.append(currentField)
                            currentField = ""
                            inQuotes = false
                        } else if next == "\n" {
                            currentRow.append(currentField)
                            rows.append(currentRow)
                            currentRow = []
                            currentField = ""
                            inQuotes = false
                        } else {
                            inQuotes = false
                            currentField.append(next)
                        }
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    currentRow.append(currentField)
                    currentField = ""
                } else if ch == "\n" {
                    currentRow.append(currentField)
                    if !(currentRow.count == 1 && currentRow[0].isEmpty) {
                        rows.append(currentRow)
                    }
                    currentRow = []
                    currentField = ""
                } else {
                    currentField.append(ch)
                }
            }
        }
        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            if !(currentRow.count == 1 && currentRow[0].isEmpty) {
                rows.append(currentRow)
            }
        }
        return rows
    }

    static func normalizeRelativePath(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        while cleaned.hasPrefix("./") {
            cleaned.removeFirst(2)
        }
        while cleaned.hasPrefix("/") {
            cleaned.removeFirst()
        }
        return cleaned
    }

    private static func xmlEscape(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func csvEscape(_ raw: String) -> String {
        let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
        if escaped.contains(",") || escaped.contains("\"") || escaped.contains("\n") || escaped.contains("\r") {
            return "\"\(escaped)\""
        }
        return escaped
    }

    private final class MHLXMLParserDelegate: NSObject, XMLParserDelegate {
        var entries: [OffloadManifestEntry] = []

        private var inHash = false
        private var currentElement = ""
        private var buffer = ""

        private var filePath: String?
        private var sizeText: String?
        private var sha256Text: String?
        private var modifiedText: String?
        private var hashDateText: String?

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let lower = elementName.lowercased()
            currentElement = lower
            buffer = ""
            if lower == "hash" {
                inHash = true
                filePath = nil
                sizeText = nil
                sha256Text = nil
                modifiedText = nil
                hashDateText = nil
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard inHash else { return }
            buffer += string
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let lower = elementName.lowercased()
            let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)

            if inHash {
                switch lower {
                case "file": filePath = value
                case "size": sizeText = value
                case "sha256": sha256Text = value
                case "lastmodificationdate": modifiedText = value
                case "hashdate": hashDateText = value
                case "hash":
                    inHash = false
                    if let rawPath = filePath, let rawHash = sha256Text {
                        let normalizedPath = OffloadManifestCodec.normalizeRelativePath(rawPath)
                        let cleanHash = rawHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if !normalizedPath.isEmpty && !cleanHash.isEmpty {
                            let size = sizeText.flatMap { Int64($0) } ?? 0
                            let modDate = modifiedText.flatMap(OffloadManifestCodec.parseISO)
                            let hDate = hashDateText.flatMap(OffloadManifestCodec.parseISO) ?? Date()
                            entries.append(
                                OffloadManifestEntry(
                                    relativePath: normalizedPath,
                                    sizeBytes: size,
                                    sha256: cleanHash,
                                    fileModificationDate: modDate,
                                    hashDate: hDate
                                )
                            )
                        }
                    }
                default:
                    break
                }
            }
            currentElement = ""
            buffer = ""
        }
    }
}

final class OffloadManifestStore {
    static let shared = OffloadManifestStore()

    private let directoryURL: URL
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            self.directoryURL = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PhotoForge", isDirectory: true)
                .appendingPathComponent("Manifests", isDirectory: true)
        }
    }

    func save(_ manifest: OffloadManifest) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let data = try encoder.encode(manifest)
        try data.write(to: fileURL(for: manifest.id), options: .atomic)
    }

    func load(id: UUID) -> OffloadManifest? {
        let url = fileURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(OffloadManifest.self, from: data)
    }

    func delete(id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(for: id))
    }

    func clearAll() {
        try? FileManager.default.removeItem(at: directoryURL)
    }

    func writeTemporaryMHL(for manifest: OffloadManifest) throws -> URL {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(manifest.suggestedBaseFilename).mhl")
        try Data(OffloadManifestCodec.encodeASCMHL(manifest).utf8).write(to: tempURL, options: .atomic)
        return tempURL
    }

    func writeTemporaryCSV(for manifest: OffloadManifest) throws -> URL {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(manifest.suggestedBaseFilename).csv")
        try Data(OffloadManifestCodec.encodeCSV(manifest).utf8).write(to: tempURL, options: .atomic)
        return tempURL
    }

    private func fileURL(for id: UUID) -> URL {
        directoryURL.appendingPathComponent("\(id.uuidString).json")
    }

    @MainActor
    static func writeDestinationSidecars(
        manifest: OffloadManifest,
        destination: StorageLocation,
        rootPath: String
    ) async -> (mhlPath: String?, csvPath: String?) {
        let mhlContent = OffloadManifestCodec.encodeASCMHL(manifest)
        let csvContent = OffloadManifestCodec.encodeCSV(manifest)
        let baseName = manifest.suggestedBaseFilename
        let mhlName = "\(baseName).mhl"
        let csvName = "\(baseName).csv"

        switch destination {
        case .local, .external:
            do {
                let rootURL = try LocalStore.localURL(path: rootPath, in: destination)
                try await Task.detached(priority: .utility) {
                    let manifestsDir = rootURL.appendingPathComponent("_manifests", isDirectory: true)
                    try FileManager.default.createDirectory(at: manifestsDir, withIntermediateDirectories: true)
                    let mhlURL = manifestsDir.appendingPathComponent(mhlName)
                    let csvURL = manifestsDir.appendingPathComponent(csvName)
                    try Data(mhlContent.utf8).write(to: mhlURL, options: .atomic)
                    try Data(csvContent.utf8).write(to: csvURL, options: .atomic)
                }.value
                let relFolder = RemotePath.join(rootPath, "_manifests")
                return (
                    RemotePath.join(relFolder, mhlName),
                    RemotePath.join(relFolder, csvName)
                )
            } catch {
                AppDiagnostics.recordError("manifest.sidecar_write_failed", error: error)
                return (nil, nil)
            }

        case .server(let profile):
            let server = ServerStore.shared.provider(for: profile)
            let sidecarFolder = RemotePath.join(rootPath, "_manifests")
            let mhlTemp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(mhlName)")
            let csvTemp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(csvName)")
            defer {
                try? FileManager.default.removeItem(at: mhlTemp)
                try? FileManager.default.removeItem(at: csvTemp)
            }
            do {
                try await server.connect()
                let existing = try await server.list(path: rootPath)
                if !existing.contains(where: { $0.isDirectory && $0.name == "_manifests" }) {
                    try await server.createDirectory(path: sidecarFolder)
                }
                let remoteMHL = RemotePath.join(sidecarFolder, mhlName)
                let remoteCSV = RemotePath.join(sidecarFolder, csvName)
                try Data(mhlContent.utf8).write(to: mhlTemp, options: .atomic)
                try Data(csvContent.utf8).write(to: csvTemp, options: .atomic)
                try await server.upload(localURL: mhlTemp, to: remoteMHL) { _ in }
                try await server.upload(localURL: csvTemp, to: remoteCSV) { _ in }
                return (remoteMHL, remoteCSV)
            } catch {
                AppDiagnostics.recordError("manifest.server_sidecar_write_failed", error: error)
                return (nil, nil)
            }
        }
    }
}

enum OffloadManifestVerifier {
    enum Status: String, Sendable {
        case match
        case mismatch
        case missing
    }

    struct FileResult: Identifiable, Sendable {
        let id: String
        let relativePath: String
        let expectedSHA256: String
        let actualSHA256: String?
        let expectedBytes: Int64
        let actualBytes: Int64?
        let status: Status
    }

    struct Report: Identifiable, Sendable {
        let id = UUID()
        let manifestTitle: String
        let verifiedRootTitle: String
        let verifiedAt: Date
        let totalEntries: Int
        let matchedCount: Int
        let mismatchedCount: Int
        let missingCount: Int
        let fileResults: [FileResult]

        var isFullyVerified: Bool {
            totalEntries > 0 && mismatchedCount == 0 && missingCount == 0
        }
    }

    @MainActor
    static func verify(
        entries: [OffloadManifestEntry],
        againstRootLocation location: StorageLocation,
        rootPath: String,
        manifestTitle: String,
        progress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) async throws -> Report {
        var acquiredDrive: ExternalDrive?
        if case .external(let drive) = location {
            _ = try ExternalDriveStore.shared.beginAccess(drive)
            acquiredDrive = drive
        }
        defer {
            if let acquiredDrive {
                ExternalDriveStore.shared.endAccess(acquiredDrive)
            }
        }

        if case .server(let profile) = location {
            try await ServerStore.shared.provider(for: profile).connect()
        }

        let total = entries.count
        var results: [FileResult] = []
        results.reserveCapacity(total)
        var matched = 0
        var mismatched = 0
        var missing = 0

        switch location {
        case .local, .external:
            let baseURL = try LocalStore.localURL(path: rootPath, in: location)
            for (index, entry) in entries.enumerated() {
                try Task.checkCancellation()
                progress?(index, total, entry.relativePath)

                let components = entry.relativePath
                    .split(separator: "/")
                    .map(String.init)
                let targetURL = components.reduce(baseURL) { url, part in
                    url.appendingPathComponent(part, isDirectory: false)
                }

                guard FileManager.default.fileExists(atPath: targetURL.path) else {
                    missing += 1
                    results.append(
                        FileResult(
                            id: entry.id,
                            relativePath: entry.relativePath,
                            expectedSHA256: entry.sha256.lowercased(),
                            actualSHA256: nil,
                            expectedBytes: entry.sizeBytes,
                            actualBytes: nil,
                            status: .missing
                        )
                    )
                    continue
                }

                let fileAttrs = try? FileManager.default.attributesOfItem(atPath: targetURL.path)
                let actualBytes = (fileAttrs?[.size] as? NSNumber)?.int64Value
                let actualDigest = try await Task.detached(priority: .utility) {
                    try FileDigest.sha256(targetURL)
                }.value.lowercased()

                if actualDigest == entry.sha256.lowercased() {
                    matched += 1
                    results.append(
                        FileResult(
                            id: entry.id,
                            relativePath: entry.relativePath,
                            expectedSHA256: entry.sha256.lowercased(),
                            actualSHA256: actualDigest,
                            expectedBytes: entry.sizeBytes,
                            actualBytes: actualBytes,
                            status: .match
                        )
                    )
                } else {
                    mismatched += 1
                    results.append(
                        FileResult(
                            id: entry.id,
                            relativePath: entry.relativePath,
                            expectedSHA256: entry.sha256.lowercased(),
                            actualSHA256: actualDigest,
                            expectedBytes: entry.sizeBytes,
                            actualBytes: actualBytes,
                            status: .mismatch
                        )
                    )
                }
            }

        case .server(let profile):
            let server = ServerStore.shared.provider(for: profile)
            for (index, entry) in entries.enumerated() {
                try Task.checkCancellation()
                progress?(index, total, entry.relativePath)

                let remotePath = RemotePath.join(rootPath, entry.relativePath)
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("verify-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: tempURL) }

                do {
                    try await server.download(path: remotePath, to: tempURL) { _ in }
                } catch {
                    missing += 1
                    results.append(
                        FileResult(
                            id: entry.id,
                            relativePath: entry.relativePath,
                            expectedSHA256: entry.sha256.lowercased(),
                            actualSHA256: nil,
                            expectedBytes: entry.sizeBytes,
                            actualBytes: nil,
                            status: .missing
                        )
                    )
                    continue
                }

                let fileAttrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path)
                let actualBytes = (fileAttrs?[.size] as? NSNumber)?.int64Value
                let actualDigest = try await Task.detached(priority: .utility) {
                    try FileDigest.sha256(tempURL)
                }.value.lowercased()

                if actualDigest == entry.sha256.lowercased() {
                    matched += 1
                    results.append(
                        FileResult(
                            id: entry.id,
                            relativePath: entry.relativePath,
                            expectedSHA256: entry.sha256.lowercased(),
                            actualSHA256: actualDigest,
                            expectedBytes: entry.sizeBytes,
                            actualBytes: actualBytes,
                            status: .match
                        )
                    )
                } else {
                    mismatched += 1
                    results.append(
                        FileResult(
                            id: entry.id,
                            relativePath: entry.relativePath,
                            expectedSHA256: entry.sha256.lowercased(),
                            actualSHA256: actualDigest,
                            expectedBytes: entry.sizeBytes,
                            actualBytes: actualBytes,
                            status: .mismatch
                        )
                    )
                }
            }
        }

        return Report(
            manifestTitle: manifestTitle,
            verifiedRootTitle: "\(location.title) (\(rootPath))",
            verifiedAt: Date(),
            totalEntries: total,
            matchedCount: matched,
            mismatchedCount: mismatched,
            missingCount: missing,
            fileResults: results
        )
    }
}
