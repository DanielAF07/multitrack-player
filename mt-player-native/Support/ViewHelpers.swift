import AppKit
import Foundation

var isTextInputFocused: Bool {
    guard let responder = NSApp.keyWindow?.firstResponder else { return false }
    return responder is NSTextView || responder is NSTextField
}

func formatTime(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite else { return "00:00" }
    let totalSeconds = Int(seconds.rounded(.down))
    return String(format: "%02d:%02d", totalSeconds / 60, totalSeconds % 60)
}
