// 맥박의 측정 부분. 화면과 상관없는 계산은 모두 여기 있고, Tests.swift 가 이 파일만으로 검사한다.
// 인터넷·CPU·메모리·GPU 수치는 모두 맥에 들어 있는 도구(커널 통계, IOKit, /usr/bin/nettop)에서 읽는다.
import Foundation
import Darwin
import IOKit

let appName = "Maekbak"

// MARK: - 글자로 바꾸기

/// 소수점 한 자리는 100보다 작을 때만 붙인다. 99.96 처럼 반올림하면 100.0 이 되는 값은 100 으로 쓴다.
func number(_ v: Double) -> String {
    v < 99.95 ? String(format: "%.1f", v) : String(format: "%.0f", v)
}

/// 초당 바이트를 "12.4", "MB/s" 로 나눈다. 인터넷 속도는 1000 단위(맥의 Finder 와 같다).
func rateParts(_ bytesPerSecond: Double) -> (value: String, unit: String) {
    let units = ["KB/s", "MB/s", "GB/s"]
    var v = max(0, bytesPerSecond) / 1000, i = 0
    while v >= 999.5 && i < units.count - 1 { v /= 1000; i += 1 }
    return (number(v), units[i])
}

func rateText(_ bytesPerSecond: Double) -> String {
    let p = rateParts(bytesPerSecond)
    return "\(p.value) \(p.unit)"
}

/// 주고받은 데이터 양. "3.2 GB", "410 MB".
func dataText(_ bytes: Double) -> String {
    let units = ["KB", "MB", "GB", "TB"]
    var v = max(0, bytes) / 1000, i = 0
    while v >= 999.5 && i < units.count - 1 { v /= 1000; i += 1 }
    return "\(number(v)) \(units[i])"
}

/// 메모리 양. 활동 모니터처럼 1024 단위. 1 GB 아래는 MB 로 쓴다.
func memText(_ bytes: Double) -> String {
    let gb = bytes / 1_073_741_824
    return gb >= 1 ? String(format: "%.1f GB", gb) : String(format: "%.0f MB", bytes / 1_048_576)
}

// MARK: - 맥 상태 한 줄

enum Level: Int { case calm, busy, tight }

struct Verdict: Equatable {
    let level: Level
    let title: String
    let detail: String
}

/// 메모리 압박(1 보통, 2 경고, 4 위험), 최근 몇 초의 CPU·GPU 평균으로 맥 상태를 쉬운 말로 정한다.
func judge(pressure: Int, cpu: Double, gpu: Double?) -> Verdict {
    if pressure >= 4 {
        return Verdict(level: .tight, title: T("메모리 부족", "Low memory"),
                       detail: T("안 쓰는 앱을 닫아 보세요", "Try quitting apps you aren't using"))
    }
    if pressure >= 2 {
        return Verdict(level: .busy, title: T("조금 바쁨", "A bit busy"),
                       detail: T("메모리가 빠듯해요", "Memory is getting tight"))
    }
    if cpu >= 80 {
        return Verdict(level: .busy, title: T("조금 바쁨", "A bit busy"),
                       detail: T("CPU를 많이 쓰고 있어요", "The CPU is working hard"))
    }
    if let gpu, gpu >= 85 {
        return Verdict(level: .busy, title: T("조금 바쁨", "A bit busy"),
                       detail: T("GPU를 많이 쓰고 있어요", "The GPU is working hard"))
    }
    return Verdict(level: .calm, title: T("여유 있음", "All good"),
                   detail: T("지금은 맥이 한가해요", "Your Mac has room to spare"))
}

func pressureText(_ pressure: Int) -> String {
    pressure >= 4 ? T("압박 매우 높음", "Pressure critical")
        : pressure >= 2 ? T("압박 높음", "Pressure high") : T("압박 낮음", "Pressure low")
}

func loadText(_ percent: Double) -> String {
    percent < 20 ? T("한가함", "Idle") : percent < 60 ? T("보통", "Moderate") : T("바쁨", "Busy")
}

/// 메모리가 10초 넘게 모자라면 한 번 알린다. 그 뒤 5분 동안 괜찮아야 다시 알릴 수 있다.
struct AlertGate {
    private var tightSince: Date?
    private var okaySince: Date?
    private(set) var armed = true

    mutating func update(_ level: Level, now: Date) -> Bool {
        if level == .tight {
            okaySince = nil
            let since = tightSince ?? now
            tightSince = since
            if armed && now.timeIntervalSince(since) >= 10 { armed = false; return true }
        } else {
            tightSince = nil
            if !armed {
                let since = okaySince ?? now
                okaySince = since
                if now.timeIntervalSince(since) >= 300 { armed = true; okaySince = nil }
            }
        }
        return false
    }
}

