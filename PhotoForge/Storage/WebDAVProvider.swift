import Foundation

final class WebDAVProvider: RemoteProvider, @unchecked Sendable {
    let kind: ServerKind = .webdav

    private let profile: ServerProfile
    private let password: String
    private let session: URLSession

    init(profile: ServerProfile, password: String) {
        self.profile = profile
        self.password = password
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.waitsForConnectivity = true
        self.session = URLSession(configuration: configuration)
    }

    private var baseURL: URL? {
        var components = URLComponents()
        components.scheme = profile.useTLS ? "https" : "http"
        components.host = profile.host
        components.port = profile.port
        let base = profile.basePath.hasPrefix("/") ? profile.basePath : "/" + profile.basePath
        components.path = base.hasSuffix("/") ? base : base + "/"
        return components.url
    }

    private func url(for path: String) throws -> URL {
        guard let baseURL else { throw RemoteError.connection("invalid server address") }
        let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
        guard let encoded = relative.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: encoded, relativeTo: baseURL) else {
            throw RemoteError.protocolError("Could not build a URL for \(path)")
        }
        return url
    }

    private func request(_ method: String, path: String, headers: [String: String] = [:], body: Data? = nil) throws -> URLRequest {
        var request = URLRequest(url: try url(for: path))
        request.httpMethod = method
        request.httpBody = body
        if !profile.username.isEmpty {
            let token = Data("\(profile.username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        return request
    }

    private var lastVerifiedConnectionAt: Date?
    private let connectionStateLock = NSLock()

    func connect() async throws {
        let shouldSkip: Bool = connectionStateLock.withLock {
            if let last = lastVerifiedConnectionAt, Date().timeIntervalSince(last) < 60 {
                return true
            }
            return false
        }
        if shouldSkip { return }

        let body = """
        <?xml version="1.0" encoding="utf-8" ?>
        <d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>
        """
        let request = try request("PROPFIND", path: "/",
                                  headers: ["Depth": "0", "Content-Type": "application/xml"],
                                  body: Data(body.utf8))
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RemoteError.connection("no response") }
        if http.statusCode == 401 { throw RemoteError.connection("authentication failed") }
        guard (200...299).contains(http.statusCode) || http.statusCode == 207 else {
            throw RemoteError.connection("server returned \(http.statusCode)")
        }
        connectionStateLock.withLock {
            lastVerifiedConnectionAt = Date()
        }
    }

    func disconnect() async {
        connectionStateLock.withLock {
            lastVerifiedConnectionAt = nil
        }
        session.invalidateAndCancel()
    }

    func list(path: String) async throws -> [RemoteItem] {
        let body = """
        <?xml version="1.0" encoding="utf-8" ?>
        <d:propfind xmlns:d="DAV:"><d:prop>
        <d:resourcetype/><d:getcontentlength/><d:getlastmodified/>
        </d:prop></d:propfind>
        """
        let request = try request("PROPFIND", path: path,
                                  headers: ["Depth": "1", "Content-Type": "application/xml"],
                                  body: Data(body.utf8))
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) || http.statusCode == 207 else {
            throw RemoteError.protocolError("Listing failed with status \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        let parser = WebDAVListParser(basePath: path)
        parser.parse(data)
        return parser.items
    }

    func download(path: String, to localURL: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let request = try request("GET", path: path)
        let (temporary, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw RemoteError.protocolError("Download failed with status \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        if FileManager.default.fileExists(atPath: localURL.path) {
            try FileManager.default.removeItem(at: localURL)
        }
        try FileManager.default.moveItem(at: temporary, to: localURL)
        progress(1)
    }

    func upload(localURL: URL, to path: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        var request = try request("PUT", path: path)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, response) = try await session.upload(for: request, fromFile: localURL)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw RemoteError.protocolError("Upload failed with status \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        progress(1)
    }

    func createDirectory(path: String) async throws {
        let request = try request("MKCOL", path: path)
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw RemoteError.protocolError("Could not create folder \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
    }

    func remove(path: String, isDirectory: Bool) async throws {
        let request = try request("DELETE", path: path)
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw RemoteError.protocolError("Could not delete \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
    }

    func move(from: String, to: String) async throws {
        var request = try request("MOVE", path: from)
        request.setValue(try url(for: to).absoluteString, forHTTPHeaderField: "Destination")
        request.setValue("T", forHTTPHeaderField: "Overwrite")
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw RemoteError.protocolError("Move failed with status \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
    }

    func rename(from: String, to: String) async throws {
        try await move(from: from, to: to)
    }
}

private final class WebDAVListParser: NSObject, XMLParserDelegate {
    private static let dateFormatterLock = NSLock()
    private static let modifiedDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter
    }()

    private(set) var items: [RemoteItem] = []
    private let basePath: String

    private var currentHref: String?
    private var currentIsDirectory = false
    private var currentSize: Int64 = 0
    private var currentModified: Date?
    private var inResponse = false
    private var inResourceType = false
    private var text = ""

    init(basePath: String) {
        self.basePath = basePath
    }

    func parse(_ data: Data) {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName.lowercased() {
        case "response":
            inResponse = true
            currentHref = nil
            currentIsDirectory = false
            currentSize = 0
            currentModified = nil
        case "resourcetype":
            inResourceType = true
        case "collection":
            currentIsDirectory = true
        default:
            break
        }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName.lowercased() {
        case "href": currentHref = value
        case "getcontentlength": currentSize = Int64(value) ?? 0
        case "getlastmodified":
            currentModified = Self.dateFormatterLock.withLock {
                Self.modifiedDateFormatter.date(from: value)
            }
        case "resourcetype": inResourceType = false
        case "response":
            inResponse = false
            appendItem()
        default: break
        }
        text = ""
    }

    private func appendItem() {
        guard let href = currentHref, var components = URLComponents(string: href) else { return }
        var path = components.percentEncodedPath
        if path.isEmpty { path = "/" }
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let base = basePath.count > 1 && basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        guard path != base, path != "/" || base != "/" else { return }
        let name = (path as NSString).lastPathComponent.removingPercentEncoding ?? (path as NSString).lastPathComponent
        if name.isEmpty { return }
        let itemPath = path.removingPercentEncoding ?? path
        items.append(RemoteItem(name: name,
                                path: itemPath,
                                isDirectory: currentIsDirectory,
                                size: currentIsDirectory ? 0 : currentSize,
                                modified: currentModified))
        components.query = nil
    }
}
