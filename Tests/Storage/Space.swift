import Foundation

// 只在 run.py 新建的 270 MiB 小卷中执行，保持 History 实例不变。
@main
enum SpaceTest {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fm = FileManager.default
        func bytes(_ key: FileAttributeKey) throws -> Int {
            let attributes = try fm.attributesOfFileSystem(forPath: root.path)
            return (attributes[key] as? NSNumber)?.intValue ?? -1
        }
        guard try (270_000_000...284_000_000).contains(bytes(.systemSize)),
            try bytes(.systemFreeSize) > 257_000_000
        else { throw ClipError.invalid }

        func image(_ name: String) throws -> Incoming {
            let data = try Data(contentsOf: URL(fileURLWithPath: "docs/images/\(name).png"))
            return Incoming(kind: .image, extra: data, format: "public.png")
        }
        let icon = try image("icon")
        let next = try image("actions")
        let first = try History(folder: root.appendingPathComponent("first"))
        let original = try first.add(icon, source: .unknown)
        let pad = root.appendingPathComponent("temporary-padding")
        try Data(repeating: 1, count: 38_000_000).write(to: pad, options: .withoutOverwriting)
        let low = try bytes(.systemFreeSize)
        guard low > 0, low < 256_000_000 else { throw ClipError.invalid }
        let second = try History(folder: root.appendingPathComponent("second"))
        for db in [first, second] {
            do {
                try db.add(next, source: .unknown)
                throw ClipError.invalid
            } catch ClipError.disk {}
        }
        guard first.items.map(\.id) == [original.id], second.items.isEmpty else { throw ClipError.invalid }
        print("通过  余量降至 \(low) 字节，新旧历史库均跳过图片，原记录保留")
        try second.add(Incoming(kind: .text, text: "仍能保存文字"), source: .unknown)
        try fm.removeItem(at: pad)
        for db in [first, second] {
            let clip = try db.add(next, source: .unknown)
            let data = try Data(contentsOf: History.blob(in: db.folder, id: clip.id))
            guard data == next.extra, db.items.count == 2 else { throw ClipError.invalid }
        }
        print("通过  空间恢复后不重开历史库即可保存原图，文字仍在")
    }
}
