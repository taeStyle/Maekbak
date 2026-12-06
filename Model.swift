// 1초마다 수치를 읽어 화면에 넘겨 주는 부분. 창이 열려 있을 때만 앱별 수치(nettop, 프로세스 목록)를 읽는다.
import Foundation
import Combine
import UserNotifications

enum BarShows: String, CaseIterable, Identifiable {
    case net, mem, cpu, gpu, icon
    var id: String { rawValue }
    static let key = "barShows"
    static var current: BarShows { BarShows(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .net }
    var name: String {
        switch self {
        case .net: return T("인터넷 속도", "Network speed")
        case .mem: return T("남은 메모리", "Free memory")
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .icon: return T("아이콘만", "Icon only")
        }
    }
}

let lowMemoryAlertKey = "lowMemoryAlert"
var lowMemoryAlertOn: Bool { UserDefaults.standard.object(forKey: lowMemoryAlertKey) as? Bool ?? true }

final class Model: ObservableObject {
    static let historyLength = 60

    @Published var down = 0.0
    @Published var up = 0.0
    @Published var netHistory: [Double] = []
    @Published var cpu = 0.0
    @Published var cpuHistory: [Double] = []
    @Published var memory = Memory(total: Double(ProcessInfo.processInfo.physicalMemory), used: 0, pressure: 1)
    @Published var gpu: Double?
    @Published var gpuHistory: [Double] = []
    @Published var verdict = judge(pressure: 1, cpu: 0, gpu: nil)
    @Published var today: Today
    /// nil 은 아직 재는 중.
    @Published var netTop: [Ranked]?
    @Published var memTop: [Ranked]?
    @Published var cpuTop: [Ranked]?

    let cores = ProcessInfo.processInfo.activeProcessorCount

    private let cpuMeter = CPUMeter()
    private let procs = ProcSampler()
    private let netTop_ = NetTop()
    private let netCounter = NetCounter()
    private var lastNetAt: Date?
    private var gate = AlertGate()
    private var ticks = 0

    init() {
        if let d = UserDefaults.standard.data(forKey: "today"), let t = try? JSONDecoder().decode(Today.self, from: d) { today = t }
        else { today = Today(day: dayKey(Date())) }
        netTop_.onSample = { [weak self] rows in self?.takeNet(rows) }
    }

    /// 창이 열리고 닫힐 때 앱별 측정을 켜고 끈다.
    var isOpen = false {
        didSet {
            guard isOpen != oldValue else { return }
            if isOpen {
                procs.reset()
                netTop = nil; cpuTop = nil
                netTop_.start()
                sampleProcs()
            } else {
                netTop_.stop()
            }
        }
    }

    func tick(now: Date = Date()) {
        ticks += 1
        if let d = netCounter.delta(), let at = lastNetAt {
            let dt = max(0.2, now.timeIntervalSince(at))
            down = d.down / dt
            up = d.up / dt
            today.add(down: d.down, up: d.up, day: dayKey(now))
            push(&netHistory, down)
        }
        lastNetAt = now
        if let c = cpuMeter.percent() { cpu = c; push(&cpuHistory, c) }
        if let m = readMemory() { memory = m }
        gpu = readGPU()
        if let gpu { push(&gpuHistory, gpu) }
        verdict = judge(pressure: memory.pressure, cpu: recent(cpuHistory), gpu: gpu == nil ? nil : recent(gpuHistory))
        if gate.update(verdict.level, now: now) && lowMemoryAlertOn { notifyLowMemory() }
        if ticks % 10 == 0 { saveToday() }
        if isOpen { sampleProcs() }
    }

    func saveToday() {
        if let d = try? JSONEncoder().encode(today) { UserDefaults.standard.set(d, forKey: "today") }
    }

    private func push(_ a: inout [Double], _ v: Double) {
        a.append(v)
        if a.count > Self.historyLength { a.removeFirst(a.count - Self.historyLength) }
    }

    /// 최근 5초 평균. 잠깐 튀는 값으로 상태가 깜박이지 않게 한다.
    private func recent(_ a: [Double]) -> Double {
        let s = a.suffix(5)
        return s.isEmpty ? 0 : s.reduce(0, +) / Double(s.count)
    }

    private func sampleProcs() {
        let list = procs.sample()
        memTop = topGroups(list.map { ($0.group, $0.memory) })
        if list.contains(where: { $0.cpu != nil }) {
            // 프로세스 CPU 는 코어 하나 기준이라(여러 코어면 100% 넘음) 위 칸처럼 맥 전체 기준으로 나눈다.
            let n = Double(max(1, cores))
            cpuTop = topGroups(list.compactMap { p in p.cpu.map { (p.group, $0 / n) } })
        }
    }

    private func takeNet(_ rows: [NetRow]) {
        guard isOpen else { return }
        netTop = topGroups(rows.map { (procs.groups.group(for: $0.pid), $0.down + $0.up) })
    }

    // MARK: 알림

    static func requestAlerts() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notifyLowMemory() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let top = topGroups(ProcSampler().sample().map { ($0.group, $0.memory) }, limit: 2)
        let c = UNMutableNotificationContent()
        c.title = T("메모리가 모자라요", "Memory is running low")
        if top.isEmpty {
            c.body = T("안 쓰는 앱을 닫으면 맥이 다시 빨라져요.", "Quitting apps you aren't using will speed your Mac up again.")
        } else {
            let names = top.map { "\($0.group.name) (\(memText($0.value)))" }.joined(separator: ", ")
            c.body = T("많이 쓰는 앱: \(names). 안 쓰는 앱을 닫으면 맥이 다시 빨라져요.",
                       "Using the most: \(names). Quitting apps you aren't using will speed your Mac up again.")
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "lowMemory", content: c, trigger: nil))
    }
}
