// DasdMonitorApp.swift  —  RTCK / dasd menubar watchdog (macOS 13+, SwiftUI)
// お前のMac上で swiftc 直ビルド。重要: Signing & Capabilities から App Sandbox を外すこと。
// CPUは Windows式（全コアに対する%）。メモリは phys_footprint（Activity Monitor一致）。

import SwiftUI
import AppKit
import Charts

// MARK: - Shell
enum Shell {
    static func run(_ cmd: String) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", cmd]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: d, encoding: .utf8) ?? ""
    }

    // dasd は root プロセス。ユーザ権限の killall は EPERM で失敗するため、
    // 管理者権限（パスワード確認ダイアログ）で実行する。launchd が自動再起動する。
    static func restartDasd() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "do shell script \"killall dasd\" with administrator privileges"]
        try? p.run()
    }
}

// MARK: - Category coloring
struct Cat { let pattern: String; let name: String; let color: Color }
let CATS: [Cat] = [
    .init(pattern: "intelligenceplatform|generativ|aiml|foundationmodel|assetmetrics", name: "Apple Intelligence", color: .purple),
    .init(pattern: "spotlight|knowledged|embedding|lssr|glpindexing|mds_|metadata", name: "Spotlight", color: .blue),
    .init(pattern: "siri", name: "Siri", color: .orange),
    .init(pattern: "icloud|cloudkit|cloudd|cloudphoto|findmydevice|searchparty|cloudtelemetry", name: "iCloud/Sync", color: .teal),
    .init(pattern: "chronod|widget|timeline", name: "Widgets", color: .pink),
    .init(pattern: "analytics|telemetry|diagnostic|powerstat|centaurid|coreanalytics", name: "Analytics", color: .gray),
    .init(pattern: "safari|safebrowsing", name: "Safari", color: .cyan),
    .init(pattern: "mediaanalysis|photoanalysis|photolibrary", name: "Photos", color: .red),
]
func classify(_ id: String) -> (String, Color) {
    for c in CATS where id.range(of: c.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
        return (c.name, c.color)
    }
    return ("Other", Color.gray.opacity(0.6))
}

// MARK: - Models
struct Activity: Identifiable {
    let id = UUID()
    let verb: String
    let name: String
    let category: String
    let color: Color
}

struct Point: Identifiable {
    let id: Int
    let cpu: Double
    let swap: Double
}

struct CatCount: Identifiable {
    let id = UUID()
    let name: String
    let color: Color
    let count: Int   // ここではメモリ(MB)
}

// MARK: - Monitor
@MainActor
final class Monitor: ObservableObject {
    @Published var cpu = 0.0        // Windows式: 全コアに対する%
    @Published var rawCpu = 0.0     // 1コア基準%（暴走判定用）
    @Published var footMB = 0.0     // phys_footprint（Activity Monitorの「メモリ」相当）
    @Published var elapsed = "—"
    @Published var swapGB = 0.0
    @Published var mem: [(String, Color, Double)] = []   // (label, color, GB)
    @Published var catMem: [CatCount] = []               // カテゴリ別メモリ(MB)
    @Published var feed: [Activity] = []
    @Published var history: [Point] = []
    @Published var verdict = "取得中…"
    @Published var verdictColor = Color.green

