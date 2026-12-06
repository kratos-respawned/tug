import Foundation

// The Docker Engine API, as small as Tug needs it.
nonisolated struct Docker: Sendable {
    struct Response: Sendable {
        var head: ResponseHead
        var body: AsyncThrowingStream<[UInt8], any Error>
    }

    func get<Value: Decodable>(_ type: Value.Type, _ path: String, route: DockerRoute = .quiet) async throws -> Value {
        let data = try await data(.get, path, route: route)
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            throw WireError.malformed("\(path.split(separator: "?").first ?? ""): \(error)")
        }
    }

    // Actions go through Docker's own socket, like the docker command, so the VM stays up while they run.
    func send(_ method: Method, _ path: String, body: Data? = nil) async throws {
        _ = try await data(method, path, body: body, route: .active)
    }

    func data(_ method: Method, _ path: String, body: Data? = nil, route: DockerRoute) async throws -> Data {
        let response = try await open(method, path, body: body, route: route)
        var data = Data()
        for try await piece in response.body { data.append(contentsOf: piece) }
        return data
    }

    func open(_ method: Method, _ path: String, body: Data? = nil, route: DockerRoute) async throws -> Response {
        let parts = DockerExchange.run(request(method, path, body: body), on: route)
        let (body, bodyInput) = AsyncThrowingStream<[UInt8], any Error>.makeStream()
        let head: ResponseHead = try await withCheckedThrowingContinuation { headWaiter in
            let reading = Task {
                var waiter: CheckedContinuation<ResponseHead, any Error>? = headWaiter
                do {
                    for try await part in parts {
                        switch part {
                        case .head(let head):
                            waiter?.resume(returning: head)
                            waiter = nil
                        case .body(let bytes):
                            bodyInput.yield(bytes)
                        case .end:
                            break
                        }
                    }
                    waiter?.resume(throwing: WireError.closedEarly)
                    bodyInput.finish()
                } catch {
                    waiter?.resume(throwing: error)
                    bodyInput.finish(throwing: error)
                }
            }
            bodyInput.onTermination = { _ in reading.cancel() }
        }
        guard (200..<300).contains(head.status) else {
            var text = Data()
            for try await piece in body where text.count < 64 << 10 { text.append(contentsOf: piece) }
            throw DockerError(status: head.status, body: text)
        }
        return Response(head: head, body: body)
    }

    // Newline separated JSON, as /events, pulls and stats send it.
    func lines(_ method: Method = .get, _ path: String, route: DockerRoute) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let reading = Task {
                do {
                    var pending = Data()
                    for try await piece in try await open(method, path, route: route).body {
                        pending.append(contentsOf: piece)
                        while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                            let line = pending[pending.startIndex..<newline]
                            if !line.isEmpty { continuation.yield(Data(line)) }
                            pending = Data(pending[(newline + 1)...])
                        }
                    }
                    if !pending.isEmpty { continuation.yield(pending) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reading.cancel() }
        }
    }

    enum Method: String, Sendable {
        case get = "GET", post = "POST", delete = "DELETE", head = "HEAD"
    }

    private func request(_ method: Method, _ path: String, body: Data?) -> Data {
        var head = "\(method.rawValue) \(path) HTTP/1.1\r\nHost: docker\r\nUser-Agent: Tug\r\nConnection: close\r\n"
        if let body { head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n" }
        return Data((head + "\r\n").utf8) + (body ?? Data())
    }
}

nonisolated struct DockerError: Error, CustomStringConvertible {
    let status: Int
    let message: String

    init(status: Int, body: Data) {
        self.status = status
        let reply = try? JSONDecoder().decode([String: String].self, from: body)
        message = reply?["message"] ?? String(decoding: body.prefix(400), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var description: String { message.isEmpty ? "The engine answered \(status)." : message.prefix(1).uppercased() + message.dropFirst() }
}

nonisolated extension String {
    var urlQueryValue: String { addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? self }
}
