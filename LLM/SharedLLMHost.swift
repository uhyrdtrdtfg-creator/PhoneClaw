import Foundation

/// Process-wide singleton that owns the on-device MLX LLM service.
///
/// UI (`AgentEngine`) and App Intents (`AskPhoneClawIntent`) both read
/// through this so a single load of Gemma 4 serves every entry point —
/// a Shortcuts/Siri call issued while the main UI has the model warm
/// hits an already-loaded service instead of paying load + GPU memory twice.
public final class SharedLLMHost {
    public static let shared = SharedLLMHost()

    public let service: MLXLocalLLMService

    private init() {
        self.service = MLXLocalLLMService()
    }
}
