import Foundation

nonisolated enum ExtensionError: LocalizedError, Equatable {
    case invalidManifest(String)
    case download(String)
    case commandNotFound(String)
    case actionNotFound(String)
    case script(String)
    case invalidResult(String)
    case notPermitted(String)
    case request(String)
    case storage(String)

    var errorDescription: String? {
        switch self {
        case .invalidManifest(let message):
            return "Invalid extension: \(message)"
        case .download(let message):
            return "Download failed: \(message)"
        case .commandNotFound(let command):
            return "The extension does not implement the “\(command)” command."
        case .actionNotFound(let action):
            return "The extension does not implement the “\(action)” action."
        case .script(let message):
            return "The extension failed: \(message)"
        case .invalidResult(let message):
            return "The extension returned invalid results: \(message)"
        case .notPermitted(let action):
            return "The extension is not allowed to \(action)."
        case .request(let message), .storage(let message):
            return message
        }
    }
}
