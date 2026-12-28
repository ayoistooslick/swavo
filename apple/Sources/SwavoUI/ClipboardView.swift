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
            VStack(alignment: .leading, spacing: 16) {
                PageHeader("Clipboard", "Text, shared both ways — only when you turn it on.")

                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Clipboard sync").font(.headline).foregroundColor(Brand.text)
                                Text(syncOn.wrappedValue ? "On" : "Off")
                                    .font(.caption).foregroundColor(syncOn.wrappedValue ? Brand.ok : Brand.muted)
                            }
                            Spacer()
                            Toggle("", isOn: syncOn).labelsHidden()
                        }
                        Divider().overlay(Brand.line)
                        Text("Clipboard text is sent only to your paired, connected devices. Short numeric codes and text containing password, OTP or seed words are never sent or accepted.")
                            .font(.callout).foregroundColor(Brand.muted).lineSpacing(2)
                        Toggle("Keep clipboard history (last 60)", isOn: historyOn).font(.callout)
                        #if os(iOS)
                        Text("iOS does not let apps watch the clipboard in the background. Use “Send current clipboard” or type below. Incoming text is copied to the iOS clipboard while SWAVO is open.")
                            .font(.caption).foregroundColor(Brand.muted)
                        #else
                        Text("While SWAVO is running, new clipboard text is sent automatically when sync is on and a device is connected.")
                            .font(.caption).foregroundColor(Brand.muted)
                        #endif
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel("Send text")
                        TextEditor(text: $draft)
                            .frame(minHeight: 74, maxHeight: 130)
                            .font(.body)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: Brand.radiusSmall).fill(Brand.raised))
                            .overlay(RoundedRectangle(cornerRadius: Brand.radiusSmall).stroke(Brand.line, lineWidth: 1))
                        HStack(spacing: 8) {
                            Button {
                                guard let text = app.onReadClipboard?(), !text.isEmpty else {
                                    note = "The clipboard is empty"
                                    return
                                }
                                note = app.sendClipboard(text) ? nil : "Not sent: sync is off, the text looks sensitive, or no device is connected"
                            } label: {
                                Label("Send current clipboard", systemImage: "doc.on.clipboard")
                            }
                            .buttonStyle(.bordered)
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
                            .tint(Brand.accent)
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Spacer()
                        }
                        .font(.callout)
                        if let n = note {
                            StatusBanner(n, color: Brand.warn, symbol: "exclamationmark.triangle.fill")
                        }
                    }
                }

                HStack {
                    SectionLabel("History")
                    Spacer()
                    Button("Clear history") { app.clearClipboardHistory() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundColor(Brand.muted)
                        .disabled(app.clips.isEmpty)
                }
                if app.clips.isEmpty {
                    Card {
                        EmptyHint("doc.on.clipboard", "No clipboard items",
                                  "Text you send or receive appears here with its direction and source.")
                    }
                } else {
                    ForEach(app.clips, id: \.id) { c in
                        Card {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: c.direction == "in" ? "arrow.down.left.circle.fill" : "arrow.up.right.circle.fill")
                                        .foregroundColor(c.direction == "in" ? Brand.ok : Brand.accentText)
                                    Text(c.direction == "in" ? "From \(c.from)" : "Sent from this device")
                                        .font(.caption.weight(.semibold)).foregroundColor(Brand.text)
                                    Spacer()
                                    Text(fmtTime(c.ts)).font(.caption2).foregroundColor(Brand.muted)
                                    Button("Copy") {
                                        app.onCopyText?(c.text)
                                        note = "Copied"
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.caption)
                                    .foregroundColor(Brand.accentText)
                                }
                                Text(c.text).font(.callout).foregroundColor(Brand.text).lineLimit(4)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Brand.pagePad)
            .padding(.vertical, 18)
        }
    }
}
