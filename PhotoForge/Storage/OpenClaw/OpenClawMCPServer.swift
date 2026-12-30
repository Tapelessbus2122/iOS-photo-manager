import Foundation
import Network

struct OpenClawHTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    func header(_ name: String) -> String? {
        let lower = name.lowercased()
        return headers.first(where: { $0.key.lowercased() == lower })?.value
    }
}

struct OpenClawHTTPResponse: Sendable {
    let statusCode: Int
    let reasonPhrase: String
    let headers: [String: String]
    let body: Data

    func serialize() -> Data {
        var allHeaders = headers
        allHeaders["Content-Length"] = String(body.count)
        allHeaders["Connection"] = "close"
        var head = "HTTP/1.1 \(statusCode) \(reasonPhrase)\r\n"
        for (k, v) in allHeaders.sorted(by: { $0.key < $1.key }) {
            head += "\(k): \(v)\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    static func json(_ status: Int, reason: String, object: OpenClawJSONValue, sessionID: String? = nil) -> OpenClawHTTPResponse {
        var headers = ["Content-Type": "application/json; charset=utf-8"]
        if let sessionID, !sessionID.isEmpty {
            headers["Mcp-Session-Id"] = sessionID
        }
        let data = Data(object.jsonString(pretty: false).utf8)
        return OpenClawHTTPResponse(statusCode: status, reasonPhrase: reason, headers: headers, body: data)
    }

    static func empty(_ status: Int, reason: String, sessionID: String? = nil) -> OpenClawHTTPResponse {
        var headers: [String: String] = [:]
        if let sessionID, !sessionID.isEmpty {
            headers["Mcp-Session-Id"] = sessionID
        }
        return OpenClawHTTPResponse(statusCode: status, reasonPhrase: reason, headers: headers, body: Data())
    }
}

/// Optional on-device Streamable HTTP MCP server (`POST /mcp`, `GET /health`, `DELETE /mcp`)
/// protected by constant-time Bearer token auth and backed by the unified OpenClawToolRegistry.
final class OpenClawMCPServer: @unchecked Sendable {
    typealias ToolCallHandler = @Sendable (String, [String: OpenClawJSONValue]) async -> OpenClawMCPToolResult
    typealias ToolListHandler = @Sendable () async -> [OpenClawJSONValue]
    typealias StateHandler = @Sendable (Bool, UInt16?, String?) -> Void

    static let maxRequestBytes = 4 * 1024 * 1024
    static let protocolVersion = "2025-03-26"

    private let queue = DispatchQueue(label: "com.tapelessbus.photoforge.openclaw-mcp")
    private let lock = NSLock()
    private var listener: NWListener?
    private var activeSessions: Set<String> = []
    private var bearerTokenProvider: @Sendable () -> String
    private var toolListHandler: ToolListHandler
    private var toolCallHandler: ToolCallHandler
    private var stateHandler: StateHandler?

    init(
        bearerTokenProvider: @escaping @Sendable () -> String,
        toolListHandler: @escaping ToolListHandler,
        toolCallHandler: @escaping ToolCallHandler,
        stateHandler: StateHandler? = nil
    ) {
        self.bearerTokenProvider = bearerTokenProvider
        self.toolListHandler = toolListHandler
        self.toolCallHandler = toolCallHandler
        self.stateHandler = stateHandler
    }

