import Foundation
import Logging

#if canImport(Network)
import Network

/// A TCP transport that advertises via Bonjour and exchanges newline-delimited JSON-RPC.
///
/// The transport has no authorization. Every process that reaches the listener can call every tool.
public final class TCPBonjourTransport: Transport, @unchecked Sendable {
    /// Base DNS-SD service type for MCP over TCP.
    public static let serviceType = "_mcp._tcp"

    /// Returns a server-specific service type derived from the server name,
    /// e.g. `"Post"` → `"_post-mcp._tcp"`.  This prevents Bonjour collisions
    /// between unrelated MCP servers on the same network.
    public static func serviceType(for serverName: String) -> String {
        "_\(serverName.lowercased())-mcp._tcp"
    }

    public let server: MCPServer
    public let logger = Logger(label: "com.cocoanetics.SwiftMCP.TCPBonjourTransport")

    /// Optional override for the advertised Bonjour service name.
    /// When nil, the transport uses `server.serverName`.
    public let serviceName: String?
    public let serviceType: String
    public let serviceDomain: String
    public let acceptLocalOnly: Bool
    public let preferIPv4: Bool

    /// The most bytes one line of input may hold (defaults to 4 MB).
    public var maxMessageSize: Int = 4 * 1024 * 1024
    public private(set) var port: UInt16?

    /// The queue that runs the listener and every connection.
    private let queue = DispatchQueue(label: "com.cocoanetics.SwiftMCP.TCPBonjourTransport")
    /// The listener, connections, and retry state of this transport.
    private let state = TransportState()
    /// The manager of this transport's sessions, created on first use.
    internal var sessionManager: SessionManager {
        sessionManagerLock.withLock {
            if let storedSessionManager {
                return storedSessionManager
            }
            let manager = makeSessionManager()
            storedSessionManager = manager
            return manager
        }
    }
    /// The session manager, once created, read and written only under ``sessionManagerLock``.
    private var storedSessionManager: SessionManager?
    /// The lock that guards ``storedSessionManager``.
    private let sessionManagerLock = NSLock()
    /// The test closure that runs under ``sessionManagerLock`` right before the transport creates its session manager, set before the transport is shared.
    internal var willBuildSessionManager: (@Sendable () -> Void)?

    /// Creates the manager of this transport's sessions.
    private func makeSessionManager() -> SessionManager {
        willBuildSessionManager?()
        return SessionManager(transport: self)
    }

    /// Maximum delay between retry attempts (in seconds).
    private static let maxRetryDelay: UInt64 = 60

    // MARK: - Transport State

    private actor TransportState {
        private(set) var isRunning: Bool = false
        private(set) var generation: UInt64 = 0
        private var listener: NWListener?
        private var connections: [UUID: NWConnection] = [:]
        private var runContinuation: CheckedContinuation<Void, Never>?
        private var retryTask: Task<Void, Never>?
        private(set) var retryAttempt: Int = 0

        func running() -> Bool {
            isRunning
        }

        /// Start a new listener generation.
        /// Returns the generation token for this listener.
        @discardableResult
        func start(listener: NWListener) -> UInt64 {
            generation += 1
            self.listener = listener
            isRunning = true
            retryAttempt = 0
            cancelRetryTask()
            return generation
        }

        /// Replace the current listener with a new one during retry recovery.
        /// Returns the new generation token, or nil if the transport is stopped.
        func replaceListener(_ newListener: NWListener, expectedGeneration: UInt64) -> UInt64? {
            guard isRunning, generation == expectedGeneration else {
                return nil
            }
            listener?.cancel()
            generation += 1
            self.listener = newListener
            return generation
        }

        func stop() {
            isRunning = false
            generation += 1  // invalidate any in-flight retry / state callbacks
            cancelRetryTask()
            retryAttempt = 0
            listener?.cancel()
            listener = nil
            for connection in connections.values {
                connection.cancel()
            }
            connections.removeAll()
            if let continuation = runContinuation {
                runContinuation = nil
                continuation.resume()
            }
        }

        func waitUntilStopped() async {
            guard isRunning else { return }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                runContinuation = continuation
            }
        }

