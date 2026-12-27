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
    private let columns = [GridItem(.adaptive(minimum: 118), spacing: 10)]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                peerPicker
                HStack {
                    TextField("Search by name", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { load(reset: true) }
                    Button {
                        load(reset: true)
                    } label: {
                        Label("Search", systemImage: "magnifyingglass")
                    }
                    .disabled(peerId.isEmpty || loading)
                }
                if let e = errorText { Text(e).font(.callout).foregroundColor(Brand.bad) }
                if let n = note { Text(n).font(.callout).foregroundColor(Brand.accent) }
                if loading && items.isEmpty {
                    ProgressView("Loading gallery…").frame(maxWidth: .infinity).padding()
                } else if items.isEmpty {
                    EmptyHint("photo.on.rectangle", "No gallery items",
                              "Pick a connected device, then search. The device decides which photos and videos it shares and can ask for permission first.")
                } else {
                    Text("\(items.count) of \(total) item(s)").font(.caption).foregroundColor(.secondary)
                    LazyVGrid(columns: columns, spacing: 10) {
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
                    }
                    HStack {
                        Button {
                            let ids = items.map { $0.id }.filter { selected.contains($0) }
                            note = nil
                            app.pullGallery(peerId: peerId, ids: ids) { tid in
                                note = tid != nil ? "Requested \(ids.count) item(s). They arrive in Transfers." : "Could not start the transfer"
                                if tid != nil { selected = [] }
                            }
                        } label: {
                            Label("Pull selected (\(selected.count))", systemImage: "arrow.down.to.line")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(selected.isEmpty || peerId.isEmpty)
                        Spacer()
                        Button("Clear selection") { selected = [] }.disabled(selected.isEmpty)
                    }
                }

                screenshotNotices
            }
            .padding(16)
        }
        .onAppear { ensurePeer() }
        .onChange(of: app.peers.count) { _ in ensurePeer() }
    }

    private var peerPicker: some View {
        Group {
            if peers.isEmpty {
                Text("Pair a device first (Devices tab).").font(.callout).foregroundColor(.secondary)
            } else {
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
    }

    private var screenshotNotices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SCREENSHOTS ANNOUNCED BY YOUR DEVICES").font(.caption.weight(.bold)).foregroundColor(.secondary)
            if app.screenshots.isEmpty {
                Text("When a paired phone or computer takes a screenshot, it announces it here. You decide whether to request it.")
                    .font(.caption).foregroundColor(.secondary)
            } else {
                ForEach(app.screenshots) { ev in
                    Card {
                        HStack(spacing: 8) {
                            Image(systemName: "camera.viewfinder").foregroundColor(Brand.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ev.notice.name).font(.callout)
                                Text("\(ev.peerName) · \(fmtBytes(ev.notice.size)) · \(fmtTime(ev.notice.mtime))")
                                    .font(.caption2).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("Request") {
                                let tid = app.requestScreenshot(peerId: ev.peerId, notice: ev.notice)
                                note = tid != nil ? "Screenshot requested. It arrives in Transfers and the Screenshots folder." : "Could not request the screenshot"
                            }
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
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.16))
                if let d = thumb, let img = swavoImage(d) {
                    img.resizable().scaledToFill().clipped()
                } else {
                    Image(systemName: item.kind == "video" ? "video" : "photo")
                        .font(.title2).foregroundColor(.secondary)
                }
                if item.kind == "video" {
                    Image(systemName: "play.circle.fill").font(.title2).foregroundColor(.white.opacity(0.9))
                }
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3).foregroundColor(Brand.accent)
                        .padding(4)
                        .background(Circle().fill(Color.white))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(4)
                }
            }
            .frame(height: 110)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Brand.accent : Color.clear, lineWidth: 2))
            Text(item.name).font(.caption2).lineLimit(1)
            Text(item.size > 0 ? fmtBytes(item.size) : (item.kind == "video" ? "video" : "photo"))
                .font(.caption2).foregroundColor(.secondary)
        }
    }
}