// MARK: - 오늘 쓴 데이터

struct Today: Codable, Equatable {
    var day: String
    var down: Double = 0
    var up: Double = 0

    mutating func add(down d: Double, up u: Double, day today: String) {
        if day != today { self = Today(day: today) }
        down += d
        up += u
    }
}

func dayKey(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

// MARK: - 앱 단위로 묶기

/// 많이 쓰는 앱 목록의 한 줄. 같은 앱의 도우미 프로세스는 한 줄로 묶는다.
struct AppGroup: Hashable {
    let id: String
    let name: String
    let iconPath: String?
    static func == (a: AppGroup, b: AppGroup) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    static var system: AppGroup { AppGroup(id: "system", name: T("macOS 시스템", "macOS system"), iconPath: nil) }
}

struct Ranked: Identifiable, Equatable {
    let group: AppGroup
    let value: Double
    var id: String { group.id }
}

/// 경로에서 가장 바깥 .app 을 찾는다. 크롬 도우미처럼 앱 안의 앱도 바깥 앱으로 묶인다.
/// 크롬처럼 실행 중에 임시 폴더로 복사본(이름.app.bundle)을 만드는 앱은 /Applications 의 원래 앱으로 돌린다.
func appBundle(of path: String) -> String? {
    let app = path.range(of: ".app/"), clone = path.range(of: ".app.bundle/")
    if let clone, app == nil || clone.lowerBound < app!.lowerBound {
        let base = String(path[..<clone.lowerBound])
        let name = (base as NSString).lastPathComponent
        for dir in ["/Applications", NSHomeDirectory() + "/Applications"] {
            let real = "\(dir)/\(name).app"
            if FileManager.default.fileExists(atPath: real) { return real }
        }
        return base + ".app.bundle"
    }
    if let app { return String(path[..<app.lowerBound]) + ".app" }
    return path.hasSuffix(".app") ? path : nil
}

func isSystemPath(_ path: String) -> Bool {
    path.isEmpty || ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/", "/private/var/db/"].contains { path.hasPrefix($0) }
}

/// 앱별로 더하고 큰 순서로 몇 개만 남긴다.
func topGroups(_ items: [(AppGroup, Double)], limit: Int = 5) -> [Ranked] {
    var sum: [AppGroup: Double] = [:]
    for (g, v) in items { sum[g, default: 0] += v }
    return sum.filter { $0.value > 0 }
        .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.name < $1.key.name }
        .prefix(limit).map { Ranked(group: $0.key, value: $0.value) }
}

/// 프로세스 번호를 앱으로 바꾼다. 사파리 탭처럼 다른 프로세스가 대신 일하면, 맥이 기록해 둔 "책임 프로세스"로 묶는다.
final class ProcessGroups {
    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsible: Responsible? = {
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(f, to: Responsible.self)
    }()
    private var names: [String: String] = [:]

    func path(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
    }

    func group(for pid: pid_t) -> AppGroup {
        var owner = pid
        if let f = Self.responsible { let r = f(pid); if r > 0 { owner = r } }
        let own = path(pid)
        return group(own: own, owner: owner == pid ? own : path(owner))
    }

    /// own 은 프로세스 자신의 경로, owner 는 그 프로세스를 띄운 책임 프로세스의 경로.
    /// 1) 와인으로 돌리는 윈도 프로그램(.exe)은 그 이름으로  2) 책임 프로세스의 앱  3) 자기 앱
    /// 4) 맥 시스템 파일이면 "macOS 시스템"  5) 나머지는 실행 파일 이름으로 묶는다.
    func group(own: String, owner: String) -> AppGroup {
        if own.lowercased().hasSuffix(".exe") {
            let name = ((own as NSString).lastPathComponent as NSString).deletingPathExtension
            return AppGroup(id: "exe:" + name.lowercased(), name: name, iconPath: appBundle(of: owner))
        }
        if let app = appBundle(of: owner) ?? appBundle(of: own) { return AppGroup(id: app, name: appName(app), iconPath: app) }
        let p = own.isEmpty ? owner : own
        if isSystemPath(p) { return .system }
        return AppGroup(id: p, name: (p as NSString).lastPathComponent, iconPath: p)
    }

    private func appName(_ app: String) -> String {
        if let n = names[app] { return n }
        var n = FileManager.default.displayName(atPath: app)
        for ext in [".app.bundle", ".app"] where n.hasSuffix(ext) { n = String(n.dropLast(ext.count)) }
        names[app] = n
        return n
    }
}

