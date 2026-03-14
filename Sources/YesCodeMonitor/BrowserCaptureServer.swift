import Foundation
import Network

struct BrowserCapturePayload: Decodable {
    let authorization: String
    let source: String?
    let requestURL: String?
    let capturedAt: String?
}

final class BrowserCaptureServer: @unchecked Sendable {
    private let port: UInt16
    private let onAuthorizationCaptured: @MainActor (BrowserCapturePayload) -> Void
    private let onStatusChanged: @MainActor (String) -> Void
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "cloud.yescode.monitor.browser-capture")

    init(
        port: UInt16 = 43827,
        onAuthorizationCaptured: @escaping @MainActor (BrowserCapturePayload) -> Void,
        onStatusChanged: @escaping @MainActor (String) -> Void
    ) {
        self.port = port
        self.onAuthorizationCaptured = onAuthorizationCaptured
        self.onStatusChanged = onStatusChanged
    }

    func start() {
        guard listener == nil else { return }

        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)
            self.listener = listener

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self.onStatusChanged("浏览器扩展桥接已启动：http://127.0.0.1:\(self.port)")
                    case .failed(let error):
                        self.onStatusChanged("浏览器扩展桥接启动失败：\(error.localizedDescription)")
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }

            listener.start(queue: queue)
        } catch {
            Task { @MainActor in
                onStatusChanged("浏览器扩展桥接启动失败：\(error.localizedDescription)")
            }
        }
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, buffer: Data())
    }

    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }

            if let error {
                connection.cancel()
                Task { @MainActor in
                    self.onStatusChanged("浏览器扩展桥接接收失败：\(error.localizedDescription)")
                }
                return
            }

            var nextBuffer = buffer
            if let data {
                nextBuffer.append(data)
            }

            if let request = HTTPRequest(data: nextBuffer) {
                self.respond(to: request, over: connection)
                return
            }

            if isComplete {
                self.sendHTTPResponse(
                    statusLine: "HTTP/1.1 400 Bad Request",
                    body: #"{"ok":false,"error":"invalid request"}"#,
                    over: connection
                )
                return
            }

            self.receiveRequest(on: connection, buffer: nextBuffer)
        }
    }

    private func respond(to request: HTTPRequest, over connection: NWConnection) {
        guard request.method == "POST", request.path == "/capture" else {
            sendHTTPResponse(
                statusLine: "HTTP/1.1 404 Not Found",
                body: #"{"ok":false,"error":"not found"}"#,
                over: connection
            )
            return
        }

        do {
            let payload = try JSONDecoder().decode(BrowserCapturePayload.self, from: request.body)
            Task { @MainActor in
                self.onAuthorizationCaptured(payload)
            }
            sendHTTPResponse(
                statusLine: "HTTP/1.1 200 OK",
                body: #"{"ok":true}"#,
                over: connection
            )
        } catch {
            sendHTTPResponse(
                statusLine: "HTTP/1.1 400 Bad Request",
                body: #"{"ok":false,"error":"invalid json"}"#,
                over: connection
            )
        }
    }

    private func sendHTTPResponse(statusLine: String, body: String, over connection: NWConnection) {
        let response = """
        \(statusLine)\r
        Content-Type: application/json\r
        Access-Control-Allow-Origin: *\r
        Access-Control-Allow-Headers: content-type\r
        Content-Length: \(body.utf8.count)\r
        Connection: close\r
        \r
        \(body)
        """

        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

private struct HTTPRequest {
    let method: String
    let path: String
    let body: Data

    init?(data: Data) {
        guard let separatorRange = data.range(of: Data("\r\n\r\n".utf8)) else {
            return nil
        }

        let headerData = data[..<separatorRange.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return nil
        }

        let headerLines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = headerLines.first else {
            return nil
        }

        let requestParts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard requestParts.count >= 2 else {
            return nil
        }

        var contentLength = 0
        for line in headerLines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, parts[0].lowercased() == "content-length" {
                contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }

        let bodyStartIndex = separatorRange.upperBound
        let body = data[bodyStartIndex...]
        guard body.count >= contentLength else {
            return nil
        }

        self.method = String(requestParts[0])
        self.path = String(requestParts[1])
        self.body = body.prefix(contentLength)
    }
}
