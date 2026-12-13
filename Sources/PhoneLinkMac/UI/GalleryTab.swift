import AppKit
import ImageIO
import SwiftUI

/// Which items of the gallery show. The phone doesn't say which folder an item is in, so a screenshot is
/// recognised by its name: Android names them "Screenshot_…" (and "Screen Shot …" on some makers' phones).
enum GalleryFilter: String, CaseIterable, Identifiable {
    case all, photos, screenshots, videos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .photos: "Photos"
        case .screenshots: "Screenshots"
        case .videos: "Videos"
        }
    }

    func includes(_ item: GalleryItem) -> Bool {
        switch self {
        case .all: true
        case .videos: item.isVideo
        case .screenshots: !item.isVideo && Self.isScreenshot(item.name)
        case .photos: !item.isVideo && !Self.isScreenshot(item.name)
        }
    }

    static func isScreenshot(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("screenshot") || lower.hasPrefix("screen shot") || lower.hasPrefix("screen_shot")
            || lower.contains("screenshot")
    }
}

/// The phone's photos and videos, newest first. Click opens one; it's copied from the phone only then.
struct GalleryTab: View {
    let model: AppModel
    let peer: Peer

    private let columns = [GridItem(.adaptive(minimum: 112, maximum: 170), spacing: 3)]