        /// Called when the listener reaches `.ready`.
        /// Resets backoff, clears any pending retry, and returns the bound port (if available).
        func listenerReady(generation listenerGen: UInt64) -> UInt16? {
            guard listenerGen == generation, isRunning else { return nil }
            retryAttempt = 0
            cancelRetryTask()
            return listener?.port?.rawValue
        }

        /// Called when the listener fails with a retryable error.
        /// Increments the backoff attempt and returns the delay in seconds,
        /// or nil if the transport is stopped or the generation is stale.
        func listenerFailed(generation listenerGen: UInt64) -> UInt64? {
            guard listenerGen == generation, isRunning else { return nil }
            retryAttempt += 1
            let delay = min(UInt64(1) << UInt64(min(retryAttempt - 1, 5)), TCPBonjourTransport.maxRetryDelay)
            return delay
        }

        /// Store a retry task. Cancels any existing one first.
        func setRetryTask(_ task: Task<Void, Never>) {
            cancelRetryTask()
            retryTask = task
        }

        private func cancelRetryTask() {
            retryTask?.cancel()
            retryTask = nil
        }

        func addConnection(id: UUID, connection: NWConnection) {
            connections[id] = connection
        }

        func removeConnection(id: UUID) {
            connections.removeValue(forKey: id)
        }

