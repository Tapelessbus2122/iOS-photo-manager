import Foundation
import os

enum AppDiagnostics {
    private static let logger = Logger(subsystem: "com.tapelessbus.photoforge", category: "diagnostics")
    private static let ioQueue = DispatchQueue(label: "com.tapelessbus.photoforge.diagnostics", qos: .utility)
    private static let maximumLogSize = 1_000_000
    private static let isoFormatter = ISO8601DateFormatter()
    private static var cachedHandle: FileHandle?
    private static var cachedSize: Int = 0
    private static var pendingBuffer = Data()
    private static var flushScheduled = false

    private static let logURL: URL = {
        let supportDirectory = FileManager.default.urls(for: .applicationSupportDirectory,
                                                        in: .userDomainMask)[0]
            .appendingPathComponent("PhotoForge", isDirectory: true)
        return supportDirectory.appendingPathComponent("diagnostics.log")
    }()

    static func record(_ event: String) {
        logger.notice("\(event, privacy: .public)")
        let now = Date()
        ioQueue.async {
            let timestamp = isoFormatter.string(from: now)
            guard let line = "\(timestamp) \(event)\n".data(using: .utf8) else { return }
            pendingBuffer.append(line)
            if pendingBuffer.count >= 4096 {
                flushPendingLocked()
            } else if !flushScheduled {
                flushScheduled = true
                ioQueue.asyncAfter(deadline: .now() + 2.0) {
                    flushPendingLocked()
                }
            }
        }
    }

    private static func flushPendingLocked() {
        flushScheduled = false
        guard !pendingBuffer.isEmpty else { return }
        let batch = pendingBuffer
        pendingBuffer.removeAll(keepingCapacity: true)

        do {
            if cachedHandle == nil {
                let fm = FileManager.default
                let directory = logURL.deletingLastPathComponent()
                if !fm.fileExists(atPath: directory.path) {
                    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                }
                if !fm.fileExists(atPath: logURL.path) {
                    try Data().write(to: logURL, options: [])
                    cachedSize = 0
                } else {
                    let attrs = try? fm.attributesOfItem(atPath: logURL.path)
                    cachedSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0
                }
                let handle = try FileHandle(forWritingTo: logURL)
                try handle.seekToEnd()
                cachedHandle = handle
            }

            if cachedSize + batch.count > maximumLogSize {
                try? cachedHandle?.close()
                cachedHandle = nil
                let resetData = Data("Log cleared after reaching the size limit.\n".utf8)
                try resetData.write(to: logURL, options: .atomic)
                cachedSize = resetData.count
                let handle = try FileHandle(forWritingTo: logURL)
                try handle.seekToEnd()
                cachedHandle = handle
            }

            if let handle = cachedHandle {
                try handle.write(contentsOf: batch)
                cachedSize += batch.count
            }
        } catch {
            try? cachedHandle?.close()
            cachedHandle = nil
            logger.error("Unable to persist diagnostic event")
        }
    }

    static func recordError(_ event: String, error: Error) {
        let nsError = error as NSError
        record("\(event) error_domain=\(nsError.domain) error_code=\(nsError.code)")
    }

    static func exportFile() throws -> URL {
        try ioQueue.sync {
            flushPendingLocked()
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
            let header = """
            PhotoForge diagnostics
            app_version=\(version) build=\(build)
            os_version=\(ProcessInfo.processInfo.operatingSystemVersionString)

            """
            let contents = (try? Data(contentsOf: logURL)) ?? Data()
            let exportURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhotoForge-Diagnostics-\(UUID().uuidString).txt")
            var exportData = Data(header.utf8)
            exportData.append(contents)
            try exportData.write(to: exportURL, options: .atomic)
            return exportURL
        }
    }
}
