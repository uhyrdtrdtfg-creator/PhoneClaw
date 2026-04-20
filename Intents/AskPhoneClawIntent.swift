import AppIntents
import Foundation

/// Lets other apps — and Siri, Spotlight, the Shortcuts app — ask a question
/// to the on-device Gemma 4 model and get back a plain string. No network,
/// no system prompt, no skill routing: just raw text-in → text-out.
///
/// Invocation surfaces:
/// - Siri:      "问 PhoneClaw …"
/// - Shortcuts: the "询问 PhoneClaw" action (takes a text param, returns a
///              string the caller can pipe into any other action)
/// - Another iOS app via `IntentDonationManager` / OpenIntent / running a
///   user-built Shortcut that wraps this action
struct AskPhoneClawIntent: AppIntent {
    static var title: LocalizedStringResource = "询问 PhoneClaw"

    static var description = IntentDescription(
        "在 iPhone 本地用 Gemma 4 回答问题，完全离线，不联网。",
        categoryName: "问答"
    )

    /// Run the model in the background without bringing the chat UI forward —
    /// caller apps (and Shortcuts pipelines) want the answer, not a context switch.
    static var openAppWhenRun: Bool = false

    @Parameter(
        title: "问题",
        description: "要向本地模型提的问题",
        requestValueDialog: IntentDialog("你想问什么？")
    )
    var prompt: String

    init() {}

    init(prompt: String) {
        self.prompt = prompt
    }

    static var parameterSummary: some ParameterSummary {
        Summary("向 PhoneClaw 提问 \(\.$prompt)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let service = SharedLLMHost.shared.service

        if !service.isLoaded {
            try await service.load()
            try await service.warmup()
        }

        var answer = ""
        for try await chunk in service.generateStream(prompt: prompt) {
            try Task.checkCancellation()
            answer += chunk
        }

        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = trimmed.isEmpty ? "模型未返回内容" : trimmed
        return .result(
            value: trimmed,
            dialog: IntentDialog(stringLiteral: spoken)
        )
    }
}

/// Registers the intent with the Shortcuts app so users see a ready-made
/// "询问 PhoneClaw" action without having to build one themselves, and can
/// trigger it by voice. App-to-app programmatic calls don't need this provider,
/// but it's the discoverability surface for Siri & Spotlight.
struct PhoneClawShortcuts: AppShortcutsProvider {
    /// Phrases Siri will listen for. Each `\(\.$prompt)` variant lets the user
    /// speak the whole question in one breath ("问 PhoneClaw 今天北京天气怎么样")
    /// — Siri captures everything after the app name as the parameter. The
    /// no-parameter variants ("问 PhoneClaw") fall through to Siri's follow-up
    /// prompt defined by `requestValueDialog`.
    ///
    /// Note: AppShortcuts phrases MUST include `\(.applicationName)` — Apple
    /// rejects any phrase without it, so "Hey Siri, 随便问" won't work; the
    /// trigger has to name the app.
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskPhoneClawIntent(),
            phrases: [
                "问 \(.applicationName) \(\.$prompt)",
                "问问 \(.applicationName) \(\.$prompt)",
                "让 \(.applicationName) 回答 \(\.$prompt)",
                "用 \(.applicationName) 回答 \(\.$prompt)",
                "问 \(.applicationName)",
                "问问 \(.applicationName)",
                "让 \(.applicationName) 回答",
                "Ask \(.applicationName) \(\.$prompt)",
                "Ask \(.applicationName)"
            ],
            shortTitle: "询问 PhoneClaw",
            systemImageName: "bubble.left.and.bubble.right"
        )
    }
}