    let ncpu = Double(ProcessInfo.processInfo.processorCount)
    private var tick = 0
    private var timer: Timer?
    private var logProc: Process?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        startLogStream()
    }

    func sample() {
        let script = """
        DPID=$(pgrep -x dasd)
        echo @CPU $(ps -o pcpu= -p $DPID)
        echo @ELAPSED $(ps -o etime= -p $DPID)
        echo @SWAP $(sysctl -n vm.swapusage)
        echo @PAGE $(sysctl -n hw.pagesize)
        echo @FOOT $(top -l 1 -pid $DPID -stats mem 2>/dev/null | tail -1)
        vm_stat
        echo @PSSTART
        ps -Axo rss,comm
        """
        let out = Shell.run(script)
        let secSplit = out.components(separatedBy: "@PSSTART")
        let head = secSplit[0]
        let psSection = secSplit.count > 1 ? secSplit[1] : ""

        var page = 16384.0, swapUsedMB = 0.0
        var pFree = 0.0, pWired = 0.0, pAnon = 0.0, pComp = 0.0, pFile = 0.0
        var footStr = ""

        for rawLine in head.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("@CPU") { rawCpu = numAfter("@CPU", line) }
            else if line.hasPrefix("@ELAPSED") { elapsed = String(line.dropFirst(8).trimmingCharacters(in: .whitespaces)) }
            else if line.hasPrefix("@PAGE") { page = numAfter("@PAGE", line) }
            else if line.hasPrefix("@FOOT") { footStr = String(line.dropFirst(5).trimmingCharacters(in: .whitespaces)) }
            else if line.hasPrefix("@SWAP") {
                if let r = line.range(of: "used = ") {
                    let rest = line[r.upperBound...]
                    var num = "", unit = "M"
                    for ch in rest {
                        if ch.isNumber || ch == "." { num.append(ch) }
                        else if ch == "G" || ch == "M" { unit = String(ch); break }
                        else if !num.isEmpty { break }
                    }
                    let v = Double(num) ?? 0
                    swapUsedMB = (unit == "G") ? v * 1024 : v
                }
            }
            else if line.contains("Pages free:") { pFree = numAfter("Pages free:", line) }
            else if line.contains("Pages wired down:") { pWired = numAfter("Pages wired down:", line) }
            else if line.contains("Anonymous pages:") { pAnon = numAfter("Anonymous pages:", line) }
            else if line.contains("occupied by compressor:") { pComp = numAfter("occupied by compressor:", line) }
            else if line.contains("File-backed pages:") { pFile = numAfter("File-backed pages:", line) }
        }

        cpu = ncpu > 0 ? rawCpu / ncpu : rawCpu
        footMB = parseMem(footStr)
        swapGB = swapUsedMB / 1024.0
        let gb: (Double) -> Double = { $0 * page / 1_073_741_824.0 }
        mem = [
            ("wired",  .red,               gb(pWired)),
            ("app",    .orange,            gb(pAnon)),
            ("圧縮",   .purple,            gb(pComp)),
            ("cache",  .blue,              gb(pFile)),
            ("free",   Color.gray.opacity(0.4), gb(pFree)),
        ]
        catMem = classifyMem(psSection)
        history.append(Point(id: tick, cpu: cpu, swap: swapGB)); tick += 1
        if history.count > 40 { history.removeFirst() }
        updateVerdict()
    }

    // "32G" / "508M" / "1234K" → MB
    private func parseMem(_ s: String) -> Double {
        var num = "", unit = "M"
        for ch in s {
            if ch.isNumber || ch == "." { num.append(ch) }
            else if ch == "G" || ch == "M" || ch == "K" { unit = String(ch); break }
        }
        let v = Double(num) ?? 0
        switch unit {
        case "G": return v * 1024
        case "K": return v / 1024
        default:  return v
        }
    }

    // ps -Axo rss,comm セクション → カテゴリ別メモリ(MB)合計。Other(ユーザーアプリ等)は除外
    private func classifyMem(_ section: String) -> [CatCount] {
        var acc: [String: (Color, Double)] = [:]
        for raw in section.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let sp = line.firstIndex(of: " ") else { continue }
            guard let rssKB = Double(line[..<sp]) else { continue }
            let comm = String(line[line.index(after: sp)...])
            let (name, color) = classify(comm)
            if name == "Other" { continue }
            let cur = acc[name] ?? (color, 0)
            acc[name] = (color, cur.1 + rssKB / 1024.0)
        }
        return acc.map { CatCount(name: $0.key, color: $0.value.0, count: Int($0.value.1)) }
            .sorted { $0.count > $1.count }
    }

    private func numAfter(_ token: String, _ s: String) -> Double {
        guard let r = s.range(of: token) else { return 0 }
        var digits = ""
        for ch in s[r.upperBound...] {
            if ch.isNumber || ch == "." { digits.append(ch) }
            else if !digits.isEmpty { break }
        }
        return Double(digits) ?? 0
    }

    private func updateVerdict() {
        var s: [String: Int] = [:], c: [String: Int] = [:]
        for a in feed.prefix(60) {
            if a.verb == "SUBMITTED" { s[a.name, default: 0] += 1 }
            if a.verb == "CANCELED" { c[a.name, default: 0] += 1 }
        }
        let spin = s.keys.filter { (s[$0] ?? 0) >= 3 && (c[$0] ?? 0) >= 2 }
            .max(by: { (s[$0]! + c[$0]!) < (s[$1]! + c[$1]!) })
        let cores = rawCpu / 100.0
        let footGB = footMB / 1024.0
        // swapはシステム全体の状態でdasd固有ではない → 判定色には使わず注記に降格
        let swapNote = swapGB >= 5 ? String(format: " ※システムswap %.1fGB（メモリ圧迫の名残・自然に減る）", swapGB) : ""

        if rawCpu >= 60 || footGB >= 8 {
            verdictColor = .red
            var t = String(format: "🔴 dasd暴走 CPU %.1f%%（≒%.1fコア）/ mem %.1fGB。", cpu, cores, footGB)
            if let sp = spin { t += " 空回り: \(sp)。" }
            verdict = t + swapNote
        } else if rawCpu >= 15 || footGB >= 3 {
            verdictColor = .orange
            var t = String(format: "🟡 dasd活発 CPU %.1f%% / mem %.1fGB。", cpu, footGB)
            if let sp = spin { t += " \(sp) が出入り。" }
            verdict = t + swapNote
        } else {
            verdictColor = .green
            verdict = String(format: "🟢 dasd正常 CPU %.1f%% / mem %.0fMB。", cpu, footMB) + swapNote
        }
    }

    private func startLogStream() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["stream", "--style", "compact", "--predicate", "process == \"dasd\""]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let d = fh.availableData
            guard !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
            var fresh: [Activity] = []
            for line in s.split(separator: "\n") {
                if let a = Monitor.parseActivity(String(line)) { fresh.append(a) }
            }
            if fresh.isEmpty { return }
            let batch = fresh
            Task { @MainActor in
                guard let self else { return }
                self.feed.insert(contentsOf: batch.reversed(), at: 0)
                if self.feed.count > 120 { self.feed.removeLast(self.feed.count - 120) }
            }
        }
        do { try p.run(); logProc = p } catch { }
    }

    nonisolated static func parseActivity(_ line: String) -> Activity? {
        guard let r = line.range(of: "(SUBMITTED|COMPLETED|CANCELED) [0-9]+:[A-Za-z0-9._-]+",
                                 options: .regularExpression) else { return nil }
        let token = String(line[r])
        let parts = token.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let colon = parts[1].firstIndex(of: ":") else { return nil }
        let verb = String(parts[0])
        let full = String(parts[1][parts[1].index(after: colon)...])
        let (cat, col) = classify(full)
        let short = full.replacingOccurrences(of: "com.apple.", with: "")
        return Activity(verb: verb, name: short, category: cat, color: col)
    }
}

