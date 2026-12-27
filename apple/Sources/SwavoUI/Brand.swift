import SwiftUI
import SwavoCore

/// SWAVO brand constants shared by the macOS and iOS apps. Colours match the logo in brand/.
public enum Brand {
    public static let accent = Color(red: 0.16, green: 0.45, blue: 0.98)
    public static let accentSoft = Color(red: 0.16, green: 0.45, blue: 0.98).opacity(0.14)
    public static let ok = Color(red: 0.13, green: 0.68, blue: 0.38)
    public static let warn = Color(red: 0.90, green: 0.57, blue: 0.10)
    public static let bad = Color(red: 0.86, green: 0.25, blue: 0.24)
    public static let wordmarkName = "swavo-wordmark-dark"
    public static let symbolName = "swavo-symbol-dark"
}

/// Formats a byte count the way the other SWAVO clients do.
public func fmtBytes(_ n: Int64) -> String {
    if n < 1024 { return "\(n) B" }
    let units = ["KB", "MB", "GB", "TB"]
    var v = Double(n) / 1024.0
    var i = 0
    while v >= 1024.0 && i < units.count - 1 {
        v /= 1024.0
        i += 1
    }
    return String(format: v >= 100 ? "%.0f %@" : "%.1f %@", v, units[i])
}

/// SF Symbol for a SWAVO platform id.
public func platformSymbol(_ platform: String) -> String {
    switch platform {
    case "macos": return "laptopcomputer"
    case "ios": return "iphone"
    case "ipados": return "ipad"
    case "android": return "phone"
    case "windows": return "desktopcomputer"
    default: return "circle.grid.2x2"
    }
}

public func transferStatusColor(_ status: String) -> Color {
    switch status {
    case TransferStatus.DONE: return Brand.ok
    case TransferStatus.ACTIVE, TransferStatus.QUEUED, TransferStatus.PAUSED: return Brand.accent
    case TransferStatus.FAILED: return Brand.bad
    case TransferStatus.PARTIAL: return Brand.warn
    default: return Color.secondary
    }
}

public func kindSymbol(_ kind: String) -> String {
    switch kind {
    case "move": return "arrow.left.arrow.right.square"
    case "gallery": return "photo.on.rectangle"
    case "screenshot": return "camera.viewfinder"
    default: return "doc.on.doc"
    }
}

public func fmtTime(_ ms: Int64) -> String {
    let d = Date(timeIntervalSince1970: Double(ms) / 1000.0)
    let f = DateFormatter()
    f.dateStyle = .short
    f.timeStyle = .short
    return f.string(from: d)
}
