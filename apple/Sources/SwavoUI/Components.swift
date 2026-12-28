import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Creates a SwiftUI Image from encoded image data on either platform.
public func swavoImage(_ data: Data) -> Image? {
    #if canImport(UIKit)
    guard let img = UIImage(data: data) else { return nil }
    return Image(uiImage: img)
    #elseif canImport(AppKit)
    guard let img = NSImage(data: data) else { return nil }
    return Image(nsImage: img)
    #else
    return nil
    #endif
}

/// Platform image for the SWAVO wordmark shipped in SwavoUI's resource bundle.
/// Uses the light-surface artwork on light themes and the dark-surface artwork on dark themes.
public struct BrandWordmark: View {
    @Environment(\.colorScheme) private var scheme
    public init() {}
    public var body: some View {
        let name = scheme == .dark ? "swavo-wordmark-dark" : "swavo-wordmark-light"
        if let img = swavoImage(Self.png(name)) {
            img.resizable().scaledToFit().frame(height: 24)
                .accessibilityLabel("SWAVO")
        } else {
            Text("SWAVO").font(.headline).bold().foregroundColor(Brand.text)
        }
    }

    public static func png(_ name: String) -> Data {
        if let url = Bundle.module.url(forResource: name, withExtension: "png"), let d = try? Data(contentsOf: url) {
            return d
        }
        return Data()
    }
}

/// The signature SW mark. Shown in onboarding and empty states.
public struct BrandSymbol: View {
    @Environment(\.colorScheme) private var scheme
    let size: CGFloat
    public init(size: CGFloat = 44) { self.size = size }
    public var body: some View {
        let name = scheme == .dark ? "swavo-symbol-dark" : "swavo-symbol-light"
        if let img = swavoImage(BrandWordmark.png(name)) {
            img.resizable().scaledToFit().frame(width: size, height: size)
                .accessibilityLabel("SWAVO")
        } else {
            Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: size * 0.6)).foregroundColor(Brand.accent)
        }
    }
}

/// A quiet surface with a hairline border. No shadows, no gradients.
public struct Card<Content: View>: View {
    let content: Content
    public init(@ViewBuilder _ content: () -> Content) {
        self.content = content()
    }
    public var body: some View {
        content
            .padding(Brand.cardPad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Brand.radius, style: .continuous).fill(Brand.surface))
            .overlay(RoundedRectangle(cornerRadius: Brand.radius, style: .continuous).stroke(Brand.line, lineWidth: 1))
    }
}

public struct Pill: View {
    let text: String
    let color: Color
    public init(_ text: String, _ color: Color) {
        self.text = text
        self.color = color
    }
    public var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
            .foregroundColor(color)
    }
}

public struct ProgressLine: View {
    let value: Double
    public init(_ value: Double) {
        self.value = min(1, max(0, value))
    }
    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Brand.line)
                Capsule().fill(Brand.accent).frame(width: max(2, geo.size.width * value))
            }
        }
        .frame(height: 5)
        .animation(.easeOut(duration: 0.18), value: value)
    }
}

/// Shared empty / loading / error state: a mark, a short title, one sentence and an optional action.
public struct EmptyHint: View {
    let symbol: String
    let title: String
    let detail: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    public init(_ symbol: String, _ title: String, _ detail: String) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
    }
    public init(_ symbol: String, _ title: String, _ detail: String, actionTitle: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.actionTitle = actionTitle
        self.action = action
    }
    public var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .regular))
                .foregroundColor(Brand.muted)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Brand.surface))
                .overlay(Circle().stroke(Brand.line, lineWidth: 1))
            Text(title).font(.headline).foregroundColor(Brand.text)
            Text(detail).font(.callout).foregroundColor(Brand.muted)
                .multilineTextAlignment(.center).lineSpacing(2)
                .frame(maxWidth: 420)
            if let t = actionTitle, let a = action {
                Button(t, action: a).buttonStyle(.borderedProminent).tint(Brand.accent)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 16)
    }
}

/// Small uppercase section label with consistent tracking.
public struct SectionLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.9)
            .foregroundColor(Brand.muted)
    }
}

/// Page title + one-line purpose statement used at the top of each page.
public struct PageHeader: View {
    let title: String
    let detail: String
    public init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 26, weight: .bold)).foregroundColor(Brand.text)
            Text(detail).font(.callout).foregroundColor(Brand.muted).lineSpacing(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Inline feedback strip for errors, warnings and success messages.
public struct StatusBanner: View {
    let text: String
    let color: Color
    let symbol: String
    var dismiss: (() -> Void)? = nil
    public init(_ text: String, color: Color, symbol: String, dismiss: (() -> Void)? = nil) {
        self.text = text
        self.color = color
        self.symbol = symbol
        self.dismiss = dismiss
    }
    public var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundColor(color)
            Text(text).font(.callout).foregroundColor(Brand.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let d = dismiss {
                Button("Dismiss") { d() }.font(.caption).foregroundColor(Brand.muted)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Brand.radiusSmall, style: .continuous).fill(color.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: Brand.radiusSmall, style: .continuous).stroke(color.opacity(0.25), lineWidth: 1))
    }
}

/// Pairing code entry sheet used by both device lists.
public struct PairingCodeSheet: View {
    let info: PairingAnnounceInfo
    let onPair: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""

    public init(info: PairingAnnounceInfo, onPair: @escaping (String) -> Void) {
        self.info = info
        self.onPair = onPair
    }

    public var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.shield").font(.system(size: 28)).foregroundColor(Brand.accentText)
                .frame(width: 56, height: 56)
                .background(Circle().fill(Brand.accentSoft))
            Text("Pair with \(info.device.name)").font(.title3.bold()).foregroundColor(Brand.text)
            Text("Enter the 6-digit code shown on \(info.device.name). The code expires after two minutes.")
                .font(.callout).foregroundColor(Brand.muted).multilineTextAlignment(.center)
            TextField("000000", text: $code)
                #if os(iOS)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                #endif
                .font(.system(.title2, design: .monospaced))
                .multilineTextAlignment(.center)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 200)
                .onChange(of: code) { v in
                    code = String(v.filter { $0.isNumber }.prefix(6))
                }
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }
                Button("Pair") {
                    onPair(code)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.accent)
                .disabled(code.count != 6)
            }
        }
        .padding(24)
        .frame(maxWidth: 420)
        .background(Brand.bg)
    }
}
