import SwiftUI
import SwavoCore

/// SWAVO MOVE tab: pick categories on a paired device (photos, videos, documents, …), select
/// items and copy them to this device. Originals stay where they are.
public struct MoveView: View {
    @EnvironmentObject var app: AppModel
    @State private var peerId = ""
    @State private var categories: [MoveCategory] = []
    @State private var categoryId = ""
    @State private var items: [MoveItem] = []
    @State private var total = 0
    @State private var selected: Set<String> = []
    @State private var loadingCats = false
    @State private var loadingItems = false
    @State private var errorText: String?
    @State private var note: String?

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("SWAVO MOVE copies the items you select from the other device to this one. Nothing is deleted on the other device.")
                    .font(.callout).foregroundColor(.secondary)

                if app.peers.isEmpty {
                    EmptyHint("arrow.left.arrow.right.square", "Pair a device first",
                              "SWAVO MOVE works with your paired Android, Windows, macOS, iPhone and iPad devices.")
                } else {
                    Picker("Move from", selection: $peerId) {
                        Text("Choose device…").tag("")
                        ForEach(app.peers, id: \.deviceId) { p in
                            Text("\(p.name) (\(p.platform))").tag(p.deviceId)
                        }
                    }
                    .onChange(of: peerId) { v in
                        categories = []
                        items = []
                        categoryId = ""
                        selected = []
                        if !v.isEmpty { loadCategories() }
                    }
                }

                if let e = errorText { Text(e).font(.callout).foregroundColor(Brand.bad) }
                if let n = note { Text(n).font(.callout).foregroundColor(Brand.accent) }

                if loadingCats {
                    ProgressView("Reading categories…").frame(maxWidth: .infinity).padding()
                } else if !categories.isEmpty {
                    Text("CATEGORIES").font(.caption.weight(.bold)).foregroundColor(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(categories, id: \.id) { cat in
                                Button {
                                    categoryId = cat.id
                                    selected = []
                                    loadItems(reset: true)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(cat.title).font(.callout.weight(.semibold))
                                        Text("\(cat.count) · \(fmtBytes(cat.bytes))").font(.caption2).foregroundColor(.secondary)
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(RoundedRectangle(cornerRadius: 10)
                                        .fill(categoryId == cat.id ? Brand.accentSoft : Color.gray.opacity(0.12)))
                                    .overlay(RoundedRectangle(cornerRadius: 10)
                                        .stroke(categoryId == cat.id ? Brand.accent : Color.clear, lineWidth: 1.5))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if loadingItems {
                    ProgressView("Reading items…").frame(maxWidth: .infinity).padding()
                } else if !items.isEmpty {
                    Text("\(items.count) of \(total) item(s) in this category").font(.caption).foregroundColor(.secondary)
                    ForEach(items, id: \.id) { it in
                        Button {
                            if selected.contains(it.id) { selected.remove(it.id) } else { selected.insert(it.id) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: selected.contains(it.id) ? "checkmark.square.fill" : "square")
                                    .foregroundColor(selected.contains(it.id) ? Brand.accent : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(it.name).font(.callout).lineLimit(1)
                                    Text(it.relPath).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(it.size > 0 ? fmtBytes(it.size) : "—").font(.caption2).foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                    if items.count < total {
                        Button("Load more") { loadItems(reset: false) }.frame(maxWidth: .infinity)
                    }
                    Button {
                        let refs = items.filter { selected.contains($0.id) }.map { MoveRef(categoryId, $0.id) }
                        note = nil
                        app.pullMove(peerId: peerId, refs: refs) { tid in
                            note = tid != nil ? "Moving \(refs.count) item(s). They arrive in Transfers." : "Could not start SWAVO MOVE"
                            if tid != nil {
                                selected = []
                                loadCategories()
                            }
                        }
                    } label: {
                        Label("Move selected to this device (\(selected.count))", systemImage: "arrow.down.to.line")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty || categoryId.isEmpty)
                }
            }
            .padding(16)
        }
        .onAppear {
            if peerId.isEmpty, let first = app.peers.first {
                peerId = first.deviceId
                loadCategories()
            }
        }
    }

    private func loadCategories() {
        loadingCats = true
        errorText = nil
        let pid = peerId
        app.loadMoveCategories(peerId: pid) { cats in
            loadingCats = false
            guard let c = cats else {
                errorText = "Could not read SWAVO MOVE categories from that device."
                return
            }
            categories = c
        }
    }

    private func loadItems(reset: Bool) {
        guard !categoryId.isEmpty else { return }
        loadingItems = true
        errorText = nil
        let pid = peerId
        let cat = categoryId
        let offset = reset ? 0 : items.count
        app.loadMoveItems(peerId: pid, category: cat, offset: offset) { page in
            loadingItems = false
            guard let p = page else {
                errorText = "Could not read items in this category."
                return
            }
            if reset { items = p.items } else { items += p.items }
            total = p.total
        }
    }
}
