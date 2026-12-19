import Darwin
import Foundation

public enum AgentSocketError: Error, CustomStringConvertible {
    case alreadyServing(String)
    case pathTooLong(String)
    case system(String)

    public var description: String {
        switch self {
        case .alreadyServing(let path):
            return "Another Tinkerway window is already serving agents at \(path)."
        case .pathTooLong(let path):
            return "The agent socket path is too long: \(path)"
        case .system(let call):
            return "\(call) failed: \(String(cString: strerror(errno)))"
        }
    }
}

/// Local MCP server transport: newline-delimited JSON-RPC over a Unix domain
/// socket that only the current user can open. Agents reach it through
/// `AgentBridge`, which the agent launches as a stdio MCP server.
///
/// Mutable state is only touched on `queue`.
public final class AgentSocketServer: @unchecked Sendable {
    /// Must call `reply` exactly once per line, with nil when there is nothing to send.
    public typealias LineHandler = @Sendable (
        _ connection: Int, _ line: Data, _ reply: @escaping @Sendable (Data?) -> Void
    ) -> Void
    public typealias CloseHandler = @Sendable (_ connection: Int) -> Void

    /// A connection that sends this much without a newline is closed.
    static let maxLineBytes = 1 << 20

    public let socketURL: URL
    private let onLine: LineHandler
    private let onClose: CloseHandler
    private let queue = DispatchQueue(label: "ai.tinkerway.agent-socket")
    private var acceptSource: DispatchSourceRead?
    private var clients: [Int: Client] = [:]
    private var nextConnection = 1

    private final class Client {
        let fd: Int32
        let source: DispatchSourceRead
        var buffer: [UInt8] = []
        /// Lines handed to `onLine` that have not replied yet.
        var pending = 0
        /// The peer closed its side; reading is suspended until replies drain.
        var finished = false

        init(fd: Int32, source: DispatchSourceRead) {
            self.fd = fd
            self.source = source
        }
    }

    public init(socketURL: URL, onLine: @escaping LineHandler, onClose: @escaping CloseHandler) {
        self.socketURL = socketURL
        self.onLine = onLine
        self.onClose = onClose
    }

    public func start() throws {
        let path = socketURL.path
        if FileManager.default.fileExists(atPath: path) {
            if let live = UnixSocket.connect(path: path) {
                close(live)
                throw AgentSocketError.alreadyServing(path)
            }
            unlink(path)
        }
        try FileManager.default.createDirectory(at: socketURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        guard var address = UnixSocket.address(path) else { throw AgentSocketError.pathTooLong(path) }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AgentSocketError.system("socket") }
        // Create the socket file without group or other access.
        let oldMask = umask(0o077)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        umask(oldMask)
        guard bound == 0 else {
            let error = AgentSocketError.system("bind")
            close(fd)
            throw error
        }
        guard chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            let error = AgentSocketError.system("listen")
            close(fd)
            unlink(path)
            throw error
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptClients(listenFD: fd) }
        source.setCancelHandler { close(fd) }
        queue.sync { acceptSource = source }
        source.resume()
    }

    public func stop() {
        queue.sync {
            acceptSource?.cancel()
            acceptSource = nil
            for id in Array(clients.keys) { closeClient(id) }
        }
        unlink(socketURL.path)
    }

    private func acceptClients(listenFD: Int32) {
        while true {
            let fd = accept(listenFD, nil, nil)
            guard fd >= 0 else { return }
            // Accepted sockets inherit O_NONBLOCK on macOS; reads only run when
            // data is waiting, and writes should block until sent.
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
            UnixSocket.disableSigPipe(fd)

            let id = nextConnection
            nextConnection += 1
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.readClient(id) }
            source.setCancelHandler { close(fd) }
            clients[id] = Client(fd: fd, source: source)
            source.resume()
        }
    }

    private func readClient(_ id: Int) {
        guard let client = clients[id] else { return }
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        let count = read(client.fd, &chunk, chunk.count)
        guard count > 0 else {
            // A client may send a request and close its side at once, so
            // answer what is in flight before closing.
            if client.pending == 0 {
                closeClient(id)
            } else {
                client.finished = true
                client.source.suspend()
            }
            return
        }
        client.buffer.append(contentsOf: chunk[0..<count])

        while let newline = client.buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = Data(client.buffer[..<newline])
            client.buffer.removeSubrange(...newline)
            guard line.contains(where: { $0 != 0x20 && $0 != 0x0D && $0 != 0x09 }) else { continue }
            client.pending += 1
            onLine(id, line) { [weak self] response in
                guard let self else { return }
                self.queue.async { self.finishLine(response, for: id) }
            }
        }
        if client.buffer.count > Self.maxLineBytes {
            closeClient(id)
        }
    }

    private func finishLine(_ response: Data?, for id: Int) {
        guard let client = clients[id] else { return }
        client.pending -= 1
        if var line = response {
            line.append(UInt8(ascii: "\n"))
            guard UnixSocket.writeAll(client.fd, line) else {
                closeClient(id)
                return
            }
        }
        if client.finished && client.pending == 0 {
            closeClient(id)
        }
    }

    private func closeClient(_ id: Int) {
        guard let client = clients.removeValue(forKey: id) else { return }
        if client.finished { client.source.resume() }
        client.source.cancel()
        onClose(id)
    }
}

/// The `--mcp` mode of the app binary: a stdio MCP server for agents that
/// relays every byte to the running app's socket and back. It holds no key and
/// reads no vault files itself.
public enum AgentBridge {
    /// Relays until either side closes. Returns the process exit code.
    /// `launchApp` starts Tinkerway when it is not running yet.
    public static func run(socketURL: URL, launchApp: (() -> Void)? = nil) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        var connected = UnixSocket.connect(path: socketURL.path)
        if connected == nil, let launchApp {
            launchApp()
            for _ in 0..<60 where connected == nil {
                usleep(250_000)
                connected = UnixSocket.connect(path: socketURL.path)
            }
        }
        guard let fd = connected else {
            FileHandle.standardError.write(Data("""
                Tinkerway is not running, so there is nothing to share yet. \
                Open Tinkerway (it stays in the menu bar), then reconnect this agent.
                (Looked for \(socketURL.path))

                """.utf8))
            return 1
        }
        Thread.detachNewThread {
            pump(from: fd, to: STDOUT_FILENO)
            exit(0)
        }
        pump(from: STDIN_FILENO, to: fd)
        // The agent closed stdin: let the app finish, then the reader exits.
        shutdown(fd, SHUT_WR)
        while true { sleep(60) }
    }

    private static func pump(from source: Int32, to destination: Int32) {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(source, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0, UnixSocket.writeAll(destination, Data(buffer[0..<count])) else { return }
        }
    }
}

enum UnixSocket {
    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return address
    }

    /// A connected socket, or nil when nothing listens at `path`.
    static func connect(path: String) -> Int32? {
        guard var address = address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(fd)
            return nil
        }
        disableSigPipe(fd)
        return fd
    }

    static func disableSigPipe(_ fd: Int32) {
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard var pointer = raw.baseAddress else { return true }
            var remaining = raw.count
            while remaining > 0 {
                let written = write(fd, pointer, remaining)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { return false }
                pointer += written
                remaining -= written
            }
            return true
        }
    }
}
