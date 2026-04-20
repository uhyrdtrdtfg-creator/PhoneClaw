import Foundation

/// Shared-container plumbing for cross-app RPC via the `group.app.glassbook.ios`
/// App Group. Both Glassbook (the caller) and PhoneClaw (this app) write JSON
/// envelopes into a common folder so large prompts / answers don't have to ride
/// on URL scheme query strings (which iOS caps unreliably around 2-4 KB).
///
/// Layout inside the group container:
///
///     <group>/phoneclaw-rpc/
///         req/<uuid>.json   — written by caller, read by PhoneClaw
///         res/<uuid>.json   — written by PhoneClaw, read by caller
///
/// The `phoneclaw://ask?id=<uuid>&x-success=<cb>` URL only carries the id and
/// callback — payloads live on disk.
enum AppGroupBridge {

    static let suiteName = "group.app.glassbook.ios"

    struct Request: Codable {
        var prompt: String
    }

    struct Response: Codable {
        var answer: String?
        var error: String?
    }

    static func containerURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suiteName)
    }

    private static func rpcDirectory(_ kind: String) -> URL? {
        guard let base = containerURL() else { return nil }
        let dir = base
            .appendingPathComponent("phoneclaw-rpc", isDirectory: true)
            .appendingPathComponent(kind, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func readRequest(id: String) throws -> Request {
        guard let dir = rpcDirectory("req") else {
            throw BridgeError.groupContainerUnavailable
        }
        let url = dir.appendingPathComponent("\(id).json")
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Request.self, from: data)
    }

    static func writeResponse(id: String, answer: String? = nil, error: String? = nil) throws {
        guard let dir = rpcDirectory("res") else {
            throw BridgeError.groupContainerUnavailable
        }
        let url = dir.appendingPathComponent("\(id).json")
        let payload = Response(answer: answer, error: error)
        let data = try JSONEncoder().encode(payload)
        try data.write(to: url, options: .atomic)
    }

    enum BridgeError: LocalizedError {
        case groupContainerUnavailable
        var errorDescription: String? {
            switch self {
            case .groupContainerUnavailable:
                return "App Group 共享容器不可用，请检查 entitlements 是否包含 group.app.glassbook.ios"
            }
        }
    }
}