// MARK: - 앱별 메모리와 CPU

struct ProcUse {
    let group: AppGroup
    let memory: Double
    let cpu: Double?
}

func allPids() -> [pid_t] {
    let n = proc_listallpids(nil, 0)
    guard n > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(n) + 64)
    let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    return Array(pids.prefix(Int(max(0, got)))).filter { $0 > 0 }
}

final class ProcSampler {
    let groups = ProcessGroups()
    private var last: [pid_t: UInt64] = [:]
    private var lastAt: UInt64 = 0
    /// 커널 시간 단위를 나노초로 바꾸는 비율(애플 실리콘은 1이 아니다).
    private let tick: Double = {
        var t = mach_timebase_info_data_t()
        mach_timebase_info(&t)
        return Double(t.numer) / Double(t.denom)
    }()

    func reset() { last = [:]; lastAt = 0 }

    /// 다른 사용자(루트)의 프로세스는 읽을 수 없어서 빠진다.
    func sample() -> [ProcUse] {
        let now = mach_absolute_time()
        let elapsed = lastAt == 0 ? 0 : Double(now - lastAt) * tick
        var next: [pid_t: UInt64] = [:]
        var out: [ProcUse] = []
        for pid in allPids() {
            var info = rusage_info_v2()
            let rc = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard rc == 0 else { continue }
            let t = info.ri_user_time &+ info.ri_system_time
            next[pid] = t
            var cpu: Double?
            if elapsed > 0, let prev = last[pid], t >= prev { cpu = Double(t - prev) * tick / elapsed * 100 }
            out.append(ProcUse(group: groups.group(for: pid), memory: Double(info.ri_phys_footprint), cpu: cpu))
        }
        last = next
        lastAt = now
        return out
    }
}

// MARK: - 맥 전체 수치

/// 모든 코어를 합친 CPU 사용률(0~100). 처음 한 번은 비교할 값이 없어서 nil.
final class CPUMeter {
    private var last: (busy: UInt64, total: UInt64)?

    func percent() -> Double? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var n: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &n) == KERN_SUCCESS, let info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(Int(n) * MemoryLayout<integer_t>.stride)) }
        var busy: UInt64 = 0, total: UInt64 = 0
        for i in 0..<Int(count) {
            let b = i * Int(CPU_STATE_MAX)
            func v(_ s: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[b + Int(s)])) }
            let used = v(CPU_STATE_USER) + v(CPU_STATE_SYSTEM) + v(CPU_STATE_NICE)
            busy += used
            total += used + v(CPU_STATE_IDLE)
        }
        defer { last = (busy, total) }
        guard let last, total > last.total, busy >= last.busy else { return nil }
        return min(100, Double(busy - last.busy) / Double(total - last.total) * 100)
    }
}

struct Memory: Equatable {
    var total: Double
    var used: Double
    var pressure: Int
    var free: Double { max(0, total - used) }
}

private func sysctlInt32(_ name: String) -> Int? {
    var v: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &v, &size, nil, 0) == 0 ? Int(v) : nil
}

/// 사용 중 = 앱 메모리 + 고정 메모리 + 압축된 메모리. 활동 모니터의 "사용된 메모리"와 같은 계산이다.
func readMemory() -> Memory? {
    var vm = vm_statistics64_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
    let rc = withUnsafeMutablePointer(to: &vm) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
    }
    guard rc == KERN_SUCCESS else { return nil }
    let page = Double(vm_kernel_page_size)
    let app = Double(vm.internal_page_count) - Double(vm.purgeable_count)
    let used = (max(0, app) + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page
    return Memory(total: Double(ProcessInfo.processInfo.physicalMemory), used: used,
                  pressure: sysctlInt32("kern.memorystatus_vm_pressure_level") ?? 1)
}

/// GPU 사용률(0~100). 그래픽 장치가 알려 주지 않으면 nil.
func readGPU() -> Double? {
    var iter: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(iter) }
    var best: Double?
    while case let s = IOIteratorNext(iter), s != 0 {
        defer { IOObjectRelease(s) }
        guard let p = IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any],
            let u = p["Device Utilization %"] as? NSNumber else { continue }
        best = max(best ?? 0, u.doubleValue)
    }
    return best
}

/// 커널이 주는 장치별 합계는 32비트라 4GB 마다 0 으로 돌아간다. 돌아갔으면 그만큼 더해 준다.
func counterDelta(old: UInt64, new: UInt64) -> UInt64 {
    if new >= old { return new - old }
    return old <= UInt64(UInt32.max) ? (UInt64(UInt32.max) + 1 - old) + new : 0
}

