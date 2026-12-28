import SwiftUI
import SwavoCore

/// Gallery tab: browse a paired device's photo gallery and screenshots, view thumbnails and
/// pull selected items. Nothing is fetched until the user selects items.
public struct GalleryView: View {
    @EnvironmentObject var app: AppModel
    @State private var peerId = ""
    @State private var items: [GalleryItem] = []
    @State private var total = 0
    @State private var query = ""
    @State private var selected: Set<String> = []
    @State private var thumbs: [String: Data] = [:]
    @State private var loading = false
    @State private var errorText: String?
    @State private var note: String?

    public init() {}

    private var peers: [PeerRecord] { app.peers }
    private let columns = [GridItem(.adaptive(minimum: 124), spacing: 12)]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader("Gallery", "Browse a paired device's photos and videos. Nothing is downloaded until you pick it.")

                if peers.isEmpty {
                    Card {
                        EmptyHint("photo.on.rectangle", "Pair a device first",
                                  "Open Devices to pair your phone, Mac or PC. Then its photos show up here.")
                    }
                } else {
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            peerPicker
                            HStack(spacing: 8) {
                                TextField("Search by name", text: $query)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { load(reset: true) }
                                Button {
                                    load(reset: true)
                                } label: {
                                    Label("Search", systemImage: "magnifyingglass")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Brand.accent)
                                .disabled(peerId.isEmpty || loading)
                            }
                        }
                    }
                }
                if let e = errorText { StatusBanner(e, color: Brand.bad, symbol: "exclamationmark.triangle.fill") }
                if let n = note { StatusBanner(n, color: Brand.ok, symbol: "checkmark.circle.fill") }

                if loading && items.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading gallery…").font(.callout).foregroundColor(Brand.muted)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 28)
                } else if items.isEmpty && !peers.isEmpty {
                    Card {
                        EmptyHint("photo.on.rectangle", "No gallery items",
                                  "Choose a connected device and search. The device decides which photos it shares and can ask for permission first.")
                    }
                } else if !items.isEmpty {
                    HStack {
                        Text("\(items.count) of \(total) \(total == 1 ? "item" : "items")")
                            .font(.caption).foregroundColor(Brand.muted)
                        Spacer()
                        if !selected.isEmpty {
                            Text("\(selected.count) selected").font(.caption.weight(.semibold)).foregroundColor(Brand.accentText)
                        }
                    }
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(items, id: \.id) { item in
                            GalleryCell(item: item, thumb: thumbs[item.id], selected: selected.contains(item.id))
                                .onTapGesture {
                                    if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
                                }
                                .onAppear { loadThumb(item.id) }
                        }
                    }
                    if items.count < total {
                        Button("Load more") { load(reset: false) }
                            .frame(maxWidth: .infinity)
                            .buttonStyle(.bordered)
                    }
                    Card {
                        HStack(spacing: 10) {
                            Button {
                                let ids = items.map { $0.id }.filter { selected.contains($0) }
                                note = nil
                                app.pullGallery(peerId: peerId, ids: ids) { tid in
                                    note = tid != nil ? "Requested \(ids.count) \(ids.count == 1 ? "item" : "items"). They arrive in Transfers." : "Could not start the transfer"
                                    if tid != nil { selected = [] }
                                }
                            } label: {
                                Label("Pull selected (\(selected.count))", systemImage: "arrow.down.to.line")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Brand.accent)
                            .disabled(selected.isEmpty || peerId.isEmpty)
                            Spacer()
                            Button("Clear selection") { selected = [] }
                                .buttonStyle(.bordered)
                                .disabled(selected.isEmpty)
                        }
                    }
                }

                screenshotNotices
            }
            .padding(.horizontal, Brand.pagePad)
            .padding(.vertical, 18)
        }
        .onAppear { ensurePeer() }
        .onChange(of: app.peers.count) { _ in ensurePeer() }
    }

    private var peerPicker: some View {
        Group {
            Picker("Browse gallery on", selection: $peerId) {
                Text("Choose device…").tag("")
                ForEach(peers, id: \.deviceId) { p in
                    Text("\(p.name) (\(p.platform))").tag(p.deviceId)
                }
            }
            .onChange(of: peerId) { v in
                if !v.isEmpty { load(reset: true) }
            }
        }
    }

    private var screenshotNotices: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Screenshots announced by your devices")
            if app.screenshots.isEmpty {
                Card {
                    EmptyHint("camera.viewfinder", "No screenshots announced",
                              "When a paired phone or computer takes a screenshot, it announces it here. You decide whether to request it.")
                }
            } else {
                ForEach(app.screenshots) { ev in
                    Card {
                        HStack(spacing: 10) {
                            Image(systemName: "camera.viewfinder").foregroundColor(Brand.accentText)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ev.notice.name).font(.callout).foregroundColor(Brand.text)
                                Text("\(ev.peerName) · \(fmtBytes(ev.notice.size)) · \(fmtTime(ev.notice.mtime))")
                                    .font(.caption2).foregroundColor(Brand.muted)
                            }
                            Spacer(minLength: 8)
                            Button("Request") {
                                let tid = app.requestScreenshot(peerId: ev.peerId, notice: ev.notice)
                                note = tid != nil ? "Screenshot requested. It arrives in Transfers and the Screenshots folder." : "Could not request the screenshot"
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Brand.accent)
                        }
                    }
                }
            }
        }
    }

    private func ensurePeer() {
        if peerId.isEmpty, let first = peers.first {
            peerId = first.deviceId
            load(reset: true)
        }
    }

    private func load(reset: Bool) {
        guard !peerId.isEmpty else { return }
        loading = true
        errorText = nil
        let offset = reset ? 0 : items.count
        app.loadGallery(peerId: peerId, offset: offset, query: query) { page in
            loading = false
            guard let p = page else {
                errorText = "Gallery unavailable. Check that the device is connected and allowed SWAVO to access its photos."
                return
            }
            if reset {
                items = p.items
                selected = []
                thumbs = [:]
            } else {
                items += p.items
            }
            total = p.total
        }
    }

    private func loadThumb(_ id: String) {
        if thumbs[id] != nil { return }
        let pid = peerId
        app.loadThumb(peerId: pid, mediaId: id) { data in
            if let d = data { thumbs[id] = d }
        }
    }
}

struct GalleryCell: View {
    let item: GalleryItem
    let thumb: Data?
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.line.opacity(0.55))
                if let d = thumb, let img = swavoImage(d) {
                    img.resizable().scaledToFill().clipped()
                } else {
                    Image(systemName: item.kind == "video" ? "video" : "photo")
                        .font(.title2).foregroundColor(Brand.muted)
                }
                if item.kind == "video" {
                    Image(systemName: "play.circle.fill").font(.title2).foregroundColor(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.35), radius: 2)
                }
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3).foregroundColor(Brand.accent)
                        .padding(4)
                        .background(Circle().fill(Color.white))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(5)
                }
            }
            .frame(height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(selected ? Brand.accent : Brand.line, lineWidth: selected ? 2 : 1))
            Text(item.name).font(.caption2.weight(.medium)).foregroundColor(Brand.text).lineLimit(1)
            Text(item.size > 0 ? fmtBytes(item.size) : (item.kind == "video" ? "video" : "photo"))
                .font(.caption2).foregroundColor(Brand.muted)
        }
    }
}
