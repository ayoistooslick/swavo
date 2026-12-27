import SwiftUI
import SwavoCore

/// Clipboard tab: opt-in text clipboard sync with history. Sensitive strings (passwords,
/// one-time codes, card codes) are blocked by the core filter on both sides.
public struct ClipboardView: View {
    @EnvironmentObject var app: AppModel
    @State private var draft = ""
    @State private var note: String?

    public init() {}

    private var syncOn: Binding<Bool> {
        Binding(
            get: { app.settings.clipboardEnabled },
            set: { v in app.updateSettings { $0.clipboardEnabled = v } }
        )
    }

    private var historyOn: Binding<Bool> {
        Binding(
            get: { app.settings.clipboardHistoryEnabled },
            set: { v in app.updateSettings { $0.clipboardHistoryEnabled = v } }
        )
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Clipboard sync", isOn: syncOn).font(.headline)
                        Text("Clipboard text is sent only to your paired, connected devices and only when this is on. Short numeric codes and text containing password/OTP/seed words are never sent or accepted.")
                            .font(.caption).foregroundColor(.secondary)
                        Toggle("Keep clipboard history (last 60)", isOn: historyOn).font(.callout)
                        #if os(iOS)
                        Text("iOS does not let apps watch the clipboard in the background. Use “Send current clipboard” or type below to send; incoming clipboard text is copied to the iOS clipboard automatically while SWAVO is open.")
                            .font(.caption).foregroundColor(.secondary)
                        #else
                        Text("While SWAVO is running, new clipboard text is sent automatically when this is on and at least one device is connected.")
                            .font(.caption).foregroundColor(.secondary)
                        #endif
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("SEND TEXT").font(.caption.weight(.bold)).foregroundColor(.secondary)
                        TextEditor(text: $draft)
                            .frame(minHeight: 70, maxHeight: 120)
                            .font(.body)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3)))
                        HStack {
                            Button {
                                guard let text = app.onReadClipboard?(), !text.isEmpty else {
                                    note = "The clipboard is empty"
                                    return
                                }
                                note = app.sendClipboard(text) ? nil : "Not sent: sync is off, the text looks sensitive, or no device is connected"
                            } label: {
                                Label("Send current clipboard", systemImage: "doc.on.clipboard")
                            }
                            Button("Send typed text") {
                                let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !text.isEmpty else { return }
                                if app.sendClipboard(text) {
                                    draft = ""
                                    note = nil
                                } else {
                                    note = "Not sent: sync is off, the text looks sensitive, or no device is connected"
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Spacer()
                        }
                        .font(.callout)
                        if let n = note { Text(n).font(.caption).foregroundColor(Brand.warn) }
                    }
                }

                HStack {
                    Text("HISTORY").font(.caption.weight(.bold)).foregroundColor(.secondary)
                    Spacer()
                    Button("Clear history") { app.clearClipboardHistory() }
                        .font(.caption)
                        .disabled(app.clips.isEmpty)
                }
                if app.clips.isEmpty {
                    EmptyHint("doc.on.clipboard", "No clipboard items",
                              "Clipboard items you send or receive appear here with their direction and source.")
                } else {
                    ForEach(app.clips, id: \.id) { c in
                        Card {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Image(systemName: c.direction == "in" ? "arrow.down.left.circle.fill" : "arrow.up.right.circle.fill")
                                        .foregroundColor(c.direction == "in" ? Brand.ok : Brand.accent)
                                    Text(c.direction == "in" ? "From \(c.from)" : "Sent from this device")
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Text(fmtTime(c.ts)).font(.caption2).foregroundColor(.secondary)
                                    Button("Copy") {
                                        app.onCopyText?(c.text)
                                        note = "Copied"
                                    }
                                    .font(.caption)
                                }
                                Text(c.text).font(.callout).lineLimit(4)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}