// MARK: - View
struct ContentView: View {
    @ObservedObject var m: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("🌀 dasd monitor").font(.headline)
                Spacer()
                Circle().fill(m.verdictColor).frame(width: 9, height: 9)
            }
            Text(m.verdict).font(.caption).foregroundStyle(m.verdictColor)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 16) {
                stat("CPU (全体)", String(format: "%.1f%%", m.cpu))
                stat("メモリ", m.footMB >= 1024 ? String(format: "%.1f GB", m.footMB / 1024.0) : String(format: "%.0f MB", m.footMB))
                stat("Swap", String(format: "%.1f GB", m.swapGB))
                stat("稼働", m.elapsed)
            }

            cpuChart
            memBar
            catChart

            Divider()
            Text("dasd アクティビティ（ライブ）").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(m.feed.prefix(45)) { a in
                        HStack(spacing: 6) {
                            Text(a.verb)
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(verbColor(a.verb).opacity(0.16))
                                .foregroundStyle(verbColor(a.verb))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            Circle().fill(a.color).frame(width: 7, height: 7)
                            Text(a.name).font(.system(size: 10, design: .monospaced))
                                .lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
            }.frame(height: 200)

            Divider()
            HStack {
                Button("dasd を再起動") { Shell.restartDasd() }
                    .help("killall dasd を管理者権限で実行（パスワード確認あり／launchdが自動再起動）")
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }.font(.caption)
        }
        .padding(12)
        .frame(width: 360)
        .onAppear { m.start() }
    }

    private var cpuChart: some View {
        let peak = max(m.history.map { $0.cpu }.max() ?? 5, 5)
        return VStack(alignment: .leading, spacing: 2) {
            Text("CPU %（全体）推移").font(.system(size: 9)).foregroundStyle(.secondary)
            Chart(m.history) { p in
                AreaMark(x: .value("t", p.id), y: .value("CPU", p.cpu))
                    .foregroundStyle(m.verdictColor.opacity(0.15))
                LineMark(x: .value("t", p.id), y: .value("CPU", p.cpu))
                    .foregroundStyle(m.verdictColor)
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: 0.0...(peak * 1.25))
            .chartXAxis(.hidden)
            .frame(height: 50)
        }
    }

    private var memBar: some View {
        GeometryReader { geo in
            let total = max(m.mem.reduce(0) { $0 + $1.2 }, 0.001)
            HStack(spacing: 0) {
                ForEach(Array(m.mem.enumerated()), id: \.offset) { _, seg in
                    Rectangle().fill(seg.1)
                        .frame(width: geo.size.width * CGFloat(seg.2 / total))
                }
            }
        }
        .frame(height: 14)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private var catChart: some View {
        let maxMB = Double(m.catMem.map { $0.count }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 2) {
            Text("カテゴリ別メモリ（システム系プロセスのRSS合計）").font(.system(size: 9)).foregroundStyle(.secondary)
            Chart(m.catMem) { c in
                BarMark(x: .value("MB", c.count), y: .value("cat", c.name))
                    .foregroundStyle(c.color)
                    .cornerRadius(3)
                    .annotation(position: .trailing) {
                        Text(c.count >= 1024 ? String(format: "%.1fGB", Double(c.count) / 1024.0) : "\(c.count)MB")
                            .font(.system(size: 9)).foregroundStyle(.secondary)
                    }
            }
            .chartXScale(domain: 0.0...(maxMB * 1.3))
            .chartXAxis(.hidden)
            .frame(height: max(40, CGFloat(m.catMem.count) * 26))
        }
    }

    private func stat(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(v).font(.system(size: 15, weight: .semibold, design: .rounded))
        }
    }
    private func verbColor(_ v: String) -> Color {
        v == "SUBMITTED" ? .blue : (v == "COMPLETED" ? .green : .gray)
    }
}

// MARK: - App
@main
struct DasdMonitorApp: App {
    @StateObject private var m = Monitor()
    var body: some Scene {
        MenuBarExtra {
            ContentView(m: m)
        } label: {
            Text("dasd \(String(format: "%.0f", m.cpu))%")
                .onAppear { m.start() }
        }
        .menuBarExtraStyle(.window)
    }
}