        func connection(for id: UUID) -> NWConnection? {
            connections[id]
        }
    }

    // MARK: - Init

    public init(
        server: MCPServer,
        serviceName: String? = nil,
        serviceType: String? = nil,
        serviceDomain: String = "local.",
        port: UInt16? = nil,
        acceptLocalOnly: Bool = true,
        preferIPv4: Bool = true
    ) {
        self.server = server
        self.serviceName = serviceName
        // Default to a server-specific service type derived from the server name
        self.serviceType = serviceType ?? TCPBonjourTransport.serviceType(for: server.serverName)
        self.serviceDomain = serviceDomain
        self.port = port
        self.acceptLocalOnly = acceptLocalOnly
        self.preferIPv4 = preferIPv4
    }

    public convenience init(server: MCPServer) {
        self.init(
            server: server,
            serviceName: nil,
            serviceType: nil,
            serviceDomain: "local.",
            port: nil,
            acceptLocalOnly: true,
            preferIPv4: true
        )
    }

    // MARK: - Lifecycle

    public func start() async throws {
        if await state.running() {
            return
        }

        let listener = try createListener()
        let generation = await state.start(listener: listener)
        installStateHandler(on: listener, generation: generation)
        listener.start(queue: queue)
    }

    public func run() async throws {
        try await start()
        await state.waitUntilStopped()
    }

    public func stop() async throws {
        await state.stop()
    }

    /// Broadcasts a log message to all connected sessions.
    public func broadcastLog(_ message: LogMessage) async {
        await sessionManager.broadcastLog(message)
    }

    /// Broadcasts a tools list-changed notification to all connected sessions.
    public func broadcastToolsListChanged() async {
        await sessionManager.broadcastToolsListChanged()
    }

    /// Broadcasts a resources list-changed notification to all connected sessions.
    public func broadcastResourcesListChanged() async {
        await sessionManager.broadcastResourcesListChanged()
    }

    /// Broadcasts a prompts list-changed notification to all connected sessions.
    public func broadcastPromptsListChanged() async {
        await sessionManager.broadcastPromptsListChanged()
    }

    /// Broadcasts a resource-updated notification to all connected sessions.
    /// - Parameter uri: The URI of the resource that was updated.
    public func broadcastResourceUpdated(uri: URL) async {
        await sessionManager.broadcastResourceUpdated(uri: uri)
    }

    // MARK: - Listener Creation

    /// Creates a new NWListener with the transport's configuration.
    private func createListener() throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = acceptLocalOnly
        parameters.includePeerToPeer = false
        if preferIPv4,
           let ipOptions = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }

        let listener: NWListener
        if let port {
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                throw TransportError.bindingFailed("Invalid TCP port: \(port)")
            }
            listener = try NWListener(using: parameters, on: nwPort)
        } else {
            listener = try NWListener(using: parameters)
        }

        let advertisedName = serviceName ?? server.serverName
        listener.service = NWListener.Service(name: advertisedName, type: serviceType, domain: serviceDomain)
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleNewConnection(connection)
        }

        return listener
    }

    /// Installs a state handler on a listener that captures only the generation token,
    /// avoiding a strong reference to the listener itself.
    private func installStateHandler(on listener: NWListener, generation: UInt64) {
        listener.stateUpdateHandler = { [weak self] newState in
            guard let self else { return }
            Task {
                await self.handleListenerState(newState, generation: generation)
            }
        }
    }

    // MARK: - Listener State Handling

    private func handleListenerState(_ newState: NWListener.State, generation: UInt64) async {
        switch newState {
        case .ready:
            if let boundPort = await state.listenerReady(generation: generation) {
                port = boundPort
            }
            logger.info("TCP+Bonjour transport ready on port \(port.map(String.init) ?? "unknown")")

        case .failed(let error):
            if Self.isRetryableError(error) {
                guard let delay = await state.listenerFailed(generation: generation) else {
                    return  // stopped or stale generation
                }
                logger.warning("Bonjour listener failed (mDNSResponder unavailable): \(error). Retrying in \(delay)s.")
                scheduleRetry(afterDelay: delay, failedGeneration: generation)
            } else {
                logger.error("TCP+Bonjour listener failed: \(error)")
            }

        case .cancelled:
            logger.info("TCP+Bonjour listener cancelled")

        default:
            break
        }
    }

    /// Returns `true` when the error indicates the mDNS daemon is unavailable
    /// (DNS service error -65563 / `kDNSServiceErr_ServiceNotRunning`).
    private static func isRetryableError(_ error: NWError) -> Bool {
        if case .dns(let dnsError) = error, dnsError == -65563 {
            return true
        }
        return false
    }

    // MARK: - Retry

    /// Schedules a single retry attempt after the given delay.
    /// The retry task is tracked in state and can be cancelled by `stop()`.
    private func scheduleRetry(afterDelay delay: UInt64, failedGeneration: UInt64) {
        let task = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: delay * 1_000_000_000)
            } catch {
                return  // cancelled
            }

            guard let self else { return }

            do {
                let newListener = try self.createListener()
                guard let newGeneration = await self.state.replaceListener(newListener, expectedGeneration: failedGeneration) else {
                    // Transport was stopped or generation changed — discard
                    newListener.cancel()
                    return
                }
                self.installStateHandler(on: newListener, generation: newGeneration)
                newListener.start(queue: self.queue)
                self.logger.info("Bonjour listener re-created after retry, waiting for it to become ready.")
            } catch {
                // createListener() itself failed — schedule another retry
                // with the same generation (state.listenerFailed already incremented attempt)
                guard let nextDelay = await self.state.listenerFailed(generation: failedGeneration) else {
                    return
                }
                self.logger.warning("Bonjour listener retry failed: \(error). Retrying in \(nextDelay)s.")
                self.scheduleRetry(afterDelay: nextDelay, failedGeneration: failedGeneration)
            }
        }

        Task {
            await state.setRetryTask(task)
        }
    }

    // MARK: - Send

    public func send(_ data: Data) async throws {
        guard let currentSession = Session.current else {
            throw TransportError.bindingFailed("No active session for send")
        }

        guard let connection = await state.connection(for: currentSession.id) else {
            throw TransportError.bindingFailed("TCP connection unavailable for session \(currentSession.id)")
        }

        let string = String(data: data, encoding: .utf8) ?? ""
        logger.trace("TCP OUT:\n\n\(string.truncatedForLog)")

        var out = data
        let newline = "\n".data(using: .utf8) ?? Data()
        out.append(newline)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: out, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    // MARK: - Connections

    private func handleNewConnection(_ connection: NWConnection) {
        let connectionID = UUID()

        Task {
            guard let session = await sessionManager.session(id: connectionID) else {
                connection.cancel()
                return
            }

            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.logger.info("TCP connection ready: \(connectionID)")
                case .failed(let error):
                    self.logger.error("TCP connection failed (\(connectionID)): \(error)")
                    Task {
                        await self.cleanupConnection(id: connectionID)
                    }
                case .cancelled:
                    Task {
                        await self.cleanupConnection(id: connectionID)
                    }
                default:
                    break
                }
            }

            await state.addConnection(id: connectionID, connection: connection)
            connection.start(queue: queue)
            startReceiveLoop(connection: connection, session: session, connectionID: connectionID)
        }
    }

    private func cleanupConnection(id: UUID) async {
        await state.removeConnection(id: id)
        await sessionManager.removeSession(id: id)
    }

    private func startReceiveLoop(connection: NWConnection, session: Session, connectionID: UUID) {
        let lineBuffer = LineBuffer(limit: maxMessageSize)
        receiveNext(connection: connection, session: session, connectionID: connectionID, lineBuffer: lineBuffer)
    }

    private func receiveNext(
        connection: NWConnection,
        session: Session,
        connectionID: UUID,
        lineBuffer: LineBuffer
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }

            if let data, !data.isEmpty {
                Task {
                    await lineBuffer.append(data)
                    let lines = await lineBuffer.processLines()
                    for line in lines {
                        await self.handle(line, session: session)
                    }
                }
            }

            if let error {
                self.logger.error("TCP receive error (\(connectionID)): \(error)")
                Task {
                    await self.cleanupConnection(id: connectionID)
                }
                return
            }

            if isComplete {
                Task {
                    if let remaining = await lineBuffer.getRemaining() {
                        await self.handle(remaining, session: session)
                    }
                    await self.cleanupConnection(id: connectionID)
                }
                return
            }

            self.receiveNext(connection: connection, session: session, connectionID: connectionID, lineBuffer: lineBuffer)
        }
    }

    /// Handles a line within the limit, and answers an over-limit line with a parse error.
    private func handle(_ line: LineBuffer.Line, session: Session) async {
        switch line {
        case .text(let text):
            await handleLine(text, session: session)
        case .tooLong:
            logger.warning("Dropped an input line over \(maxMessageSize) bytes")
            await session.work { _ in
                let error = JSONRPCMessage.errorResponse(id: nil, error: .init(code: -32700, message: "Message exceeds maximum allowed size of \(maxMessageSize) bytes."))
                try? await send(error)
            }
        }
    }

    private func handleLine(_ line: String, session: Session) async {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = line.data(using: .utf8) else {
            return
        }

        logger.trace("TCP IN:\n\n\(line.truncatedForLog)")

        await session.work { _ in
            do {
                let messages = try JSONRPCMessage.decodeMessages(from: data)
                let responses = await server.processBatch(messages)
                guard !responses.isEmpty else { return }
                try await send(responses)
            } catch {
                logger.error("Error decoding TCP message: \(error)")
            }
        }
    }
}
#else
import Foundation
import Logging

