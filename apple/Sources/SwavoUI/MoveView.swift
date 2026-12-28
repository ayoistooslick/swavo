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
            VStack(alignment: .leading, spacing: 16) {
                PageHeader("SWAVO MOVE", "Bring your things with you. Pick what you want from another device — originals stay where they are.")

                if app.peers.isEmpty {
                    Card {
                        EmptyHint("arrow.left.arrow.right.square", "Pair a device first",
                                  "SWAVO MOVE works with your paired Android, Windows, macOS, iPhone and iPad devices.")
                    }
                } else {
                    Card {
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
                }

                if let e = errorText { StatusBanner(e, color: Brand.bad, symbol: "exclamationmark.triangle.fill") }
                if let n = note { StatusBanner(n, color: Brand.ok, symbol: "checkmark.circle.fill") }

                if loadingCats {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Reading categories…").font(.callout).foregroundColor(Brand.muted)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 28)
                } else if !categories.isEmpty {
                    SectionLabel("What's on the other device")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(categories, id: \.id) { cat in
                                Button {
                                    categoryId = cat.id
                                    selected = []
                                    loadItems(reset: true)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(cat.title).font(.callout.weight(.semibold))
                                            .foregroundColor(categoryId == cat.id ? Brand.text : Brand.text)
                                        Text("\(cat.count) · \(fmtBytes(cat.bytes))").font(.caption2).foregroundColor(Brand.muted)
                                    }
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                    .frame(minWidth: 120, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(categoryId == cat.id ? Brand.accentSoft : Brand.surface))
                                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(categoryId == cat.id ? Brand.accent : Brand.line, lineWidth: categoryId == cat.id ? 1.5 : 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                }

                if loadingItems {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Reading items…").font(.callout).foregroundColor(Brand.muted)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 20)
                } else if !items.isEmpty {
                    HStack {
                        Text("\(items.count) of \(total) \(total == 1 ? "item" : "items")")
                            .font(.caption).foregroundColor(Brand.muted)
                        Spacer()
                        if !selected.isEmpty {
                            Text("\(selected.count) selected").font(.caption.weight(.semibold)).foregroundColor(Brand.accentText)
                        }
                    }
                    Card {
                        VStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, it in
                                Button {
                                    if selected.contains(it.id) { selected.remove(it.id) } else { selected.insert(it.id) }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: selected.contains(it.id) ? "checkmark.square.fill" : "square")
                                            .foregroundColor(selected.contains(it.id) ? Brand.accent : Brand.muted)
                                            .font(.system(size: 16))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(it.name).font(.callout).foregroundColor(Brand.text).lineLimit(1)
                                            Text(it.relPath).font(.caption2).foregroundColor(Brand.muted).lineLimit(1)
                                        }
                                        Spacer(minLength: 8)
                                        Text(it.size > 0 ? fmtBytes(it.size) : "—").font(.caption2).foregroundColor(Brand.muted)
                                    }
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if idx < items.count - 1 { Divider().overlay(Brand.line) }
                            }
                        }
                    }
                    if items.count < total {
                        Button("Load more") { loadItems(reset: false) }
                            .frame(maxWidth: .infinity).buttonStyle(.bordered)
                    }
                    HStack {
                        Button {
                            let refs = items.filter { selected.contains($0.id) }.map { MoveRef(categoryId, $0.id) }
                            note = nil
                            app.pullMove(peerId: peerId, refs: refs) { tid in
                                note = tid != nil ? "Moving \(refs.count) \(refs.count == 1 ? "item" : "items"). They arrive in Transfers." : "Could not start SWAVO MOVE"
                                if tid != nil {
                                    selected = []
                                    loadCategories()
                                }
                            }
                        } label: {
                            Label("Move selected to this device (\(selected.count))", systemImage: "arrow.down.to.line")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Brand.accent)
                        .disabled(selected.isEmpty || categoryId.isEmpty)
                        Spacer()
                        Button("Clear selection") { selected = [] }
                            .buttonStyle(.bordered)
                            .disabled(selected.isEmpty)
                    }
                }
            }
            .padding(.horizontal, Brand.pagePad)
            .padding(.vertical, 18)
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
