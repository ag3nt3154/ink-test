import Foundation
import Security

/// Talks to `server/ink_server.py` on the PC.
struct PCClient {
    struct Answer: Decodable {
        let text: String
        let box: [Double]
    }

    enum Failure: LocalizedError {
        case badAddress, notReached(String), refused(String)

        var errorDescription: String? {
            switch self {
            case .badAddress:
                "The PC address is not correct. Example: 192.168.1.20:8765"
            case .notReached(let reason):
                "The app cannot reach the PC. Check that the PC is on and the ink server runs. (\(reason))"
            case .refused(let message):
                message
            }
        }
    }

    struct Reply: Decodable {
        let notes: [Answer]
        /// The exact model that wrote the notes. An old server does not send it.
        let model: String?
    }

    enum Mode: String, Encodable {
        case ask, explain, `continue`
    }

    struct Question: Encodable {
        let mode: Mode
        let image: Data
        /// The full page, and the place of `image` on it.
        var page: Data?
        var area: [Double]?
        /// Places of new ink in `image`. Nil if the page had no answer before.
        var newInk: [[Double]]?
        var model: String?
        var effort: String?
    }

    private struct ServerError: Decodable { let error: String }

    let address: String
    let code: String

    /// Checks the connection. The result is nil if an old server does not send its options.
    @discardableResult
    func check() async throws -> AIOptions? {
        let data = try await send("health", body: nil, timeout: 10)
        return try? JSONDecoder().decode(AIOptions.self, from: data)
    }

    func ask(_ question: Question) async throws -> Reply {
        let body = try JSONEncoder().encode(question)
        let data = try await send("ask", body: body, timeout: 180)
        return try decode(Reply.self, data)
    }

    // MARK: Backup

    struct PageCopy: Decodable {
        let page: Page
        let ink: Data
    }

    private struct PageUpload: Encodable {
        let page: Page
        let ink: Data
        let pdf: Data
    }

    private struct PageOrder: Encodable {
        let pages: [UUID]
        let deleted: [UUID]
    }

    private struct PageList: Decodable { let pages: [UUID] }

    func backupPages() async throws -> [UUID] {
        try decode(PageList.self, try await send("backup", body: nil, timeout: 15)).pages
    }

    func backupPage(_ id: UUID) async throws -> PageCopy {
        try decode(PageCopy.self, try await send("backup/\(id.uuidString)", body: nil, timeout: 60))
    }

    func backUp(_ page: Page, ink: Data, pdf: Data) async throws {
        let body = try JSONEncoder().encode(PageUpload(page: page, ink: ink, pdf: pdf))
        _ = try await send("backup/\(page.id.uuidString)", body: body, timeout: 60)
    }

    func setBackupOrder(_ pages: [UUID], deleted: [UUID]) async throws {
        let body = try JSONEncoder().encode(PageOrder(pages: pages, deleted: deleted))
        _ = try await send("backup", body: body, timeout: 30)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw Failure.refused("The PC returned an answer that the app cannot read.")
        }
    }

    private func send(_ path: String, body: Data?, timeout: TimeInterval) async throws -> Data {
        let host = address.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, let url = URL(string: "http://\(host)/\(path)"), url.host != nil else {
            throw Failure.badAddress
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        request.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization")

        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Failure.notReached(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = try? JSONDecoder().decode(ServerError.self, from: data).error
            throw Failure.refused(message ?? "The PC returned error \(status).")
        }
        return data
    }
}

/// The PC address and the pairing code. The code is a secret, so it is in the Keychain.
struct Connection: Equatable {
    var address = ""
    var code = ""

    var isComplete: Bool { !address.isEmpty && !code.isEmpty }
    var client: PCClient { PCClient(address: address, code: code) }

    private static let addressKey = "pc-address"
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "ink-server",
        kSecAttrAccount: "pairing-code"
    ]

    static func load() -> Connection {
        #if targetEnvironment(simulator)
        // The automatic test gives the connection on the command line.
        let defaults = UserDefaults.standard
        if let address = defaults.string(forKey: "test-address"), let code = defaults.string(forKey: "test-code") {
            return Connection(address: address, code: code)
        }
        #endif
        var result: CFTypeRef?
        let search = query.merging([kSecReturnData: true]) { $1 }
        SecItemCopyMatching(search as CFDictionary, &result)
        return Connection(
            address: UserDefaults.standard.string(forKey: addressKey) ?? "",
            code: (result as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        )
    }

    /// Returns false if the Keychain did not accept the code.
    func save() -> Bool {
        UserDefaults.standard.set(address, forKey: Self.addressKey)
        SecItemDelete(Self.query as CFDictionary)
        let item = Self.query.merging([
            kSecValueData: Data(code.utf8),
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