    func start(port: UInt16) {
        stop()
        do {
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                stateHandler?(false, nil, "Invalid MCP port \(port)")
                return
            }
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let nwListener = try NWListener(using: params, on: nwPort)
            nwListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.stateHandler?(true, nwListener.port?.rawValue ?? port, nil)
                case .failed(let error):
                    self.stateHandler?(false, nil, error.localizedDescription)
                    self.lock.lock()
                    if self.listener === nwListener {
                        self.listener = nil
                    }
                    self.lock.unlock()
                case .cancelled:
                    self.stateHandler?(false, nil, nil)
                default:
                    break
                }
            }
            nwListener.newConnectionHandler = { [weak self] conn in
                self?.accept(conn)
            }
            lock.lock()
            self.listener = nwListener
            lock.unlock()
            nwListener.start(queue: queue)
        } catch {
            stateHandler?(false, nil, error.localizedDescription)
        }
    }

    func stop() {
        lock.lock()
        let current = listener
        listener = nil
        activeSessions.removeAll()
        lock.unlock()
        current?.cancel()
        if current != nil {
            stateHandler?(false, nil, nil)
        }
    }

    static func localReachableIPv4Addresses() -> [LocalNetworkInterfaceInfo] {
        LocalIPAddressResolver.allIPv4Interfaces().filter { info in
            info.interfaceName.hasPrefix("en")
                || info.interfaceName.hasPrefix("bridge")
                || info.interfaceName.hasPrefix("utun")
        }
    }

    // MARK: - HTTP Handling (Directly Testable)

    func handleHTTPRequest(_ request: OpenClawHTTPRequest) async -> OpenClawHTTPResponse {
        let normalizedPath = request.path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? request.path

        if request.method == "GET" && normalizedPath == "/health" {
            return .json(200, reason: "OK", object: .object([
                "ok": .bool(true),
                "app": .string("PhotoForge"),
                "protocol": .string("mcp-streamable-http")
            ]))
        }

        guard normalizedPath == "/mcp" || normalizedPath == "/mcp/" else {
            return .json(404, reason: "Not Found", object: .object([
                "error": .string("Not found. Use POST /mcp or GET /health.")
            ]))
        }

        // Authenticate every /mcp request with constant-time Bearer token check
        let expected = bearerTokenProvider()
        guard let provided = extractBearerToken(from: request.header("Authorization")),
              !expected.isEmpty,
              constantTimeEquals(provided, expected) else {
            return .json(401, reason: "Unauthorized", object: .object([
                "error": .string("Missing or invalid Bearer token.")
            ]))
        }

        if request.method == "DELETE" {
            if let sid = request.header("Mcp-Session-Id") {
                lock.lock()
                activeSessions.remove(sid)
                lock.unlock()
            }
            return .empty(204, reason: "No Content")
        }

        guard request.method == "POST" else {
            return .json(405, reason: "Method Not Allowed", object: .object([
                "error": .string("Use POST /mcp for JSON-RPC requests.")
            ]))
        }

        guard let message = OpenClawJSONValue.parse(request.body) else {
            return .json(400, reason: "Bad Request", object: jsonRPCError(id: .null, code: -32700, message: "Invalid JSON payload."))
        }

        let incomingSessionID = request.header("Mcp-Session-Id")
        if let response = await handleJSONRPC(message, sessionID: incomingSessionID) {
            return response
        }
        return .empty(202, reason: "Accepted", sessionID: incomingSessionID)
    }

    func handleJSONRPC(_ payload: OpenClawJSONValue, sessionID: String?) async -> OpenClawHTTPResponse? {
        guard let method = payload["method"]?.stringValue else {
            let id = payload["id"] ?? .null
            return .json(400, reason: "Bad Request", object: jsonRPCError(id: id, code: -32600, message: "Invalid JSON-RPC request."))
        }
        let id = payload["id"]
        let params = payload["params"]

        switch method {
        case "initialize":
            let newSessionID = UUID().uuidString
            lock.lock()
            activeSessions.insert(newSessionID)
            lock.unlock()
            let requestedVersion = params?["protocolVersion"]?.stringValue ?? Self.protocolVersion
            let result: OpenClawJSONValue = .object([
                "protocolVersion": .string(requestedVersion),
                "capabilities": .object([
                    "tools": .object(["listChanged": .bool(true)])
                ]),
                "serverInfo": .object([
                    "name": .string("PhotoForge"),
                    "version": .string(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0")
                ])
            ])
            return .json(200, reason: "OK", object: jsonRPCResult(id: id ?? .null, result: result), sessionID: newSessionID)

        case "notifications/initialized", "notifications/cancelled":
            return nil

        case "ping":
            guard let id else { return nil }
            return .json(200, reason: "OK", object: jsonRPCResult(id: id, result: .object([:])), sessionID: sessionID)

        case "tools/list":
            guard let id else { return nil }
            let tools = await toolListHandler()
            return .json(
                200,
                reason: "OK",
                object: jsonRPCResult(id: id, result: .object(["tools": .array(tools)])),
                sessionID: sessionID
            )

        case "tools/call":
            guard let id else { return nil }
            guard let name = params?["name"]?.stringValue, !name.isEmpty else {
                return .json(
                    200,
                    reason: "OK",
                    object: jsonRPCError(id: id, code: -32602, message: "Missing tool name."),
                    sessionID: sessionID
                )
            }
            let args = params?["arguments"]?.objectValue ?? [:]
            let result = await toolCallHandler(name, args)
            return .json(
                200,
                reason: "OK",
                object: jsonRPCResult(id: id, result: result.jsonValue),
                sessionID: sessionID
            )

        default:
            guard let id else { return nil }
            return .json(
                200,
                reason: "OK",
                object: jsonRPCError(id: id, code: -32601, message: "Method not found: \(method)"),
                sessionID: sessionID
            )
        }
    }

    // MARK: - HTTP/1.1 Connection Handling

    private static let headerSeparator = Data("\r\n\r\n".utf8)

    private struct ParsedHTTPHeader {
        let method: String
        let path: String
        let headers: [String: String]
        let contentLength: Int
        let isChunked: Bool
        let bodyStartOffset: Int
    }

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveHTTP(on: conn, buffer: Data(), parsedHeader: nil)
    }

    private func receiveHTTP(on conn: NWConnection, buffer: Data, parsedHeader: ParsedHTTPHeader?) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                conn.cancel()
                return
            }
            var accumulated = buffer
            if let data {
                accumulated.append(data)
            }
            if accumulated.count > Self.maxRequestBytes {
                let resp = OpenClawHTTPResponse.json(413, reason: "Payload Too Large", object: .object(["error": .string("Request too large.")]))
                self.sendAndClose(resp, on: conn)
                return
            }

            var header = parsedHeader
            if header == nil, let headerEndRange = accumulated.range(of: Self.headerSeparator) {
                header = Self.parseHTTPHeader(from: accumulated, headerEndRange: headerEndRange)
            }

            if let header {
                let bodyStart = accumulated.index(accumulated.startIndex, offsetBy: header.bodyStartOffset)
                if header.isChunked {
                    if let decoded = Self.decodeChunkedBody(Data(accumulated[bodyStart...])) {
                        let request = OpenClawHTTPRequest(
                            method: header.method,
                            path: header.path,
                            headers: header.headers,
                            body: decoded
                        )
                        Task {
                            let response = await self.handleHTTPRequest(request)
                            self.sendAndClose(response, on: conn)
                        }
                        return
                    }
                } else {
                    let bodyLength = accumulated.count - header.bodyStartOffset
                    if bodyLength >= header.contentLength {
                        let bodyEnd = accumulated.index(bodyStart, offsetBy: max(0, header.contentLength))
                        let request = OpenClawHTTPRequest(
                            method: header.method,
                            path: header.path,
                            headers: header.headers,
                            body: Data(accumulated[bodyStart..<bodyEnd])
                        )
                        Task {
                            let response = await self.handleHTTPRequest(request)
                            self.sendAndClose(response, on: conn)
                        }
                        return
                    }
                }
            }

            if error != nil || isComplete {
                let resp = OpenClawHTTPResponse.json(400, reason: "Bad Request", object: .object(["error": .string("Malformed HTTP request.")]))
                self.sendAndClose(resp, on: conn)
                return
            }
            self.receiveHTTP(on: conn, buffer: accumulated, parsedHeader: header)
        }
    }

    private static func parseHTTPHeader(from data: Data, headerEndRange: Range<Data.Index>) -> ParsedHTTPHeader? {
        let headerData = data[..<headerEndRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            return nil
        }
        let lines = headerText.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else { return nil }
        let method = parts[0].uppercased()
        let path = String(parts[1])

        var headers: [String: String] = [:]
        headers.reserveCapacity(lines.count)
        var contentLength = 0
        var isChunked = false
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = val
            if key.caseInsensitiveCompare("Content-Length") == .orderedSame, let parsedLen = Int(val) {
                contentLength = max(0, parsedLen)
            } else if key.caseInsensitiveCompare("Transfer-Encoding") == .orderedSame,
                      val.localizedCaseInsensitiveContains("chunked") {
                isChunked = true
            }
        }
        let bodyStartOffset = data.distance(from: data.startIndex, to: headerEndRange.upperBound)
        return ParsedHTTPHeader(
            method: method,
            path: path,
            headers: headers,
            contentLength: contentLength,
            isChunked: isChunked,
            bodyStartOffset: bodyStartOffset
        )
    }

    private func sendAndClose(_ response: OpenClawHTTPResponse, on conn: NWConnection) {
        let serialized = response.serialize()
        conn.send(content: serialized, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    static func parseHTTPRequest(from data: Data) -> OpenClawHTTPRequest? {
        guard let headerEndRange = data.range(of: headerSeparator) else {
            return nil
        }
        let headerData = data[..<headerEndRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            return nil
        }
        let lines = headerText.split(separator: "\r\n", omittingEmptySubsequences: false).map(String.init)
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else { return nil }
        let method = parts[0].uppercased()
        let path = parts[1]

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        let bodyStart = headerEndRange.upperBound
        let rawBody = data[bodyStart...]

        if let transferEncoding = headers.first(where: { $0.key.lowercased() == "transfer-encoding" })?.value.lowercased(),
           transferEncoding.contains("chunked") {
            guard let decoded = decodeChunkedBody(Data(rawBody)) else {
                return nil
            }
            return OpenClawHTTPRequest(method: method, path: path, headers: headers, body: decoded)
        }

        let contentLength = headers
            .first(where: { $0.key.lowercased() == "content-length" })
            .flatMap { Int($0.value) } ?? 0
        guard contentLength >= 0, contentLength <= maxRequestBytes else {
            return nil
        }
        guard rawBody.count >= contentLength else {
            return nil
        }
        let body = Data(rawBody.prefix(contentLength))
        return OpenClawHTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private static func decodeChunkedBody(_ data: Data) -> Data? {
        var result = Data()
        var index = data.startIndex
        let crlf = Data("\r\n".utf8)
        while index < data.endIndex {
            guard let lineEnd = data.range(of: crlf, in: index..<data.endIndex) else {
                return nil
            }
            guard let sizeLine = String(data: data[index..<lineEnd.lowerBound], encoding: .utf8) else {
                return nil
            }
            let hexPart = sizeLine.split(separator: ";", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let chunkSize = Int(hexPart, radix: 16), chunkSize >= 0 else {
                return nil
            }
            index = lineEnd.upperBound
            if chunkSize == 0 {
                return result
            }
            guard data.distance(from: index, to: data.endIndex) >= chunkSize + 2 else {
                return nil
            }
            let chunkEnd = data.index(index, offsetBy: chunkSize)
            result.append(data[index..<chunkEnd])
            if result.count > maxRequestBytes {
                return nil
            }
            index = data.index(chunkEnd, offsetBy: 2)
        }
        return nil
    }

    private func jsonRPCResult(id: OpenClawJSONValue, result: OpenClawJSONValue) -> OpenClawJSONValue {
        .object([
            "jsonrpc": .string("2.0"),
            "id": id,
            "result": result
        ])
    }

    private func jsonRPCError(id: OpenClawJSONValue, code: Int, message: String) -> OpenClawJSONValue {
        .object([
            "jsonrpc": .string("2.0"),
            "id": id,
            "error": .object([
                "code": .int(Int64(code)),
                "message": .string(message)
            ])
        ])
    }

    private func extractBearerToken(from headerValue: String?) -> String? {
        guard let headerValue else { return nil }
        let parts = headerValue.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return nil }
        return parts[1].trimmingCharacters(in: .whitespaces)
    }

    private func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count {
            diff |= ab[i] ^ bb[i]
        }
        return diff == 0
    }
}
