import Foundation
import UIKit

/// Routes `phoneclaw://ask?id=<uuid>&x-success=<callback>` coming from a sibling
/// app (currently Glassbook). The actual prompt lives in the App Group
/// container — see `AppGroupBridge` — so we only need the id and where to
/// return control to.
///
/// Flow:
///   1. Glassbook writes `req/<id>.json` to the App Group, then opens
///      `phoneclaw://ask?id=<id>&x-success=glassbook%3A%2F%2Fphoneclaw-result`.
///   2. iOS foregrounds PhoneClaw and hands the URL to `handle(url:)` below.
///   3. We run the LLM through the shared host, write `res/<id>.json`,
///      and open the x-success URL with `?id=<id>` so Glassbook knows which
///      pending call this response belongs to.
enum PhoneClawURLHandler {

    @MainActor
    static func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "phoneclaw" else { return false }
        guard url.host?.lowercased() == "ask" else { return false }

        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let params: [String: String] = Dictionary(
            uniqueKeysWithValues: items.compactMap { item in
                item.value.map { (item.name, $0) }
            }
        )
        guard let id = params["id"], !id.isEmpty else { return false }
        let callback = params["x-success"].flatMap { URL(string: $0) }

        Task { await run(id: id, callback: callback) }
        return true
    }

    @MainActor
    private static func run(id: String, callback: URL?) async {
        let service = SharedLLMHost.shared.service

        do {
            // iOS 把我们从后台拉起时,先走 willEnterForeground (state = .inactive),
            // URL 在这个阶段就递到 .onOpenURL — 然后才是 didBecomeActive (state = .active).
            // MLX 的 ensureForegroundGPUExecution() 硬查 .active, 不等 flag, 直接抛
            // gpuExecutionRequiresForeground. 必须等系统把 scene 真的推到 .active
            // 再调 load/generate, 否则第一发推理必炸.
            try await waitForActive()

            let request = try AppGroupBridge.readRequest(id: id)

            if !service.isLoaded {
                try await service.load()
                try await service.warmup()
            }

            var answer = ""
            for try await chunk in service.generateStream(prompt: request.prompt) {
                try Task.checkCancellation()
                answer += chunk
            }

            let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            try AppGroupBridge.writeResponse(id: id, answer: trimmed)
            openCallback(callback, id: id, failed: false)
        } catch {
            try? AppGroupBridge.writeResponse(id: id, error: error.localizedDescription)
            openCallback(callback, id: id, failed: true)
        }
    }

    /// 自旋等 `UIApplication.applicationState == .active`. URL-scheme 唤起路径上,
    /// iOS 先把 app 拉出后台 (state = .inactive, 此时 .onOpenURL 已经开火),
    /// 大约 100-300 ms 后才切到 .active. 给 3 秒上限避免极端情况死等 — 真超时
    /// 说明 scene 被其他手势打断 (来电/控制中心),直接失败让 caller 看错误.
    @MainActor
    private static func waitForActive(
        timeout: TimeInterval = 3,
        pollInterval: TimeInterval = 0.05
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        let pollNs = UInt64(pollInterval * 1_000_000_000)
        while UIApplication.shared.applicationState != .active {
            if Date() >= deadline {
                throw HandlerError.didNotBecomeActive(seconds: Int(timeout))
            }
            try? await Task.sleep(nanoseconds: pollNs)
        }
    }

    enum HandlerError: LocalizedError {
        case didNotBecomeActive(seconds: Int)
        var errorDescription: String? {
            switch self {
            case .didNotBecomeActive(let s):
                return "PhoneClaw 在 \(s) 秒内没进入前台,无法提交 GPU 推理"
            }
        }
    }

    @MainActor
    private static func openCallback(_ callback: URL?, id: String, failed: Bool) {
        guard let callback else { return }
        var components = URLComponents(url: callback, resolvingAgainstBaseURL: false)
        var items = components?.queryItems ?? []
        items.append(URLQueryItem(name: "id", value: id))
        if failed {
            items.append(URLQueryItem(name: "status", value: "error"))
        }
        components?.queryItems = items
        guard let final = components?.url else { return }
        UIApplication.shared.open(final, options: [:], completionHandler: nil)
    }
}
