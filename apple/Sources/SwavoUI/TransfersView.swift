import SwiftUI
import SwavoCore

/// Transfers tab: pending incoming offers, active transfers with progress and history.
public struct TransfersView: View {
    @EnvironmentObject var app: AppModel

    public init() {}

    private var ordered: [TransferRecord] {
        Array(app.transfers.reversed())
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !app.offers.isEmpty {
                    Text("INCOMING OFFERS").font(.caption.weight(.bold)).foregroundColor(.secondary)
                    ForEach(app.offers, id: \.id) { offer in
                        Card {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: "tray.and.arrow.down.fill").foregroundColor(Brand.warn)
                                    Text("\(offer.peerName) wants to send \(offer.items.count) item(s)")
                                        .font(.headline)
                                    Spacer()
                                    Text(fmtBytes(offer.totalBytes)).font(.caption).foregroundColor(.secondary)
                                }
                                ForEach(offer.items, id: \.index) { it in
                                    Text("\(it.relPath) · \(fmtBytes(it.size))")
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                HStack {
                                    Button("Accept") { app.accept(offer) }.buttonStyle(.borderedProminent)
                                    Button("Decline") { app.reject(offer) }
                                }
                            }
                        }
                    }
                }

                Text("TRANSFERS").font(.caption.weight(.bold)).foregroundColor(.secondary)
                if ordered.isEmpty {
                    EmptyHint("arrow.up.arrow.down.circle", "Nothing transferred yet",
                              "Send files from the Devices tab, drag files onto the drop zone, or use the share sheet on iPhone and iPad.")
                } else {
                    ForEach(ordered, id: \.id) { rec in
                        TransferRow(record: rec)
                    }
                }
            }
            .padding(16)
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

    public var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: record.direction == "out" ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .foregroundColor(record.direction == "out" ? Brand.accent : Brand.ok)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(record.direction == "out" ? "To" : "From") \(record.peerName)")
                            .font(.headline)
                        Text("\(record.kind) · \(record.items.count) item(s) · \(fmtTime(record.createdAt))")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Pill(record.status, transferStatusColor(record.status))
                }
                if record.totalBytes > 0 {
                    ProgressLine(Double(record.transferredBytes) / Double(max(1, record.totalBytes)))
                }
                HStack {
                    Text("\(fmtBytes(record.transferredBytes)) of \(fmtBytes(record.totalBytes))")
                        .font(.caption).foregroundColor(.secondary)
                    Spacer()
                    if isActive {
                        Button("Cancel") { app.cancel(record.id) }.font(.caption)
                    }
                    if canRetry {
                        Button("Retry") { app.retry(record.id) }.font(.caption)
                    }
                }
                if !record.error.isEmpty {
                    Text(record.error).font(.caption).foregroundColor(Brand.bad)
                }
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(record.items, id: \.index) { it in
                            HStack(spacing: 6) {
                                Image(systemName: itemSymbol(it.status))
                                    .foregroundColor(transferStatusColor(it.status))
                                    .font(.caption)
                                Text(it.relPath).font(.caption).monospaced()
                                Spacer()
                                Text(it.status).font(.caption2).foregroundColor(.secondary)
                                Text(fmtBytes(it.size)).font(.caption2).foregroundColor(.secondary)
                            }
                            if !it.error.isEmpty {
                                Text(it.error).font(.caption2).foregroundColor(Brand.bad)
                            }
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("Items").font(.caption.weight(.semibold))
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
