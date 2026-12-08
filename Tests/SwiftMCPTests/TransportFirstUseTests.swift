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
			let routers = Self.readInParallel { transport.router }
			try await transport.stop()
			#expect(routers.allSatisfy { $0 === routers[0] })
		}
	}

	/// Checks that parallel first reads of the session manager all return one session manager.
	@Test func parallelFirstReadsShareOneSessionManager() async throws {
		for _ in 0..<Self.rounds {
			let transport = HTTPSSETransport(server: Calculator(), host: "127.0.0.1", port: 0)
			let managers = Self.readInParallel { transport.sessionManager }
			try await transport.stop()
			#expect(managers.allSatisfy { $0 === managers[0] })
		}
	}

	#if canImport(Network)
	/// Checks that parallel first reads of a Bonjour transport's session manager all return one session manager.
	@Test func parallelFirstReadsShareOneBonjourSessionManager() {
		for _ in 0..<Self.rounds {
			let transport = TCPBonjourTransport(server: Calculator())
			let managers = Self.readInParallel { transport.sessionManager }
			#expect(managers.allSatisfy { $0 === managers[0] })
		}
	}
	#endif

	/// Returns the objects that many threads read at the same moment.
	private static func readInParallel<Object: AnyObject & Sendable>(_ read: @Sendable () -> Object) -> [Object] {
		let objects = LockedObjects<Object>()
		DispatchQueue.concurrentPerform(iterations: parallelCount) { _ in
			objects.append(read())
		}
		return objects.all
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
