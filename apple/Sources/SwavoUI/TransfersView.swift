import SwiftUI
import SwavoCore

/// Transfers tab: pending incoming offers, active transfers with progress and history.
public struct TransfersView: View {
    @EnvironmentObject var app: AppModel

    public init() {}

    private var ordered: [TransferRecord] {
        Array(app.transfers.reversed())
    }

    private var activeCount: Int {
        ordered.filter {
            $0.status == TransferStatus.ACTIVE || $0.status == TransferStatus.QUEUED || $0.status == TransferStatus.PAUSED
        }.count
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader("Transfers",
                           activeCount > 0 ? "\(activeCount) moving now · \(ordered.count) in history"
                                           : "Files, photos and screenshots you send or receive appear here.")

                if !app.offers.isEmpty {
                    SectionLabel("Waiting for your answer")
                    ForEach(app.offers, id: \.id) { offer in
                        Card {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Image(systemName: "tray.and.arrow.down.fill").foregroundColor(Brand.warn)
                                    Text("\(offer.peerName) wants to send \(offer.items.count) \(offer.items.count == 1 ? "item" : "items")")
                                        .font(.headline).foregroundColor(Brand.text)
                                    Spacer(minLength: 8)
                                    Text(fmtBytes(offer.totalBytes)).font(.caption).foregroundColor(Brand.muted)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(offer.items.prefix(6), id: \.index) { it in
                                        Text("\(it.relPath) · \(fmtBytes(it.size))")
                                            .font(.caption).foregroundColor(Brand.muted).lineLimit(1)
                                    }
                                    if offer.items.count > 6 {
                                        Text("+ \(offer.items.count - 6) more")
                                            .font(.caption).foregroundColor(Brand.muted)
                                    }
                                }
                                HStack(spacing: 8) {
                                    Button("Accept") { app.accept(offer) }
                                        .buttonStyle(.borderedProminent).tint(Brand.accent)
                                    Button("Decline") { app.reject(offer) }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }

                SectionLabel("History")
                if ordered.isEmpty {
                    Card {
                        EmptyHint("arrow.up.arrow.down", "Nothing transferred yet",
                                  "Send files from Devices, drag them onto the window on macOS, or use the share sheet on iPhone and iPad.")
                    }
                } else {
                    ForEach(ordered, id: \.id) { rec in
                        TransferRow(record: rec)
                    }
                }
            }
            .padding(.horizontal, Brand.pagePad)
            .padding(.vertical, 18)
        }
    }
}

public struct TransferRow: View {
    @EnvironmentObject var app: AppModel
    let record: TransferRecord

    public init(record: TransferRecord) {
        self.record = record
    }

    private var isActive: Bool {
        record.status == TransferStatus.ACTIVE || record.status == TransferStatus.QUEUED || record.status == TransferStatus.PAUSED
    }

    private var canRetry: Bool {
        record.status == TransferStatus.FAILED || record.status == TransferStatus.PARTIAL || record.status == TransferStatus.CANCELLED
    }

    private var statusTitle: String {
        switch record.status {
        case TransferStatus.DONE: return "Done"
        case TransferStatus.ACTIVE: return "Moving"
        case TransferStatus.QUEUED: return "Waiting"
        case TransferStatus.PAUSED: return "Paused"
        case TransferStatus.FAILED: return "Failed"
        case TransferStatus.CANCELLED: return "Cancelled"
        case TransferStatus.PARTIAL: return "Partial"
        default: return record.status
        }
    }

    public var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Image(systemName: record.direction == "out" ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(record.direction == "out" ? Brand.accentText : Brand.ok)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(record.direction == "out" ? "To" : "From") \(record.peerName)")
                            .font(.headline).foregroundColor(Brand.text)
                        Text("\(record.kind) · \(record.items.count) \(record.items.count == 1 ? "item" : "items") · \(fmtTime(record.createdAt))")
                            .font(.caption).foregroundColor(Brand.muted)
                    }
                    Spacer(minLength: 8)
                    Pill(statusTitle, transferStatusColor(record.status))
                }
                if record.totalBytes > 0 {
                    ProgressLine(Double(record.transferredBytes) / Double(max(1, record.totalBytes)))
                }
                HStack {
                    Text("\(fmtBytes(record.transferredBytes)) of \(fmtBytes(record.totalBytes))")
                        .font(.caption).foregroundColor(Brand.muted)
                    Spacer()
                    if isActive {
                        Button("Cancel") { app.cancel(record.id) }
                            .buttonStyle(.borderless).font(.caption).foregroundColor(Brand.bad)
                    }
                    if canRetry {
                        Button("Retry") { app.retry(record.id) }
                            .buttonStyle(.borderless).font(.caption).foregroundColor(Brand.accentText)
                    }
                }
                if !record.error.isEmpty {
                    Text(record.error).font(.caption).foregroundColor(Brand.bad)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(record.items, id: \.index) { it in
                            HStack(spacing: 6) {
                                Image(systemName: itemSymbol(it.status))
                                    .foregroundColor(transferStatusColor(it.status))
                                    .font(.caption)
                                Text(it.relPath).font(.caption).foregroundColor(Brand.text).monospaced().lineLimit(1)
                                Spacer()
                                Text(it.status).font(.caption2).foregroundColor(Brand.muted)
                                Text(fmtBytes(it.size)).font(.caption2).foregroundColor(Brand.muted)
                            }
                            if !it.error.isEmpty {
                                Text(it.error).font(.caption2).foregroundColor(Brand.bad)
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("\(record.items.count) \(record.items.count == 1 ? "item" : "items")")
                        .font(.caption.weight(.semibold)).foregroundColor(Brand.muted)
                }
            }
        }
    }

    private func itemSymbol(_ status: String) -> String {
        switch status {
        case ItemStatus.DONE: return "checkmark.circle.fill"
        case ItemStatus.SKIPPED: return "arrow.uturn.forward.circle"
        case ItemStatus.FAILED: return "xmark.octagon.fill"
        case ItemStatus.ACTIVE: return "arrow.down.circle"
        case ItemStatus.CANCELLED: return "slash.circle"
        default: return "circle"
        }
    }
}
