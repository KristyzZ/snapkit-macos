import AppKit
import SwiftUI

struct HistoryView: View {
  let controller: AppController
  @ObservedObject var history: HistoryService
  @State var search = ""
  struct Group: Identifiable {
    let id: Date
    var items: [HistoryItem]
  }
  var groups: [Group] {
    let visible = history.items.filter { history.matches($0, search) }
    return Dictionary(grouping: visible) { Calendar.current.startOfDay(for: $0.date) }
      .map { Group(id: $0.key, items: $0.value) }.sorted { $0.id > $1.id }
  }
  /// The words around the match, so it is clear why a capture was found.
  func snippet(_ text: String?, _ search: String) -> String? {
    guard !search.isEmpty, let text,
      let range = text.range(of: search, options: [.caseInsensitive, .diacriticInsensitive])
    else { return nil }
    let start =
      text.index(range.lowerBound, offsetBy: -16, limitedBy: text.startIndex) ?? text.startIndex
    let end = text.index(range.upperBound, offsetBy: 24, limitedBy: text.endIndex) ?? text.endIndex
    return (start > text.startIndex ? "…" : "")
      + text[start..<end].replacingOccurrences(of: "\n", with: " ")
      + (end < text.endIndex ? "…" : "")
  }
  func title(_ day: Date) -> String {
    if Calendar.current.isDateInToday(day) { return "Today" }
    if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
    return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
  }
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(
          controller.settings.value.searchableHistory
            ? "Search by app or text in the picture" : "Search by app", text: $search
        ).textFieldStyle(.plain)
        Spacer()
        if history.indexing {
          ProgressView().controlSize(.small)
          Text("Reading text…").font(.callout).foregroundStyle(.secondary)
        }
        Text("\(history.items.count) captures").font(.callout).foregroundStyle(.secondary)
        Button {
          history.reload()
        } label: {
          Image(systemName: "arrow.clockwise")
        }.buttonStyle(.borderless).help("Refresh")
      }
      .padding(.horizontal, 20).padding(.vertical, 12)
      Divider()
      if groups.isEmpty {
        ContentUnavailableView(
          search.isEmpty ? "No Captures Yet" : "No Matches",
          systemImage: "photo.on.rectangle.angled",
          description: Text(
            search.isEmpty
              ? "Captures appear here while history is turned on." : "Try another word or app name.")
        ).frame(maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 20)], spacing: 22
          ) {
            ForEach(groups) { group in
              Section {
                ForEach(group.items) { item in
                  HistoryCard(
                    controller: controller, item: item,
                    match: snippet(history.texts[item.id], search),
                    delete: { history.delete(item) })
                }
              } header: {
                Text(title(group.id)).font(.title3.weight(.semibold))
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
          }.padding(20)
        }
      }
    }.frame(minWidth: 560, minHeight: 380)
      .onAppear {
        if controller.settings.value.searchableHistory { history.indexMissing() }
      }
      .onChange(of: history.items.count) { _, _ in
        if controller.settings.value.searchableHistory { history.indexMissing() }
      }
  }
}
struct HistoryCard: View {
  let controller: AppController
  let item: HistoryItem
  var match: String?
  let delete: () -> Void
  @State var thumbnail: NSImage?
  @State var hovering = false
  func with(_ action: (CGImage) -> Void) { if let image = item.image { action(image) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ZStack {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.primary.opacity(0.05))
        if let thumbnail {
          Image(nsImage: thumbnail).resizable().scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3).padding(12)
        } else {
          ProgressView().controlSize(.small)
        }
        if hovering {
          RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.35))
          HStack(spacing: 8) {
            OverlayIconButton(symbol: "doc.on.doc", help: "Copy") { with(Images.copy) }
            OverlayIconButton(symbol: "square.and.arrow.down", help: "Save") {
              with(controller.saveAs)
            }
            OverlayIconButton(symbol: "pencil.tip", help: "Edit") { with(controller.edit) }
            OverlayIconButton(symbol: "text.viewfinder", help: "Extract Text") {
              with(controller.extract)
            }
            OverlayIconButton(symbol: "pin", help: "Pin on top") {
              with { controller.pin($0) }
            }
            OverlayIconButton(symbol: "trash", help: "Delete from history", action: delete)
          }
        }
      }
      .frame(height: 160)
      .contentShape(Rectangle())
      .onHover { value in withAnimation(.easeOut(duration: 0.15)) { hovering = value } }
      .onTapGesture(count: 2) { with(controller.edit) }
      .onDrag { NSItemProvider(contentsOf: item.id) ?? NSItemProvider() }
      .contextMenu {
        Button("Copy") { with(Images.copy) }
        Button("Edit") { with(controller.edit) }
        Button("Save…") { with(controller.saveAs) }
        Button("Pin on Top") { with { controller.pin($0) } }
        Divider()
        Button("Delete", role: .destructive, action: delete)
      }
      VStack(alignment: .leading, spacing: 1) {
        Text(item.source).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        if let match {
          Text(match).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        } else {
          Text(item.date, style: .time).font(.system(size: 11)).foregroundStyle(.secondary)
        }
      }.padding(.horizontal, 4)
    }
    .task {
      let url = item.id
      let thumb = await Task.detached { () -> CGImage? in
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 600,
          ] as CFDictionary)
      }.value
      if let thumb { thumbnail = Images.ns(thumb) }
    }
  }
}
extension AppController {
  func previewWindow(for image: CGImage) -> NSPanel {
    // Each thumbnail dismisses only its own panel, so an old timer cannot close a newer one.
    final class Owner { weak var panel: NSPanel? }
    let owner = Owner()
    let host = FirstMouseHostingView(
      rootView: FloatingPreview(
        controller: self, image: image,
        dismiss: { [weak self] in if let panel = owner.panel { self?.dismissPreview(panel) } },
        duration: settings.value.previewSeconds))
    let panel = NSPanel(
      contentRect: CGRect(origin: .zero, size: host.fittingSize),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .floating
    panel.isFloatingPanel = true
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.animationBehavior = .none
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentView = host
    owner.panel = panel
    return panel
  }
  func showPreview(_ image: CGImage) {
    previewPanel?.orderOut(nil)
    let panel = previewWindow(for: image)
    previewPanel = panel
    guard
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main
    else { return panel.orderFrontRegardless() }
    let visible = screen.visibleFrame
    let target = CGPoint(x: visible.maxX - panel.frame.width - 16, y: visible.minY + 16)
    panel.setFrameOrigin(CGPoint(x: target.x + 60, y: target.y))
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.28
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      panel.animator().alphaValue = 1
      panel.animator().setFrame(CGRect(origin: target, size: panel.frame.size), display: true)
    }
  }
  func dismissPreview(_ panel: NSPanel) {
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.2
      panel.animator().alphaValue = 0
    } completionHandler: {
      MainActor.assumeIsolated { panel.orderOut(nil) }
    }
  }
}
struct FloatingPreview: View {
  @ObservedObject var controller: AppController
  let image: CGImage
  let dismiss: () -> Void
  let duration: Double
  @State var hovering = false
  @State var interacting = false
  @State var copied = false
  /// Forces the controls to be visible for documentation renders.
  var pinned = false
  var size: CGSize {
    let ratio = CGFloat(image.height) / CGFloat(max(1, image.width))
    return CGSize(width: 260, height: min(220, max(140, 260 * ratio)))
  }
  var body: some View {
    VStack(spacing: 8) {
      ZStack {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.3))
        Image(nsImage: Images.ns(image)).resizable().scaledToFit()
          .onDrag {
            interacting = true
            return imageProvider(image)
          }
        if hovering || pinned {
          Color.black.opacity(0.5).allowsHitTesting(false)
          HStack(spacing: 8) {
            Button(copied ? "Copied" : "Copy") {
              Images.copy(image)
              copied = true
            }.buttonStyle(PillButtonStyle(prominent: true))
            Button("Save") { controller.saveAs(image) }.buttonStyle(PillButtonStyle())
          }
          VStack {
            HStack {
              OverlayIconButton(symbol: "xmark", help: "Dismiss", action: dismiss)
              Spacer()
              OverlayIconButton(symbol: "pencil.tip", help: "Edit") {
                controller.edit(image)
                dismiss()
              }
            }
            Spacer()
            HStack {
              OverlayIconButton(symbol: "text.viewfinder", help: "Extract Text") {
                controller.extract(image)
              }
              Spacer()
              OverlayIconButton(symbol: "pin", help: "Pin on top") {
                controller.pin(image)
                dismiss()
              }
              Spacer()
              Menu {
                ForEach(["ChatGPT", "Discord"], id: \.self) { name in
                  Button("Copy and Open \(name)") {
                    Task { await controller.transfer(image, to: name) }
                  }
                }
              } label: {
                Image(systemName: "paperplane.fill")
              }
              .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28, height: 28)
              .background(.black.opacity(0.55), in: Circle()).help("Send to app")
            }
          }.padding(8)
        }
      }
      .frame(width: size.width, height: size.height)
      .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      if !controller.notice.isEmpty {
        Text(controller.notice).font(.caption).foregroundStyle(.secondary)
          .frame(width: size.width, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(8)
    .floatingSurface(radius: 16)
    .onHover { value in
      withAnimation(.easeOut(duration: 0.15)) { hovering = value }
      if !value { interacting = false }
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
