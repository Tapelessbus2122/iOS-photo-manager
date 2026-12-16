import Foundation

enum AppDiagnostics {
    private static let ioQueue = DispatchQueue(label: "com.tapelessbus.photoforge.diagnostics", qos: .utility)
    private static let maximumLogSize = 1_000_000
    private static let isoFormatter = ISO8601DateFormatter()

    private static let logURL: URL = {
        let supportDirectory = FileManager.default.urls(for: .applicationSupportDirectory,
                                                        in: .userDomainMask)[0]
            .appendingPathComponent("PhotoForge", isDirectory: true)
        return supportDirectory.appendingPathComponent("diagnostics.log")
    }()

    static func record(_ event: String) {
        NSLog("%@", event)
        let now = Date()
        ioQueue.async {
            let timestamp = isoFormatter.string(from: now)
            guard let line = "\(timestamp) \(event)\n".data(using: .utf8) else { return }

            do {
                let directory = logURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: directory,
                                                        withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: logURL.path) {
                    try Data().write(to: logURL, options: .atomic)
                }

                let attributes = try? FileManager.default.attributesOfItem(atPath: logURL.path)
                let currentSize = (attributes?[.size] as? NSNumber)?.intValue ?? 0
                if currentSize + line.count > maximumLogSize {
                    try Data("Log cleared after reaching the size limit.\n".utf8)
                        .write(to: logURL, options: .atomic)
                }

                let handle = try FileHandle(forWritingTo: logURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            } catch {
                NSLog("Unable to persist diagnostic event")
            }
        }
    }

    static func recordError(_ event: String, error: Error) {
        let nsError = error as NSError
        record("\(event) error_domain=\(nsError.domain) error_code=\(nsError.code)")
    }

    static func exportFile() throws -> URL {
        try ioQueue.sync {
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
