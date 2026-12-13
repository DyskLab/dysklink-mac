import AVKit
import SwiftUI

/// A photo or video from the phone's gallery, big, with Previous and Next. The file is copied from the phone when it
/// opens, so a few seconds may pass first for a video.
struct GalleryViewer: View {
    @Bindable var model: AppModel
    let peerId: String
    /// The items the gallery shows right now, so Previous and Next follow its filter.
    let items: [GalleryItem]

    private var index: Int? { items.firstIndex { $0.id == model.galleryViewerId } }
    private var item: GalleryItem? { index.map { items[$0] } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.stroke)
            content
        }
        .frame(minWidth: 640, idealWidth: 900, minHeight: 480, idealHeight: 640)
        .background(Theme.background)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 14, height: 14) }
                .buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.leftArrow, modifiers: [])
                .disabled((index ?? 0) == 0)
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 14, height: 14) }
                .buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(index.map { $0 >= items.count - 1 } ?? true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item?.name ?? "").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    .lineLimit(1).truncationMode(.middle)
                if let index {
                    Text("\(index + 1) of \(items.count)").font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer()
            if let item {
                Button("Save to Downloads") { model.galleryItem(item, on: peerId, action: .save) }.buttonStyle(SecondaryButtonStyle())
                Button("Open in default app") { model.galleryItem(item, on: peerId, action: .open) }.buttonStyle(SecondaryButtonStyle())
            }
            Button("Done") { model.closeGalleryViewer() }
                .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.cancelAction)
        }
        .padding(12)
    }

    @ViewBuilder
    private var content: some View {
        if let url = model.galleryViewerURL, let item {
            if item.video == true {
                VideoSurface(url: url).id(url)
            } else if let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(12)
            } else {
                message("This file can't be shown here. Use Open in default app.")
            }
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Copying from the phone…").font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Theme.textSecondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func step(_ by: Int) {
        guard let index, items.indices.contains(index + by) else { return }
        model.viewGalleryItem(items[index + by], on: peerId)
    }
}

/// The system video player for a local file.
private struct VideoSurface: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = AVPlayer(url: url)
        view.controlsStyle = .floating
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player?.pause() }
}
