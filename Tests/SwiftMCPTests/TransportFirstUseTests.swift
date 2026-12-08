import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SwiftMCP

/// The tests for a fresh transport that gets many requests at once.
@Suite("Transport first use", .serialized)
struct TransportFirstUseTests {
	/// The number of requests or reads sent together in each round.
	private static let parallelCount = 64

	/// The number of fresh transports each test runs.
	private static let rounds = 5

	/// Checks that parallel first requests to a fresh transport all get an answer.
	@Test func parallelFirstRequestsAllGetAnswers() async throws {
		for _ in 0..<Self.rounds {
			let transport = HTTPSSETransport(server: Calculator(), host: "127.0.0.1", port: 0)
			transport.maxSessions = Self.parallelCount * 2
			let answered: Int
			do {
				try await transport.start()
				answered = await Self.sendParallelInitializeRequests(to: transport)
			} catch {
				try? await transport.stop()
				throw error
			}
			try await transport.stop()
			#expect(answered == Self.parallelCount)
		}
	}

	/// Checks that parallel first reads of the router all return one router.
	@Test func parallelFirstReadsShareOneRouter() async throws {
		for _ in 0..<Self.rounds {
			let transport = HTTPSSETransport(server: Calculator(), host: "127.0.0.1", port: 0)
			let gate = ReadGate(readers: Self.parallelCount)
			transport.willBuildRouter = { gate.holdBuild() }
			let routers = Self.readInParallel(through: gate) { transport.router }
			transport.willBuildRouter = nil
			try await transport.stop()
			Self.expectOneSharedBuild(routers, through: gate)
		}
	}

	/// Checks that parallel first reads of the session manager all return one session manager.
	@Test func parallelFirstReadsShareOneSessionManager() async throws {
		for _ in 0..<Self.rounds {
			let transport = HTTPSSETransport(server: Calculator(), host: "127.0.0.1", port: 0)
			let gate = ReadGate(readers: Self.parallelCount)
			transport.willBuildSessionManager = { gate.holdBuild() }
			let managers = Self.readInParallel(through: gate) { transport.sessionManager }
			transport.willBuildSessionManager = nil
			try await transport.stop()
			Self.expectOneSharedBuild(managers, through: gate)
		}
	}

	#if canImport(Network)
	/// Checks that parallel first reads of a Bonjour transport's session manager all return one session manager.
	@Test func parallelFirstReadsShareOneBonjourSessionManager() {
		for _ in 0..<Self.rounds {
			let transport = TCPBonjourTransport(server: Calculator())
			let gate = ReadGate(readers: Self.parallelCount)
			transport.willBuildSessionManager = { gate.holdBuild() }
			let managers = Self.readInParallel(through: gate) { transport.sessionManager }
			transport.willBuildSessionManager = nil
			Self.expectOneSharedBuild(managers, through: gate)
		}
	}
	#endif

	/// Returns the objects that the gate's readers read, one reader per thread, each arriving at the gate right before its read.
	private static func readInParallel<Object: AnyObject & Sendable>(through gate: ReadGate, _ read: @escaping @Sendable () -> Object) -> [Object] {
		let objects = LockedObjects<Object>()
		let finished = DispatchGroup()
		for _ in 0..<gate.readers {
			finished.enter()
			Thread {
				gate.arrive()
				objects.append(read())
				finished.leave()
			}.start()
		}
		if finished.wait(timeout: .now() + 30) == .timedOut {
			Issue.record("Only \(objects.all.count) of \(gate.readers) readers finished within 30 seconds")
		}
		return objects.all
	}

	/// Checks that the gate held exactly one build and that every reader got the object it built.
	private static func expectOneSharedBuild<Object: AnyObject>(_ objects: [Object], through gate: ReadGate, sourceLocation: SourceLocation = #_sourceLocation) {
		#expect(gate.heldBuilds == 1, sourceLocation: sourceLocation)
		#expect(!gate.timedOut, sourceLocation: sourceLocation)
		#expect(objects.count == gate.readers, sourceLocation: sourceLocation)
		#expect(objects.allSatisfy { $0 === objects[0] }, sourceLocation: sourceLocation)
	}

