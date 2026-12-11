// 맥박의 화면. 메뉴 막대 항목, 누르면 열리는 창, 설정 창.
import AppKit
import SwiftUI
import ServiceManagement

// MARK: - 색

enum Palette {
    static let net = Color(red: 0.231, green: 0.510, blue: 0.965)
    static let cpu = Color(red: 0.086, green: 0.639, blue: 0.290)
    static let mem = Color(red: 0.918, green: 0.478, blue: 0.102)
    static let gpu = Color(red: 0.545, green: 0.361, blue: 0.965)

    static func level(_ l: Level) -> NSColor {
        switch l {
        case .calm: return NSColor(red: 0.133, green: 0.773, blue: 0.369, alpha: 1)
        case .busy: return NSColor(red: 0.918, green: 0.702, blue: 0.031, alpha: 1)
        case .tight: return NSColor(red: 0.937, green: 0.267, blue: 0.267, alpha: 1)
        }
    }

    /// 밝은 바탕과 어두운 바탕 모두에서 읽히는 글자 색.
    static func levelText(_ l: Level) -> Color {
        switch l {
        case .calm: return Color(red: 0.086, green: 0.639, blue: 0.290)
        case .busy: return Color(red: 0.792, green: 0.541, blue: 0.016)
        case .tight: return Color(red: 0.863, green: 0.149, blue: 0.149)
        }
    }
}

// MARK: - 앱 시작

#if !SNAPSHOT
@main enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = Model()
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private var timer: Timer?
    private var dots: [Level: NSImage] = [:]
    /// 칸 너비를 마지막으로 맞춘 표시 방식. 바뀔 때만 다시 잰다.
    private var sizedFor: BarShows?

    func applicationDidFinishLaunching(_ n: Notification) {
        Updates.start()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

        let host = NSHostingController(rootView: PopoverRoot(model: model, openSettings: { [weak self] in self?.openSettings() }))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        model.tick()
        refreshBar()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.model.tick()
            self?.refreshBar()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshBar()
        }
        if lowMemoryAlertOn { Model.requestAlerts() }
    }

    func applicationWillTerminate(_ n: Notification) {
        model.isOpen = false
        model.saveToday()
    }

    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        guard let b = item.button else { return }
        model.isOpen = true
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ n: Notification) { model.isOpen = false }

    /// 메뉴 막대에는 상태 점과, 설정에서 고른 수치 하나만 보인다.
    private func refreshBar() {
        guard let b = item?.button else { return }
        let level = model.verdict.level
        let shows = BarShows.current
        switch shows {
        case .net: b.title = " ↓ " + rateText(model.down)
        case .mem: b.title = " " + memText(model.memory.free)
        case .cpu: b.title = " CPU \(Int(model.cpu.rounded()))%"
        case .gpu: b.title = model.gpu.map { " GPU \(Int($0.rounded()))%" } ?? " GPU —"
        case .icon: b.title = ""
        }
        b.image = shows == .icon ? symbol(level) : dot(level)
        b.imagePosition = shows == .icon ? .imageOnly : .imageLeading
        if sizedFor != shows { fixWidth(for: shows) }
        b.toolTip = "\(T("맥박", "Maekbak")) · \(model.verdict.title)"
    }

    /// 수치가 바뀔 때마다 칸 너비가 달라지면 메뉴 막대의 다른 아이콘과 열린 창이 옆으로 흔들린다.
    /// 그래서 그 방식에서 나올 수 있는 가장 긴 글자에 맞춰 너비를 고정하고, 글자는 왼쪽에 붙인다.
    private func fixWidth(for shows: BarShows) {
        guard let b = item.button else { return }
        sizedFor = shows
        let samples: [String]
        switch shows {
        case .net: samples = ["KB/s", "MB/s", "GB/s"].flatMap { [" ↓ 88.8 \($0)", " ↓ 888 \($0)"] }
        case .mem: samples = [" 888.8 GB", " 8888 MB"]
        case .cpu: samples = [" CPU 100%"]
        case .gpu: samples = [" GPU 100%", " GPU —"]
        case .icon: item.length = NSStatusItem.variableLength; return
        }
        let title = b.title
        var widest: CGFloat = 0
        for t in samples {
            b.title = t
            widest = max(widest, b.intrinsicContentSize.width)
        }
        b.title = title
        b.alignment = .left
        item.length = ceil(widest) + 2
    }

    private func dot(_ l: Level) -> NSImage {
        if let d = dots[l] { return d }
        let img = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { r in
            Palette.level(l).setFill()
            NSBezierPath(ovalIn: r).fill()
            return true
        }
        img.isTemplate = false
        dots[l] = img
        return img
    }

    private func symbol(_ l: Level) -> NSImage? {
        let conf = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [Palette.level(l)]))
        let img = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: T("맥박", "Maekbak"))?
            .withSymbolConfiguration(conf)
        img?.isTemplate = false
        return img
    }

    private func openSettings() {
        popover.performClose(nil)
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsRoot()))
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        settingsWindow?.title = T("맥박 설정", "Maekbak Settings")
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - 누르면 열리는 창