/// 와이파이·유선 등 실제 네트워크 장치로 받은/보낸 바이트. 루프백과 VPN 가상 장치는 빼서 두 번 세지 않는다.
func readNetCounters() -> [UInt16: (down: UInt64, up: UInt64)] {
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
    var len = 0
    guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return [:] }
    var buf = [UInt8](repeating: 0, count: len)
    guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return [:] }
    var out: [UInt16: (down: UInt64, up: UInt64)] = [:]
    buf.withUnsafeBytes { raw in
        var off = 0
        while off + MemoryLayout<if_msghdr>.size <= len {
            let h = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr.self)
            guard h.ifm_msglen > 0 else { break }
            if Int32(h.ifm_type) == RTM_IFINFO2, off + MemoryLayout<if_msghdr2>.size <= len {
                let m = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr2.self)
                let ethernet: UInt8 = 6 // IFT_ETHER: 와이파이와 유선 랜
                if m.ifm_flags & IFF_LOOPBACK == 0 && m.ifm_data.ifi_type == ethernet {
                    out[m.ifm_index] = (m.ifm_data.ifi_ibytes, m.ifm_data.ifi_obytes)
                }
            }
            off += Int(h.ifm_msglen)
        }
    }
    return out
}

/// 지난번 읽은 뒤로 주고받은 바이트. 처음 한 번은 nil.
final class NetCounter {
    private var last: [UInt16: (down: UInt64, up: UInt64)]?

    func delta() -> (down: Double, up: Double)? {
        let now = readNetCounters()
        defer { last = now }
        guard let last else { return nil }
        var d: UInt64 = 0, u: UInt64 = 0
        for (i, v) in now {
            guard let o = last[i] else { continue }
            d += counterDelta(old: o.down, new: v.down)
            u += counterDelta(old: o.up, new: v.up)
        }
        return (Double(d), Double(u))
    }
}

// MARK: - 앱별 인터넷 (nettop)

struct NetRow: Equatable {
    let name: String
    let pid: pid_t
    let down: Double
    let up: Double
}

/// nettop 한 줄 "Notes.2621,321133,229921," 을 읽는다. 머리줄이나 깨진 줄은 nil.
func parseNettopLine(_ line: String) -> NetRow? {
    let parts = line.split(separator: ",", omittingEmptySubsequences: false)
    guard parts.count >= 3, let down = Double(parts[1]), let up = Double(parts[2]) else { return nil }
    let id = parts[0]
    guard let dot = id.lastIndex(of: "."), let pid = Int32(id[id.index(after: dot)...]) else { return nil }
    return NetRow(name: String(id[..<dot]), pid: pid, down: down, up: up)
}

/// nettop 이 찍은 글을 묶음으로 나눠 마지막 묶음만 돌려준다. 첫 묶음은 켜진 뒤 누적값이라 두 묶음 이상일 때만 쓴다.
func parseNettopOutput(_ text: String) -> [NetRow]? {
    var blocks: [[NetRow]] = []
    for line in text.split(separator: "\n") {
        if line.hasPrefix(",") { blocks.append([]) }
        else if let r = parseNettopLine(String(line)), !blocks.isEmpty { blocks[blocks.count - 1].append(r) }
    }
    return blocks.count >= 2 ? blocks.last : nil
}

/// 창이 열려 있는 동안 nettop 을 1초짜리로 계속 돌려 앱별로 주고받은 양을 받는다.
/// (계속 켜 두면 출력이 파이프에 쌓여 늦게 오므로, 짧게 돌리고 끝날 때 읽는다.)
final class NetTop {
    var onSample: (([NetRow]) -> Void)?
    private(set) var running = false
    private var proc: Process?

    func start() {
        guard !running else { return }
        running = true
        runOnce()
    }

    func stop() {
        running = false
        if let p = proc, p.isRunning { p.terminate() }
        proc = nil
    }

    private func runOnce() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        p.arguments = ["-P", "-d", "-L", "2", "-s", "1", "-x", "-n", "-t", "wifi", "-t", "wired", "-J", "bytes_in,bytes_out"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        proc = p
        DispatchQueue.global(qos: .utility).async { [weak self] in
            do { try p.run() } catch { DispatchQueue.main.async { self?.running = false }; return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let rows = parseNettopOutput(String(decoding: data, as: UTF8.self))
            DispatchQueue.main.async {
                guard let self, self.running else { return }
                if let rows { self.onSample?(rows) }
                self.runOnce()
            }
        }
    }
}