/// Stub implementation for platforms without Network framework.
public final class TCPBonjourTransport: Transport, @unchecked Sendable {
    /// Base DNS-SD service type for MCP over TCP.
    public static let serviceType = "_mcp._tcp"

    /// Returns a server-specific service type derived from the server name,
    /// e.g. `"Post"` → `"_post-mcp._tcp"`.
    public static func serviceType(for serverName: String) -> String {
        "_\(serverName.lowercased())-mcp._tcp"
    }

    public let server: MCPServer
    public let logger = Logger(label: "com.cocoanetics.SwiftMCP.TCPBonjourTransport")

    /// Optional override for the advertised Bonjour service name.
    /// When nil, the transport uses `server.serverName`.
    public let serviceName: String?
    public let serviceType: String
    public let serviceDomain: String
    public let acceptLocalOnly: Bool
    public let preferIPv4: Bool
    public private(set) var port: UInt16?

    public init(
        server: MCPServer,
        serviceName: String? = nil,
        serviceType: String? = nil,
        serviceDomain: String = "local.",
        port: UInt16? = nil,
        acceptLocalOnly: Bool = true,
        preferIPv4: Bool = true
    ) {
        self.server = server
        self.serviceName = serviceName
        self.serviceType = serviceType ?? TCPBonjourTransport.serviceType(for: server.serverName)
        self.serviceDomain = serviceDomain
        self.port = port
        self.acceptLocalOnly = acceptLocalOnly
        self.preferIPv4 = preferIPv4
    }

    public convenience init(server: MCPServer) {
        self.init(
            server: server,
            serviceName: nil,
            serviceType: nil,
            serviceDomain: "local.",
            port: nil,
            acceptLocalOnly: true,
            preferIPv4: true
        )
    }

    public func start() async throws {
        throw TransportError.bindingFailed("TCP+Bonjour transport requires the Network framework.")
    }

    public func run() async throws {
        try await start()
    }

    public func stop() async throws {
    }

    public func send(_ data: Data) async throws {
    }
}
#endif