struct PopoverRoot: View {
    @ObservedObject var model: Model
    let openSettings: () -> Void
    @AppStorage(Lang.key) private var language = Lang.auto.rawValue
    var body: some View { PopoverView(model: model, openSettings: openSettings).id(language) }
}

struct PopoverView: View {
    @ObservedObject var model: Model
    let openSettings: () -> Void
    @AppStorage("topTab") private var tab = "net"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            VStack(spacing: 8) {
                HStack(spacing: 8) { netTile; cpuTile }.fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { memTile; gpuTile }.fixedSize(horizontal: false, vertical: true)
            }
            topApps
            todayBox
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 360)
    }

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(Color(nsColor: Palette.level(model.verdict.level))).frame(width: 8, height: 8)
                Text(model.verdict.title).font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.levelText(model.verdict.level))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color(nsColor: Palette.level(model.verdict.level)).opacity(0.16)))
            Text(model.verdict.detail).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var netTile: some View {
        let p = rateParts(model.down)
        let scale = max(model.netHistory.max() ?? 0, 100_000) * 1.15
        return Tile(color: Palette.net, label: T("인터넷", "Network"), value: p.value, unit: p.unit + " ↓",
                    caption: T("↑ \(rateText(model.up)) 올리는 중", "↑ \(rateText(model.up)) up")) {
            Sparkline(values: model.netHistory, maxValue: scale, color: Palette.net)
        }
    }

    private var cpuTile: some View {
        Tile(color: Palette.cpu, label: "CPU", value: "\(Int(model.cpu.rounded()))", unit: "%",
             caption: T("코어 \(model.cores)개 평균", "Average of \(model.cores) cores")) {
            Sparkline(values: model.cpuHistory, maxValue: 100, color: Palette.cpu)
        }
    }

    private var memTile: some View {
        let m = model.memory
        let free = memText(m.free).split(separator: " ")
        return Tile(color: Palette.mem, label: T("메모리", "Memory"), value: String(free.first ?? ""),
                    unit: T("\(free.last ?? "") 남음", "\(free.last ?? "") free"),
                    caption: T("\(memText(m.total)) 중 \(memText(m.used)) 사용", "\(memText(m.used)) of \(memText(m.total)) used")
                        + "\n" + pressureText(m.pressure)) {
            VStack { Spacer(minLength: 0); Bar(fraction: m.total > 0 ? m.used / m.total : 0, color: Palette.mem, height: 8); Spacer(minLength: 0) }
        }
    }

    private var gpuTile: some View {
        Tile(color: Palette.gpu, label: "GPU", value: model.gpu.map { "\(Int($0.rounded()))" } ?? "—", unit: "%",
             caption: model.gpu.map(loadText) ?? T("이 맥에서는 읽을 수 없어요", "Not available on this Mac")) {
            Sparkline(values: model.gpuHistory, maxValue: 100, color: Palette.gpu)
        }
    }

    private var topApps: some View {
        let rows: [Ranked]? = tab == "mem" ? model.memTop : tab == "cpu" ? model.cpuTop : model.netTop
        let color = tab == "mem" ? Palette.mem : tab == "cpu" ? Palette.cpu : Palette.net
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(T("지금 많이 쓰는 앱", "Top apps")).font(.system(size: 14, weight: .bold))
                Spacer()
                Picker("", selection: $tab) {
                    Text(T("인터넷", "Network")).tag("net")
                    Text(T("메모리", "Memory")).tag("mem")
                    Text("CPU").tag("cpu")
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Group {
                if let rows, let top = rows.first?.value, top > 0 {
                    VStack(spacing: 8) {
                        ForEach(rows) { r in
                            RankRow(rank: r, fraction: r.value / top, color: color, value: valueText(r.value))
                        }
                    }
                } else {
                    Text(rows == nil ? T("재는 중…", "Measuring…") : T("지금은 쓰는 앱이 없어요", "Nothing is using it right now"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 178, alignment: .top)
        }
    }

    private func valueText(_ v: Double) -> String {
        switch tab {
        case "mem": return memText(v)
        case "cpu": return "\(Int(v.rounded()))%"
        default: return rateText(v)
        }
    }

    private var todayBox: some View {
        HStack {
            Text(T("오늘 쓴 데이터", "Data used today")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Spacer()
            Text("↓ \(dataText(model.today.down))   ↑ \(dataText(model.today.up))")
                .font(.system(size: 13, weight: .bold)).monospacedDigit()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
    }

    private var footer: some View {
        HStack {
            Button(T("활동 모니터 열기", "Open Activity Monitor")) {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            }
            .buttonStyle(.plain).foregroundStyle(Palette.net)
            Spacer()
            Button(T("설정", "Settings"), action: openSettings).buttonStyle(.plain).foregroundStyle(.secondary)
            Button(T("종료", "Quit")) { NSApp.terminate(nil) }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.leading, 12)
        }
        .font(.system(size: 12, weight: .medium))
    }
}

struct Tile<Graph: View>: View {
    let color: Color
    let label: String
    let value: String
    let unit: String
    let caption: String
    @ViewBuilder let graph: Graph

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 24, weight: .bold)).monospacedDigit()
                Text(unit).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            graph.frame(height: 26)
            Text(caption).font(.system(size: 11)).foregroundStyle(.secondary).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.06)))
    }
}

