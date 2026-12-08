import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SwiftMCP

/// Tests how a fresh transport handles many requests that arrive together.
@Suite("Transport first use")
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
			try await transport.start()
			let url = URL(string: "http://127.0.0.1:\(transport.port)/mcp")!
			let configuration = URLSessionConfiguration.ephemeral
			configuration.httpMaximumConnectionsPerHost = Self.parallelCount
			let session = URLSession(configuration: configuration)

			let answered = await withTaskGroup(of: Bool.self) { group in
				for id in 1...Self.parallelCount {
					group.addTask { await Self.initializeGetsAnswer(id: id, url: url, session: session) }
				}
				return await group.reduce(into: 0) { count, answered in
					if answered { count += 1 }
				}
			}

			#expect(answered == Self.parallelCount)
			session.invalidateAndCancel()
			try await transport.stop()
		}
	}

	/// Checks that parallel first reads of the router all return one router.
	@Test func parallelFirstReadsShareOneRouter() async throws {
		for _ in 0..<Self.rounds {
			let transport = HTTPSSETransport(server: Calculator(), host: "127.0.0.1", port: 0)
			let routers = await withTaskGroup(of: Router.self) { group in
				for _ in 0..<Self.parallelCount {
					group.addTask { transport.router }
				}
				return await group.reduce(into: []) { $0.append($1) }
			}
			#expect(routers.allSatisfy { $0 === routers[0] })
			try await transport.stop()
		}
	}

	/// Checks that parallel first reads of the session manager all return one session manager.
	@Test func parallelFirstReadsShareOneSessionManager() async throws {
		for _ in 0..<Self.rounds {
			let transport = HTTPSSETransport(server: Calculator(), host: "127.0.0.1", port: 0)
			let managers = await withTaskGroup(of: SessionManager.self) { group in
				for _ in 0..<Self.parallelCount {
					group.addTask { transport.sessionManager }
				}
				return await group.reduce(into: []) { $0.append($1) }
			}
			#expect(managers.allSatisfy { $0 === managers[0] })
			try await transport.stop()
		}
	}

	#if canImport(Network)
	/// Checks that parallel first reads of a Bonjour transport's session manager all return one session manager.
	@Test func parallelFirstReadsShareOneBonjourSessionManager() async {
		for _ in 0..<Self.rounds {
			let transport = TCPBonjourTransport(server: Calculator())
			let managers = await withTaskGroup(of: SessionManager.self) { group in
				for _ in 0..<Self.parallelCount {
					group.addTask { transport.sessionManager }
				}
				return await group.reduce(into: []) { $0.append($1) }
			}
			#expect(managers.allSatisfy { $0 === managers[0] })
		}
	}
	#endif

	/// Returns a Boolean value indicating whether an `initialize` POST gets a 200 response that answers its ID.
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
			guard (response as? HTTPURLResponse)?.statusCode == 200,
				  case .response(let answer) = try JSONDecoder().decode(JSONRPCMessage.self, from: data) else {
				return false
			}
			return answer.id == .int(id)
		} catch {
			return false
		}
	}
}
