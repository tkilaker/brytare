import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Answers one JSON request per connection on a local Unix socket.
///
/// There is no network code in the app. The socket sits in a folder only this user can open, and every
/// caller's user is checked as well. The caller sends one line and gets one line back.
final class SocketServer {
    typealias Handler = (Request, @escaping (Data) -> Void) -> Void

    enum StartError: Error { case pathTooLong, alreadyRunning, system(String, Int32) }

    private let path: String
    private let handler: Handler
    private let work = DispatchQueue(label: "hem.connections", attributes: .concurrent)
    private var listener: Int32 = -1
    static let maxRequest = 4096

    init(path: String, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    func start() throws {
        signal(SIGPIPE, SIG_IGN)   // a caller that hangs up must not end the app
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard chmod(folder, 0o700) == 0 else { throw StartError.system("chmod", errno) }

        if let probe = try? Self.open(path, connect), probe >= 0 {
            close(probe)
            throw StartError.alreadyRunning
        }
        unlink(path)

        // The folder is already closed to others, so nobody can get in between bind and chmod.
        listener = try Self.open(path, bind)
        guard chmod(path, 0o600) == 0, listen(listener, 16) == 0 else {
            throw StartError.system("listen", errno)
        }
        let thread = Thread { [self] in acceptLoop() }
        thread.name = "hem.accept"
        thread.start()
    }

    private static func open(_ path: String,
                             _ call: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw StartError.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }

        let fd = socket(AF_UNIX, streamType, 0)
        guard fd >= 0 else { throw StartError.system("socket", errno) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                call(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            close(fd)
            throw StartError.system("open", code)
        }
        return fd
    }

    private func acceptLoop() {
        while true {
            let client = accept(listener, nil, nil)
            if client < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                usleep(200_000)   // for example out of file descriptors: wait instead of spinning
                continue
            }
            guard peerUser(client) == getuid() else { close(client); continue }
            work.async { [self] in serve(client) }
        }
    }

    private func serve(_ client: Int32) {
        var limit = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))

        guard let line = readLine(client), let request = try? JSONDecoder().decode(Request.self, from: line) else {
            finish(client, Wire.encode(Failure(error: "bad-request", message: "expected one line of JSON")))
            return
        }
        handler(request) { [self] answer in work.async { self.finish(client, answer) } }
    }

    private func readLine(_ fd: Int32) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while data.count <= Self.maxRequest {
            let n = read(fd, &buffer, buffer.count)
            guard n > 0 else { return nil }
            data.append(contentsOf: buffer[0..<n])
            if let end = data.firstIndex(of: 10) { return data[..<end] }
        }
        return nil
    }

    private func finish(_ fd: Int32, _ answer: Data) {
        let bytes = [UInt8](answer) + [10]
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if n <= 0 { break }
            sent += n
        }
        close(fd)
    }
}

#if canImport(Darwin)
private let streamType = SOCK_STREAM
private func peerUser(_ fd: Int32) -> uid_t? {
    var user = uid_t(), group = gid_t()
    return getpeereid(fd, &user, &group) == 0 ? user : nil
}
#else   // only for the tests on Linux
private let streamType = Int32(SOCK_STREAM.rawValue)
private func peerUser(_ fd: Int32) -> uid_t? {
    var who = [UInt32](repeating: .max, count: 3)   // pid, uid, gid
    var size = socklen_t(12)
    return getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &who, &size) == 0 ? who[1] : nil
}
#endif
