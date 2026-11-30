import AppKit
import SwiftUI

struct HistoryView: View {
  let controller: AppController
  @ObservedObject var history: HistoryService
  var body: some View {
    ScrollView {
      if history.items.isEmpty {
        ContentUnavailableView(
          "No Captures", systemImage: "photo.on.rectangle",
          description: Text("Captures appear here when history is enabled.")
        ).padding(60)
      }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 220))], spacing: 18) {
        ForEach(history.items) { item in
          HistoryCard(controller: controller, item: item, delete: { history.delete(item) })
        }
      }.padding(20)
    }.toolbar { Button("Refresh") { history.reload() } }
  }
}
struct HistoryCard: View {
  let controller: AppController
  let item: HistoryItem
  let delete: () -> Void
  @State var thumbnail: NSImage?
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Group {
        if let thumbnail {
          Image(nsImage: thumbnail).resizable().scaledToFit()
        } else {
          ProgressView()
        }
      }.frame(height: 140).frame(maxWidth: .infinity).background(.quaternary).clipShape(
        RoundedRectangle(cornerRadius: 6)
      )
      .onDrag { NSItemProvider(contentsOf: item.id) ?? NSItemProvider() }
      Text(item.source).font(.caption.weight(.medium))
      Text(item.date, style: .date).font(.caption)
      Text(item.date, style: .time).font(.caption).foregroundStyle(.secondary)
      HStack {
        Button {
          if let image = item.image { Images.copy(image) }
        } label: {
          Image(systemName: "doc.on.clipboard")
        }.help("Copy")
        Button {
          if let image = item.image { controller.saveAs(image) }
        } label: {
          Image(systemName: "square.and.arrow.down")
        }.help("Save")
        Button {
          if let image = item.image { controller.edit(image) }
        } label: {
          Image(systemName: "slider.horizontal.3")
        }.help("Edit")
        Button {
          if let image = item.image { controller.extract(image) }
        } label: {
          Image(systemName: "text.viewfinder")
        }.help("Extract Text")
        Spacer()
        Button(role: .destructive, action: delete) { Image(systemName: "trash") }.help(
          "Delete from history")
      }.buttonStyle(.borderless)
    }.padding(12).background(.background, in: RoundedRectangle(cornerRadius: 10)).overlay(
      RoundedRectangle(cornerRadius: 10).stroke(.quaternary)
    )
    .task {
      let url = item.id
      let thumb = await Task.detached { () -> CGImage? in
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 500,
          ] as CFDictionary)
      }.value
      if let thumb { thumbnail = Images.ns(thumb) }
    }
  }
}
extension AppController {
  func showPreview(_ image: CGImage) {
    previewPanel?.orderOut(nil)
    let panel = NSPanel(
      contentRect: CGRect(x: 0, y: 0, width: 310, height: 240),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .floating
    panel.isFloatingPanel = true
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.contentView = NSHostingView(
      rootView: FloatingPreview(
        controller: self, image: image, dismiss: { [weak panel] in panel?.orderOut(nil) },
        duration: settings.value.previewSeconds))
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
      ?? NSScreen.main
    {
      let frame = screen.visibleFrame
      panel.setFrameOrigin(CGPoint(x: frame.maxX - 330, y: frame.minY + 20))
    }
    previewPanel = panel
    panel.orderFrontRegardless()
  }
}
struct FloatingPreview: View {
  @ObservedObject var controller: AppController
  let image: CGImage
  let dismiss: () -> Void
  let duration: Double
  @State var hovering = false
  @State var interacting = false
  var body: some View {
    VStack(spacing: 10) {
      if !controller.notice.isEmpty {
        Text(controller.notice).font(.caption).foregroundStyle(.secondary)
      }
      Image(nsImage: Images.ns(image)).resizable().scaledToFit().frame(maxHeight: 165).clipShape(
        RoundedRectangle(cornerRadius: 6)
      ).onDrag {
        interacting = true
        return imageProvider(image)
      }
      HStack {
        Button {
          Images.copy(image)
        } label: {
          Image(systemName: "doc.on.clipboard")
        }.help("Copy")
        Button {
          controller.saveAs(image)
        } label: {
          Image(systemName: "square.and.arrow.down")
        }.help("Save")
        Button {
          controller.edit(image)
          dismiss()
        } label: {
          Image(systemName: "slider.horizontal.3")
        }.help("Edit")
        Button {
          controller.extract(image)
        } label: {
          Image(systemName: "text.viewfinder")
        }.help("Extract Text")
        Menu {
          ForEach(["ChatGPT", "Discord"], id: \.self) { name in
            Button(name) { Task { await controller.transfer(image, to: name) } }
          }
        } label: {
          Image(systemName: "arrow.up.forward.app")
        }.menuStyle(.borderlessButton).frame(width: 24)
        Spacer()
        Button(action: dismiss) { Image(systemName: "xmark") }.help("Dismiss")
      }.buttonStyle(.borderless)
    }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)).overlay(
      RoundedRectangle(cornerRadius: 14).stroke(.quaternary)
    )
    .onHover {
      hovering = $0
      if !$0 { interacting = false }
    }
    .task {
      var remaining = duration
      while remaining > 0 {
        try? await Task.sleep(for: .milliseconds(250))
        if Task.isCancelled { return }
        if !hovering && !interacting { remaining -= 0.25 }
      }
      dismiss()
    }
  }
}
