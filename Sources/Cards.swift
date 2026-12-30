import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    static let jade = Color(
        nsColor: NSColor(name: nil) { look in
            look.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.29, green: 0.9, blue: 0.75, alpha: 1)
                : NSColor(srgbRed: 0, green: 0.44, blue: 0.36, alpha: 1)
        })
}
enum Assets {
    static let thumbnails = NSCache<NSString, NSImage>()
    static var icons: [String: NSImage] = [:]
    static func icon(_ id: String) -> NSImage? {
        if id.isEmpty { return nil }
        if let old = icons[id] { return old }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let im = NSWorkspace.shared.icon(forFile: url.path)
        im.size = NSSize(width: 22, height: 22)
        icons[id] = im
        return im
    }
}
struct Picture: View {
    let clip: Clip
    let folder: URL
    var full = false
    @Environment(\.displayScale) private var displayScale
    @State private var image: NSImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else if failed {
                Label("原图不可用", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: clip.id) {
                let key = clip.id as NSString
                if !full, let hit = Assets.thumbnails.object(forKey: key) {
                    image = hit
                    return
                }
                let u = History.blob(in: folder, id: clip.id)
                let bytes = clip.inlineImage
                let limit = full ? Int(PanelUI.previewWidth * displayScale) : 520
                let thumb = await Task.detached(priority: .utility) { () -> CGImage? in
                    let source = bytes.map { CGImageSourceCreateWithData($0 as CFData, nil) }
                        ?? CGImageSourceCreateWithURL(u as CFURL, nil)
                    guard let src = source else { return nil }
                    return CGImageSourceCreateThumbnailAtIndex(
                        src, 0,
                        [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: limit,
                            kCGImageSourceShouldCacheImmediately: true,
                        ] as CFDictionary)
                }.value
                guard !Task.isCancelled else { return }
                if let thumb {
                    let im = NSImage(cgImage: thumb, size: .zero)
                    if !full && bytes == nil {
                        Assets.thumbnails.setObject(im, forKey: key, cost: thumb.bytesPerRow * thumb.height)
                    }
                    image = im
                } else {
                    failed = true
                }
            }
    }
}
struct Card: View {
    let row: Row
    let folder: URL
    let selected: Bool
    let current: Bool
    let index: Int
    let rank: Int?
    let density: Density
    @Environment(\.colorScheme) var theme
    var c: Clip { row.clip }
    var small: Bool { density == .compact }
    var tint: Color {
        switch c.kind {
        case .image: .cyan
        case .link: .blue
        case .files: .green
        case .text: .orange
        case .code: .indigo
        }
    }
    var symbol: String {
        switch c.kind {
        case .image: "photo"
        case .link: "safari"
        case .files: "folder"
        case .text: "doc.text"
        case .code: "chevron.left.forwardslash.chevron.right"
        }
    }
    var radius: CGFloat { small ? 13 : 16 }
    var stamp: String {
        let seconds = Int(Date().timeIntervalSince(c.date))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds/60) 分钟前" }
        if seconds < 86400 { return "\(seconds/3600) 小时前" }
        return c.date.formatted(.dateTime.month().day())
    }
    @ViewBuilder var content: some View {
        switch c.kind {
        case .image:
            Picture(clip: c, folder: folder).id(c.id).background(.quaternary.opacity(0.38)).clipShape(
                RoundedRectangle(cornerRadius: 9)
            ).padding(.horizontal, 8)
        case .files:
            VStack(spacing: 6) {
                if let first = c.files.first {
                    Image(
                        nsImage: NSWorkspace.shared.icon(
                            for: UTType(filenameExtension: first.pathExtension) ?? .data)
                    ).resizable().scaledToFit().frame(maxHeight: small ? 38 : 64)
                }
                Text(c.title).font(.system(size: 13, weight: .medium)).multilineTextAlignment(.center)
                    .lineLimit(2).truncationMode(.middle)
            }.padding(.horizontal, 11)
        case .link:
            VStack(alignment: .leading, spacing: 6) {
                Label(row.label, systemImage: "link").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.blue).lineLimit(1)
                Text(String(c.text.prefix(220))).font(.system(size: 13)).lineLimit(small ? 2 : 4)
                    .foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 13)
        case .code:
            Text(String(c.text.prefix(580))).font(.system(size: small ? 10.5 : 12, design: .monospaced))
                .foregroundStyle(Color(red: 0.72, green: 0.94, blue: 0.92)).lineSpacing(2).frame(
                    maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
                ).padding(9).background(
                    Color(red: 0.09, green: 0.17, blue: 0.23), in: RoundedRectangle(cornerRadius: 9)
                ).padding(.horizontal, 8)
        case .text:
            Text(String(c.text.prefix(540))).font(.system(size: small ? 13 : 14.5)).lineSpacing(4).frame(
                maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
            ).padding(.horizontal, 14).padding(.top, 6)
        }
    }
    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                if let im = Assets.icon(c.source.id) {
                    Image(nsImage: im).resizable().frame(width: 20, height: 20)
                } else {
                    Image(systemName: symbol).foregroundStyle(tint).frame(width: 20)
                }
                Text(c.alias.isEmpty ? c.source.name : c.alias).font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(stamp).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                if let rank {
                    Text(rank > 0 ? "\(rank)" : "").font(.system(size: 11, weight: .bold)).foregroundStyle(
                        .white
                    ).frame(width: 20, height: 20).background(
                        rank > 0 ? Color(red: 0, green: 0.46, blue: 0.39) : .clear, in: Circle()
                    ).overlay(Circle().stroke(.secondary.opacity(0.35)))
                }
            }.padding(.horizontal, 11).frame(height: small ? 34 : 40).background(
                LinearGradient(
                    colors: [tint.opacity(0.14), tint.opacity(0.03)], startPoint: .leading, endPoint: .trailing)
            )
            content.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            HStack(spacing: 6) {
                if current {
                    Text("当前").foregroundStyle(Color.jade).font(.system(size: 10, weight: .medium)).padding(
                        .horizontal, 5
                    ).padding(.vertical, 2).background(
                        Color.jade.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                }
                Text(c.group.isEmpty ? row.label : c.group).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: c.temporary ? "clock" : (c.favorite ? "star.fill" : "star")).foregroundStyle(
                    c.favorite ? Color.orange : Color.secondary.opacity(0.7))
                Text(index < 9 ? "⌘ \(index+1)" : "").frame(width: 24, alignment: .trailing)
            }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 11).frame(
                height: small ? 25 : 30)
        }.background(theme == .dark ? Color(red: 0.145, green: 0.207, blue: 0.25) : .white)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous).inset(by: 1.35).stroke(
                    selected || (rank ?? 0) > 0 ? Color.jade : Color.secondary.opacity(0.18),
                    lineWidth: selected ? 2.7 : 1)
            )
            .shadow(color: .black.opacity(0.09), radius: 1.5, y: 1)
            .padding(2).accessibilityElement(children: .ignore)
            .accessibilityLabel("\(index+1)，\(c.source.name)，\(row.label)，\(selected ? "已选中":"")")
    }
}

struct PreviewBody: View {
    @ObservedObject var model: Picker
    var body: some View {
        VStack(spacing: 0) {
            if model.previewing, let c = model.selected {
                HStack {
                    Text(c.source.name).fontWeight(.medium)
                    Text(c.kind.rawValue).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.step(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    Button {
                        model.step(1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    Button {
                        model.act(.preview)
                    } label: {
                        Image(systemName: "xmark")
                    }
                }.buttonStyle(.plain).padding(14)
                Divider()
                if c.kind == .image {
                    Picture(clip: c, folder: model.folder, full: true).id(c.id).padding(12)
                } else if c.kind == .files {
                    FilePreview(files: c.files).id(c.id)
                } else {
                    ScrollView {
                        Text(c.text)
                            .font(.system(size: 15, design: c.kind == .code ? .monospaced : .default))
                            .lineSpacing(4)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(18).textSelection(.enabled)
                    }.id(c.id)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.22)))
    }
}