	/// Sends `initialize` POSTs to the transport all at once, and returns how many got their answer.
	private static func sendParallelInitializeRequests(to transport: HTTPSSETransport) async -> Int {
		let url = URL(string: "http://127.0.0.1:\(transport.port)/mcp")!
		let configuration = URLSessionConfiguration.ephemeral
		configuration.httpMaximumConnectionsPerHost = parallelCount
		let session = URLSession(configuration: configuration)
		defer { session.invalidateAndCancel() }

		return await withTaskGroup(of: Bool.self) { group in
			for id in 1...parallelCount {
				group.addTask { await initializeGetsAnswer(id: id, url: url, session: session) }
			}
			return await group.reduce(into: 0) { count, answered in
				if answered { count += 1 }
			}
		}
	}

	/// Returns a Boolean value indicating whether an `initialize` POST gets a 200 response that answers its ID, and records why when it doesn't.
	private static func initializeGetsAnswer(id: Int, url: URL, session: URLSession) async -> Bool {
		let message = JSONRPCMessage.request(
			id: id,
			method: "initialize",
			params: [
				"protocolVersion": .string("2025-06-18"),
				"capabilities": .object([:]),
				"clientInfo": .object([
					"name": .string("TestClient"),
					"version": .string("1.0")
				])
			]
		)
		var request = URLRequest(url: url, timeoutInterval: 10)
		request.httpMethod = "POST"
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.setValue("application/json", forHTTPHeaderField: "Accept")
		do {
			request.httpBody = try JSONEncoder().encode(message)
			let (data, response) = try await session.data(for: request)
			let status = (response as? HTTPURLResponse)?.statusCode
			guard status == 200 else {
				Issue.record("Request \(id) got status \(status.map(String.init) ?? "none"): \(String(decoding: data, as: UTF8.self))")
				return false
			}
			guard case .response(let answer) = try JSONDecoder().decode(JSONRPCMessage.self, from: data), answer.id == .int(id) else {
				Issue.record("Request \(id) got an answer that isn't its response: \(String(decoding: data, as: UTF8.self))")
				return false
			}
			return true
		} catch {
			Issue.record("Request \(id) failed: \(error)")
			return false
		}
	}
}

/// A count of reader threads that holds a build open until every reader is about to read.
private final class ReadGate: @unchecked Sendable {
	/// The number of readers the gate waits for.
	let readers: Int
	/// The condition that guards the gate's counts and wakes a held build.
	private let condition = NSCondition()
	/// The number of readers that are about to read.
	private var arrived = 0
	/// The number of builds the gate held, read and written only under ``condition``.
	private var storedHeldBuilds = 0
	/// A Boolean value indicating whether a held build stopped waiting before every reader arrived, read and written only under ``condition``.
	private var storedTimedOut = false

	/// The number of builds the gate held.
	var heldBuilds: Int {
		condition.withLock { storedHeldBuilds }
	}

	/// A Boolean value indicating whether a held build stopped waiting before every reader arrived.
	var timedOut: Bool {
		condition.withLock { storedTimedOut }
	}

	/// Creates a gate that waits for the given number of readers.
	init(readers: Int) {
		self.readers = readers
	}

	/// Records that a reader is about to read.
	func arrive() {
		condition.withLock {
			arrived += 1
			condition.broadcast()
		}
	}

	/// Blocks the calling build until every reader is about to read, for at most 10 seconds.
	func holdBuild() {
		condition.withLock {
			storedHeldBuilds += 1
			let deadline = Date(timeIntervalSinceNow: 10)
			while arrived < readers {
				if !condition.wait(until: deadline) {
					storedTimedOut = true
					return
				}
			}
		}
	}
}

/// A list of objects that many threads can append to at once.
private final class LockedObjects<Object: AnyObject & Sendable>: @unchecked Sendable {
	/// The lock that guards ``objects``.
	private let lock = NSLock()
	/// The objects appended so far.
	private var objects: [Object] = []

	/// The objects appended so far, in the order they arrived.
	var all: [Object] {
		lock.withLock { objects }
	}

	/// Appends an object to the list.
	func append(_ object: Object) {
		lock.withLock { objects.append(object) }
	}
}
