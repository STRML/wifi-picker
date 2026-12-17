import Foundation

public enum JoinOutcome: Sendable, Equatable { case connected, needsPassword, wrongPassword, failed(String) }

public enum JoinPolicy {
    public static func needsPasswordUpFront(secure: Bool, known: Bool) -> Bool { secure && !known }

    public static func outcome(
        forErrorCode code: Int, fallbackMessage: String? = nil, hadPassword: Bool, secure: Bool
    ) -> JoinOutcome {
        if !hadPassword && secure { return .needsPassword }
        // CoreWLAN CWErr codes that indicate bad credentials when a password was supplied.
        if hadPassword && (code == -3905 || code == -3906 || code == -3909
            || code == -3912 || code == -3924 || code == -3925)
        {
            return .wrongPassword
        }
        return .failed(localizedErrorMessage(forErrorCode: code, fallback: fallbackMessage))
    }

    public static func localizedErrorMessage(forErrorCode code: Int, fallback: String? = nil) -> String {
        if code == 1 { return String(localized: "Enterprise authentication failed") }
        let idx = -3900 - code
        if cwMessages.indices.contains(idx) { return String(localized: String.LocalizationValue(cwMessages[idx])) }
        if let msg = fallback?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty,
           !msg.contains("operation couldn’t be completed"), !msg.contains("operation couldn't be completed")
        {
            return msg
        }
        return String(localized: "Couldn’t join network")
    }

    private static let cwMessages = [
        "Invalid Wi-Fi request", "Out of memory", "Couldn’t join network", "Network not supported",
        "Invalid network response", "Connection timed out", "Association failed", "Unsupported network capabilities",
        "Reassociation denied", "Network denied connection", "Unsupported authentication", "Authentication failed",
        "Authentication challenge failed", "Access point is full", "Incompatible Wi-Fi rates",
        "Incompatible Wi-Fi settings", "Incompatible Wi-Fi settings", "Invalid network response",
        "Unsupported encryption", "Unsupported encryption", "Unsupported security mode", "Unsupported WPA version",
        "Invalid security settings", "Security cipher rejected", "Invalid network key", "WPA handshake timed out",
        "Incompatible Wi-Fi mode", "Incompatible Wi-Fi mode", "Wi-Fi interface unavailable", "Wi-Fi service busy",
        "Operation not permitted", "Couldn’t join network",
    ]
}
