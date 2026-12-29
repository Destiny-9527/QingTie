import AppKit

extension Tests {
    // 从设置搜索词到主队列应用筛选结果，包含防抖，不包含重绘。
    static func benchmark(folder: URL, png: Data, defaults: UserDefaults) throws {
        let samples = try (0..<5000).map { i -> Row in
            let source = Source(id: "local.app.\(i)", name: i % 2 == 0 ? "备忘录" : "编辑器")
            let value: Incoming
            switch i % 10 {
            case 0:
                value = Incoming(
                    kind: .image, text: "截图 \(i)", extra: png, format: NSPasteboard.PasteboardType.png.rawValue)
            case 1: value = Incoming(kind: .files, files: [URL(fileURLWithPath: "/示例/记录-\(i).md")])
            case 2: value = text("SELECT * FROM report WHERE id = \(i)")
            case 3: value = text("https://example.com/account/reports/\(i)")
            default: value = text("第 \(i) 条示例。按周统计、口径说明、履约趋势。进一步检查日期、序号、状态和本周环比。")
            }
            return Row(try Clip(value, source: source))
        }
        let picker = Picker(folder: folder, preferences: defaults)
        picker.start(samples)
        let terms = ["周", "履约", "履约 备忘", "report", "xqnotfound"]
        var times = [Double]()
        var valid = true
        for i in 0..<100 {
            let term = terms[i % terms.count]
            let start = ProcessInfo.processInfo.systemUptime
            picker.query = term
            picker.filter()
            while picker.waiting && ProcessInfo.processInfo.systemUptime - start < 2 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.001))
            }
            times.append(1000 * (ProcessInfo.processInfo.systemUptime - start))
            if picker.waiting || picker.rows.count != [3000, 3000, 1500, 1000, 0][i % terms.count] {
                valid = false
            }
        }
        check(valid, "5000 条混合样本，100 次搜索结果数与预期一致")
        print(
            String(
                format: "搜索耗时（含防抖及主队列回调，不含绘制）P50 %.1f ms，P95 %.1f ms", times.sorted()[49], times.sorted()[94]))
    }
}
