import Foundation

struct HelperClientError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Text protocol client for local.dannyfantom.helper over a Unix socket.
enum HelperClient {
    static var socketPath: String {
        if let env = ProcessInfo.processInfo.environment["DANNYFANTOM_HELPER_SOCKET"], !env.isEmpty {
            return env
        }
        return "/var/run/local.dannyfantom.sock"
    }

    static func send(_ command: String) throws -> String {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw HelperClientError(message: "socket: \(lastErrorString())")
        }
        defer { close(fd) }

        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            throw HelperClientError(message: "Helper socket path is too long")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: pathBytes + [0])
        }
        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, addrLen) }
        }
        guard rc == 0 else {
            throw HelperClientError(message: "Helper is not running (\(lastErrorString()))")
        }

        let payload = Array((command + "\n").utf8)
        var written = 0
        while written < payload.count {
            let n = payload.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return write(fd, base.advanced(by: written), payload.count - written)
            }
            if n > 0 {
                written += n
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                throw HelperClientError(message: "Helper write failed: \(lastErrorString())")
            }
        }

        var response: [UInt8] = []
        let bufferSize = 512
        var buf = [UInt8](repeating: 0, count: bufferSize)
        while response.count < 4096 {
            let n = buf.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return read(fd, base, bufferSize)
            }
            if n > 0 {
                response.append(contentsOf: buf[0..<n])
                if response.contains(10) { break }
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
        guard !response.isEmpty, let text = String(bytes: response, encoding: .utf8) else {
            throw HelperClientError(message: "No response from helper")
        }
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        if line.hasPrefix("OK") {
            return line
        }
        if line.hasPrefix("ERR ") {
            throw HelperClientError(message: String(line.dropFirst(4)))
        }
        throw HelperClientError(message: "Unexpected helper reply: \(line)")
    }

    private static func lastErrorString() -> String {
        String(cString: strerror(errno))
    }

    static func isAvailable() -> Bool {
        guard let reply = try? send("PING") else { return false }
        return reply.hasPrefix("OK")
    }

    static func version() -> String? {
        guard let reply = try? send("VERSION") else { return nil }
        return reply.replacingOccurrences(of: "OK ", with: "")
    }

    @discardableResult
    static func setFan(_ index: Int, rpm: Double) throws -> Double {
        let reply = try send(String(format: "SETFAN %d %.2f", index, rpm))
        let parts = reply.split(separator: " ")
        if parts.count >= 2, let value = Double(parts[1]) {
            return value
        }
        return rpm
    }

    static func autoFan(_ index: Int) throws {
        _ = try send("AUTOFAN \(index)")
    }

    static func detach() {
        _ = try? send("DETACH")
    }
}
