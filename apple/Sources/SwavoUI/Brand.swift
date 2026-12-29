import SwiftUI
import SwavoCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// SWAVO design tokens shared by the macOS and iOS apps. See docs/design.md.
/// The palette is warm paper and ink with one orange signal colour; every token adapts
/// between light and dark appearances.
public enum Brand {
    #if canImport(UIKit)
    private static func dyn(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
    #elseif canImport(AppKit)
    private static func dyn(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let darkMode = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = darkMode ? dark : light
            return NSColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
    #else
    private static func dyn(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(red: light.0, green: light.1, blue: light.2)
    }
    #endif

    // Surfaces
    public static let bg = dyn((0.957, 0.937, 0.902), (0.071, 0.071, 0.071))          // #F4EFE6 / #121212
    public static let surface = dyn((0.984, 0.973, 0.949), (0.106, 0.102, 0.094))     // #FBF8F2 / #1B1A18
    public static let raised = dyn((1.0, 1.0, 1.0), (0.145, 0.139, 0.129))            // inputs / elevated
    public static let line = dyn((0.878, 0.847, 0.784), (0.208, 0.196, 0.176))        // #E0D8C8 / #353228

    // Text
    public static let text = dyn((0.071, 0.071, 0.071), (0.961, 0.941, 0.902))        // ink / paper
    public static let muted = dyn((0.42, 0.396, 0.36), (0.678, 0.647, 0.604))         // #6B655C / #ADA59A

    // Signal colours. Accent is for fills and large marks; accentText is for small text.
    public static let accent = dyn((0.91, 0.28, 0.10), (1.0, 0.42, 0.24))
    public static let accentText = dyn((0.72, 0.23, 0.07), (1.0, 0.55, 0.38))
    public static let accentSoft = dyn((0.91, 0.28, 0.10), (1.0, 0.42, 0.24)).opacity(0.12)
    public static let ok = dyn((0.12, 0.48, 0.30), (0.35, 0.80, 0.55))
    public static let warn = dyn((0.60, 0.39, 0.0), (0.95, 0.69, 0.28))
    public static let bad = dyn((0.70, 0.15, 0.12), (0.98, 0.47, 0.42))

    // Liquid Interface (docs/design.md): glass belongs on functional layers (sidebar, toast,
    // popovers); content stays on regular surfaces. Ambient colours sit behind the glass.
    public static let glass = dyn((0.988, 0.984, 0.965), (0.145, 0.137, 0.125))
    public static let glassStroke = dyn((1.0, 1.0, 1.0), (0.35, 0.33, 0.30))
    public static let ambientA = dyn((0.976, 0.894, 0.824), (0.165, 0.129, 0.110))
    public static let ambientB = dyn((0.945, 0.914, 0.871), (0.102, 0.106, 0.133))
    public static var ambientGradient: LinearGradient {
        LinearGradient(colors: [ambientA, bg, ambientB], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // Geometry
    public static let radius: CGFloat = 16
    public static let radiusSmall: CGFloat = 8
    public static let pagePad: CGFloat = 20
    public static let cardPad: CGFloat = 18

    public static let wordmarkName = "swavo-wordmark-light"
    public static let symbolName = "swavo-symbol-light"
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
    case TransferStatus.ACTIVE, TransferStatus.QUEUED, TransferStatus.PAUSED: return Brand.accentText
    case TransferStatus.FAILED: return Brand.bad
    case TransferStatus.PARTIAL: return Brand.warn
    default: return Brand.muted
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