/// 최근 1분 흐름. 값이 쌓이는 동안은 오른쪽부터 채운다.
struct Sparkline: View {
    let values: [Double]
    let maxValue: Double
    let color: Color

    var body: some View {
        GeometryReader { g in
            let pts = points(g.size)
            ZStack {
                if let first = pts.first, let last = pts.last {
                    Path { p in
                        p.move(to: CGPoint(x: first.x, y: g.size.height))
                        // addLines 는 새 선을 시작해서 아래 모서리와 이어지지 않으므로 한 점씩 잇는다
                        for pt in pts { p.addLine(to: pt) }
                        p.addLine(to: CGPoint(x: last.x, y: g.size.height))
                        p.closeSubpath()
                    }
                    .fill(color.opacity(0.16))
                    Path { p in p.addLines(pts) }
                        .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private func points(_ s: CGSize) -> [CGPoint] {
        let n = Model.historyLength
        let vals = Array(values.suffix(n))
        guard vals.count > 1 else { return [] }
        let step = s.width / CGFloat(n - 1)
        let start = CGFloat(n - vals.count) * step
        return vals.enumerated().map { i, v in
            CGPoint(x: start + CGFloat(i) * step, y: s.height - 1 - CGFloat(min(1, max(0, v / max(maxValue, 0.0001)))) * (s.height - 2))
        }
    }
}

struct Bar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(color).frame(width: max(height, g.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: height)
    }
}

struct RankRow: View {
    let rank: Ranked
    let fraction: Double
    let color: Color
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: Icons.shared.icon(for: rank.group)).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(rank.group.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Bar(fraction: fraction, color: color, height: 4)
            }
            Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 76, alignment: .trailing)
        }
    }
}

final class Icons {
    static let shared = Icons()
    private var cache: [String: NSImage] = [:]

    func icon(for g: AppGroup) -> NSImage {
        if let c = cache[g.id] { return c }
        let img: NSImage
        if let p = g.iconPath { img = NSWorkspace.shared.icon(forFile: p) }
        else { img = NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app") }
        cache[g.id] = img
        return img
    }
}

// MARK: - 설정 창

struct SettingsRoot: View {
    @AppStorage(Lang.key) private var language = Lang.auto.rawValue
    var body: some View { SettingsView().id(language) }
}

struct SettingsView: View {
    @AppStorage(BarShows.key) private var barShows = BarShows.net.rawValue
    @AppStorage(lowMemoryAlertKey) private var alert = true
    @AppStorage(Lang.key) private var language = Lang.auto.rawValue
    @State private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Picker(T("메뉴 막대에 보일 것", "Show in menu bar"), selection: $barShows) {
                ForEach(BarShows.allCases) { Text($0.name).tag($0.rawValue) }
            }
            Toggle(T("메모리가 모자라면 알려 주기", "Notify me when memory runs low"), isOn: $alert)
                .onChange(of: alert) { _, on in if on { Model.requestAlerts() } }
            Toggle(T("로그인할 때 열기", "Open at login"), isOn: $login)
                .onChange(of: login) { _, on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { login = SMAppService.mainApp.status == .enabled }
                }
            Picker(T("언어", "Language"), selection: Binding(get: { Lang(rawValue: language) ?? .auto }, set: { Lang.choice = $0; language = $0.rawValue })) {
                ForEach(Lang.allCases) { Text($0.name).tag($0) }
            }
            LabeledContent(T("업데이트", "Updates")) {
                Button(T("지금 확인", "Check Now")) { Updates.check() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
    }
}
