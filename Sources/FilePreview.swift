import QuickLookUI
import SwiftUI

// 只在用户展开这张卡片时交给 Quick Look，切换或收起时释放文件。
struct QuickLook: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = false
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {}
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}
struct FilePreview: View {
    let files: [URL]
    @State private var index = 0
    static func available(_ u: URL) -> Bool {
        u.isFileURL && FileManager.default.isReadableFile(atPath: u.path)
    }
    var body: some View {
        if files.indices.contains(index) {
            let url = files[index]
            VStack(spacing: 6) {
                if Self.available(url) {
                    QuickLook(url: url).id(url).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Label("文件已移动或无法读取", systemImage: "doc.badge.ellipsis").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack {
                    Text(url.path).lineLimit(1).truncationMode(.middle).help(url.path)
                    Spacer()
                    if files.count > 1 {
                        Button("上一个") { index -= 1 }.disabled(index == 0)
                        Text("\(index+1)/\(files.count)")
                        Button("下一个") { index += 1 }.disabled(index + 1 == files.count)
                    }
                }.font(.caption).padding(.horizontal, 10)
            }.padding(10)
        }
    }
}