    var body: some View {
        let data = model.phone(peer.id)
        let shown = data.gallery.filter { model.galleryFilter.includes($0) }
        if !data.features.contains("gallery") {
            FeatureOffCard(title: "Gallery")
        } else {
            LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionFooters]) {
              Section {
                HStack {
                    ViewThatFits(in: .horizontal) {
                        filterBar(data.gallery)
                        filterBar(data.gallery, compact: true)
                    }
                    Spacer()
                    if !data.gallery.isEmpty {
                        Button(model.gallerySelecting ? "Done" : "Select") {
                            if model.gallerySelecting { model.endGallerySelection() } else { model.gallerySelecting = true }
                        }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.mintText)
                        .padding(.trailing, 6)
                    }
                    Button { model.loadGallery(peer.id, reset: true) } label: {
                        Label("Refresh", systemImage: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.mintText)
                }
                if let batch = model.galleryBatch, batch.peerId == peer.id { batchBanner(batch) }
                if let error = data.galleryError {
                    Text(error).font(.system(size: 12)).foregroundStyle(Theme.coralText)
                }
                ForEach(model.transfers.filter { $0.peerId == peer.id && !$0.outgoing && $0.status == .active }) { TransferRow(transfer: $0) }
                if shown.isEmpty {
                    EmptyCard(text: data.galleryLoading || !data.galleryEnd ? "Loading photos…" : emptyText(data.gallery.isEmpty))
                        .onAppear { fillFilter(shown.count) }
                } else {
                    // Grouped by month, with the photos edge to edge inside each group.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Self.months(shown), id: \.title) { month in
                            Text(month.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                                .padding(.top, 14).padding(.bottom, 8).padding(.leading, 2)
                            LazyVGrid(columns: columns, spacing: 3) {
                                ForEach(month.items) { item in
                                    GalleryCell(item: item, peerId: peer.id,
                                                selected: model.gallerySelecting ? model.gallerySelection.contains(item.id) : nil)
                                        .onTapGesture {
                                            if model.gallerySelecting { toggle(item) } else { model.viewGalleryItem(item, on: peer.id) }
                                        }
                                        .contextMenu {
                                            Button("View") { model.viewGalleryItem(item, on: peer.id) }
                                            Button("Open in default app") { model.galleryItem(item, on: peer.id, action: .open) }
                                            Button("Save to Downloads") { model.galleryItem(item, on: peer.id, action: .save) }
                                            Divider()
                                            Button("Select") { model.gallerySelecting = true; model.gallerySelection.insert(item.id) }
                                        }
                                        .onAppear {
                                            // The next page loads as the end comes into view.
                                            if item.id == shown.last?.id { model.loadGallery(peer.id) }
                                        }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    if data.galleryLoading {
                        HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }
                    }
                }
                Text(model.gallerySelecting ? "Click photos and videos to choose them, then save them all at once."
                     : "Click to view, right-click to save, or choose Select to save several. Opened copies are kept in the cache, so they open right away next time.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.textFaint)
              } footer: {
                // Pinned to the bottom of the window while choosing.
                if model.gallerySelecting { selectionBar(shown).shadow(color: .black.opacity(0.25), radius: 12, y: 4) }
              }
            }
            .onChange(of: model.galleryFilter) { _, _ in fillFilter(shown.count) }
            .onChange(of: peer.id) { _, _ in model.endGallerySelection(); model.closeGalleryViewer() }
            .sheet(isPresented: Binding(get: { model.galleryViewerId != nil }, set: { if !$0 { model.closeGalleryViewer() } })) {
                GalleryViewer(model: model, peerId: peer.id, items: shown)
            }
        }
    }

    /// The items, newest first, under a "December 2026" style heading. The order of the items is kept.
    private static func months(_ items: [GalleryItem]) -> [(title: String, items: [GalleryItem])] {
        var result: [(title: String, items: [GalleryItem])] = []
        for item in items {
            let seconds = item.date > 100_000_000_000 ? Double(item.date) / 1000 : Double(item.date)
            let title = Date(timeIntervalSince1970: seconds).formatted(.dateTime.month(.wide).year())
            if let last = result.indices.last, result[last].title == title {
                result[last].items.append(item)
            } else {
                result.append((title, [item]))
            }
        }
        return result
    }

    private func toggle(_ item: GalleryItem) {
        if model.gallerySelection.contains(item.id) { model.gallerySelection.remove(item.id) } else { model.gallerySelection.insert(item.id) }
    }

    /// The count, the quick choices, and the button that saves them.
    private func selectionBar(_ shown: [GalleryItem]) -> some View {
        let chosen = shown.filter { model.gallerySelection.contains($0.id) }
        let allShown = !shown.isEmpty && chosen.count == shown.count
        return Card(padding: 12) {
            HStack(spacing: 12) {
                Text(chosen.isEmpty ? "Choose items" : "\(chosen.count) selected")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Spacer()
                Button(allShown ? "Clear" : "Select all shown") {
                    if allShown { model.gallerySelection = [] } else { model.gallerySelection.formUnion(shown.map(\.id)) }
                }
                .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.mintText)
                Button("Save \(chosen.isEmpty ? "" : "\(chosen.count) ")to Downloads") {
                    model.saveGalleryItems(chosen, on: peer.id)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(chosen.isEmpty || model.galleryBatch?.isDone == false)
                .opacity(chosen.isEmpty ? 0.5 : 1)
            }
        }
    }

    /// Progress of a save, then where the files went.
    private func batchBanner(_ batch: AppModel.GalleryBatch) -> some View {
        Card(padding: 12) {
            HStack(spacing: 12) {
                if batch.isDone {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.Tile.green)
                    Text("Saved \(batch.total) to Downloads/DyskLink")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Button("Dismiss") { model.dismissGalleryBatch() }.buttonStyle(SecondaryButtonStyle())
                } else {
                    ProgressView(value: Double(batch.saved.count), total: Double(max(batch.total, 1)))
                        .progressViewStyle(.linear).frame(maxWidth: 160)
                    Text("Saving \(batch.saved.count) of \(batch.total)…")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Button("Cancel") { model.cancelGalleryBatch() }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    /// A filter that shows few items asks for more pages until it fills a screen or the gallery ends.
    private func fillFilter(_ count: Int) {
        let data = model.phone(peer.id)
        guard count < 30, !data.galleryEnd, !data.galleryLoading else { return }
        model.loadGallery(peer.id)
    }

    private func emptyText(_ none: Bool) -> String {
        if none { return "No photos on the phone." }
        switch model.galleryFilter {
        case .all: return "No photos on the phone."
        case .photos: return "No photos."
        case .screenshots: return "No screenshots."
        case .videos: return "No videos."
        }
    }

    private func filterBar(_ items: [GalleryItem], compact: Bool = false) -> some View {
        HStack(spacing: 6) {
            ForEach(GalleryFilter.allCases) { filter in
                let count = items.filter { filter.includes($0) }.count
                TabPill(title: filter.title, isSelected: model.galleryFilter == filter,
                        count: compact || filter == .all || count == 0 ? nil : count) {
                    model.galleryFilter = filter
                }
            }
        }
    }
}

private struct GalleryCell: View {
    let item: GalleryItem
    let peerId: String
    /// nil when not choosing; otherwise whether this item is chosen.
    var selected: Bool?

    var body: some View {
        // A square that never grows: the thumbnail fills it and is cut at the edges, whatever its shape.
        Theme.contrast.opacity(0.04)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = GalleryThumbs.slot(item, peerId: peerId).image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: item.isVideo ? "video" : "photo").font(.system(size: 22)).foregroundStyle(Theme.textFaint)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if item.isVideo {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill").font(.system(size: 8))
                        if let ms = item.durationMs { Text(Self.duration(ms)).font(.system(size: 10, weight: .semibold).monospacedDigit()) }
                    }
                    .foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: Capsule()).padding(6)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let selected {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.9), selected ? Theme.selection : Color.black.opacity(0.35))
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .padding(6)
                }
            }
            .overlay {
                if selected == true {
                    Rectangle().strokeBorder(Theme.selection, lineWidth: 3)
                }
            }
            .clipShape(Rectangle())
            .contentShape(Rectangle())
            .accessibilityAddTraits(selected == true ? .isSelected : [])
            .help("\(item.name) · \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))")
    }

    static func duration(_ ms: Int64) -> String {
        let seconds = Int(ms / 1000)
        return seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// One thumbnail, filled in once it's decoded. Each cell watches only its own.
@MainActor
@Observable
final class ThumbSlot {
    var image: NSImage?
    @ObservationIgnored var started = false
}

/// Decoded thumbnails, so scrolling doesn't decode them again. Decoding runs off the main thread, at about twice
/// the largest cell size, and the cache has a limit.
@MainActor
enum GalleryThumbs {
    /// Pixels on the longer side: cells are at most 160 points, shown on Retina displays.
    nonisolated static let maxPixels = 320
    private static let cache: NSCache<NSString, ThumbSlot> = {
        let cache = NSCache<NSString, ThumbSlot>()
        cache.countLimit = 600
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    /// The slot for this item, decoding its thumbnail the first time.
    static func slot(_ item: GalleryItem, peerId: String) -> ThumbSlot {
        let key = "\(peerId)/\(item.id)" as NSString
        let slot = cache.object(forKey: key) ?? ThumbSlot()
        guard !slot.started else { return slot }
        slot.started = true
        cache.setObject(slot, forKey: key, cost: 1024)
        guard let thumb = item.thumb else { return slot }
        Task {
            let decoded = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let data = Data(base64Encoded: thumb) else { return nil }
                return decode(data, maxPixels: maxPixels)
            }.value
            guard let decoded else { return }
            slot.image = NSImage(cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
            cache.setObject(slot, forKey: key, cost: decoded.bytesPerRow * decoded.height)
        }
        return slot
    }

    nonisolated static func decode(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
