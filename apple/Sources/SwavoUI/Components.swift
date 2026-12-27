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
public struct BrandWordmark: View {
    public init() {}
    public var body: some View {
        if let img = swavoImage(Self.png("swavo-wordmark-dark")) {
            img.resizable().scaledToFit().frame(height: 22)
        } else {
            Text("SWAVO").font(.headline).bold().foregroundColor(Brand.accent)
        }
    }

    public static func png(_ name: String) -> Data {
        if let url = Bundle.module.url(forResource: name, withExtension: "png"), let d = try? Data(contentsOf: url) {
            return d
        }
        return Data()
    }
}

public struct Card<Content: View>: View {
    let content: Content
    public init(@ViewBuilder _ content: () -> Content) {
        self.content = content()
    }
    public var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.10)))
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
            .background(Capsule().fill(color.opacity(0.16)))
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
                Capsule().fill(Color.gray.opacity(0.22))
                Capsule().fill(Brand.accent).frame(width: max(2, geo.size.width * value))
            }
        }
        .frame(height: 6)
    }
}

public struct EmptyHint: View {
    let symbol: String
    let title: String
    let detail: String
    public init(_ symbol: String, _ title: String, _ detail: String) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
    }
    public var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundColor(Brand.accent.opacity(0.7))
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }
}

/// Pairing code entry + result banner used by both device lists.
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
            Image(systemName: "lock.shield").font(.system(size: 32)).foregroundColor(Brand.accent)
            Text("Pair with \(info.device.name)").font(.title3.bold())
            Text("Enter the 6-digit code shown on \(info.device.name). The code expires after two minutes.")
                .font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center)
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
            HStack {
                Button("Cancel") { dismiss() }
                Button("Pair") {
                    onPair(code)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(code.count != 6)
            }
        }
        .padding(22)
        .frame(maxWidth: 420)
    }
}
