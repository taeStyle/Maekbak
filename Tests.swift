// ./test.sh 로 돌린다. 화면 없이 Core.swift 의 계산과 실제 맥에서 읽은 값이 말이 되는지 본다.
import Foundation

@main enum Tests {
    nonisolated(unsafe) static var failed = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { failed += 1 } }

    static func main() {
        Lang.forced = .ko

        // 글자
        check(rateParts(0) == ("0.0", "KB/s"), "0 바이트는 0.0 KB/s")
        check(rateText(820_000) == "820 KB/s", "820 KB/s")
        check(rateText(12_400_000) == "12.4 MB/s", "12.4 MB/s")
        check(rateText(999_600) == "1.0 MB/s", "999.6 KB/s 는 1.0 MB/s 로 올린다")
        check(rateText(99_960) == "100 KB/s", "99.96 KB/s 는 100 KB/s")
        check(dataText(3_200_000_000) == "3.2 GB", "3.2 GB")
        check(dataText(410_000_000) == "410 MB", "410 MB")
        check(memText(7_408_000_000) == "6.9 GB", "메모리는 1024 단위 GB")
        check(memText(500 * 1_048_576) == "500 MB", "1 GB 아래는 MB")

        // 상태 한 줄
        check(judge(pressure: 1, cpu: 10, gpu: 10).level == .calm, "한가하면 여유")
        check(judge(pressure: 1, cpu: 10, gpu: 10).title == "여유 있음", "여유 있음 글자")
        check(judge(pressure: 2, cpu: 10, gpu: nil).detail == "메모리가 빠듯해요", "메모리 경고는 빠듯함")
        check(judge(pressure: 4, cpu: 10, gpu: nil).level == .tight, "메모리 위험은 부족")
        check(judge(pressure: 1, cpu: 85, gpu: nil).detail == "CPU를 많이 쓰고 있어요", "CPU 바쁨")
        check(judge(pressure: 1, cpu: 10, gpu: 90).detail == "GPU를 많이 쓰고 있어요", "GPU 바쁨")
        Lang.forced = .en
        check(judge(pressure: 1, cpu: 10, gpu: 10).title == "All good", "영어 상태 글자")
        check(AppGroup.system.name == "macOS system", "영어 시스템 이름")
        Lang.forced = .ko

        // 알림은 10초 넘게 모자랄 때 한 번, 5분 괜찮으면 다시
        var gate = AlertGate()
        let t0 = Date(timeIntervalSince1970: 1000)
        check(!gate.update(.tight, now: t0), "모자라자마자는 알리지 않는다")
        check(gate.update(.tight, now: t0 + 11), "10초 넘으면 알린다")
        check(!gate.update(.tight, now: t0 + 30), "같은 일로 두 번 알리지 않는다")
        check(!gate.update(.calm, now: t0 + 40), "괜찮아짐")
        check(!gate.update(.tight, now: t0 + 60) && !gate.update(.tight, now: t0 + 80), "5분이 안 지나면 다시 알리지 않는다")
        _ = gate.update(.calm, now: t0 + 100); _ = gate.update(.calm, now: t0 + 401)
        check(gate.armed, "5분 괜찮으면 다시 알릴 수 있다")

        // 오늘 쓴 데이터는 날이 바뀌면 0부터
        var today = Today(day: "2026-12-06")
        today.add(down: 100, up: 10, day: "2026-12-06")
        today.add(down: 50, up: 5, day: "2026-12-06")
        check(today.down == 150 && today.up == 15, "같은 날은 더한다")
        today.add(down: 7, up: 1, day: "2026-12-07")
        check(today == Today(day: "2026-12-07", down: 7, up: 1), "다음 날은 새로 센다")

        // 앱으로 묶기
        check(appBundle(of: "/Applications/Google Chrome.app/Contents/Frameworks/x/Helpers/Google Chrome Helper.app/Contents/MacOS/h") == "/Applications/Google Chrome.app", "도우미는 바깥 앱으로")
        check(appBundle(of: "/Applications/Safari.app") == "/Applications/Safari.app", ".app 로 끝나는 경로")
        check(appBundle(of: "/usr/sbin/mDNSResponder") == nil, "앱이 아닌 것")
        let pg = ProcessGroups()
        check(pg.group(own: "/System/Library/Frameworks/WebKit.framework/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent", owner: "/Applications/Safari.app/Contents/MacOS/Safari").name == "Safari", "사파리 탭은 사파리로")
        check(pg.group(own: "/private/var/folders/x/T/winetemp-1/eldenring.exe", owner: "/Users/u/Applications/CrossOver/Steam/Steam.app/Contents/MacOS/Steam").name == "eldenring", "윈도 게임은 게임 이름으로")
        check(appBundle(of: "/private/var/folders/x/X/com.x/clone.1/NoSuchApp.app.bundle/Contents/MacOS/NoSuchApp") == "/private/var/folders/x/X/com.x/clone.1/NoSuchApp.app.bundle", "원래 앱이 없는 복사본은 복사본 그대로")
        check(pg.group(own: "/private/var/folders/x/X/c/NoSuchApp.app.bundle/Contents/MacOS/NoSuchApp", owner: "").name == "NoSuchApp", "복사본 이름에서 .app.bundle 빼기")
        check(pg.group(own: "/usr/sbin/mDNSResponder", owner: "/usr/sbin/mDNSResponder") == .system, "시스템 프로그램")
        check(pg.group(own: "/opt/homebrew/bin/node", owner: "/opt/homebrew/bin/node").name == "node", "앱이 아닌 프로그램은 이름으로")
        check(isSystemPath("/usr/libexec/x") && isSystemPath("") && !isSystemPath("/opt/homebrew/bin/node"), "시스템 경로 구분")
        let a = AppGroup(id: "a", name: "A", iconPath: nil), b = AppGroup(id: "b", name: "B", iconPath: nil)
        let top = topGroups([(a, 1), (b, 3), (a, 4), (b, 0)], limit: 5)
        check(top.map(\.group.id) == ["a", "b"] && top[0].value == 5, "앱별로 더해 큰 순서")
        check(topGroups([(a, 0)]).isEmpty, "0 은 빼기")

        // nettop 줄
        check(parseNettopLine("Notes.2621,321133,229921,") == NetRow(name: "Notes", pid: 2621, down: 321133, up: 229921), "nettop 줄 읽기")
        check(parseNettopLine("com.apple.Safari.88,5,6,")?.name == "com.apple.Safari", "이름에 점이 있어도 마지막 점 뒤가 번호")
        check(parseNettopLine(",bytes_in,bytes_out,") == nil, "머리줄은 건너뜀")

        // 실제 맥에서 읽기
        let mem = readMemory()
        check(mem != nil && mem!.total > 1e9 && mem!.used > 0 && mem!.used < mem!.total * 1.05, "메모리 읽기")
        check([1, 2, 4].contains(mem?.pressure ?? 0), "메모리 압박 단계")
        let cpu = CPUMeter()
        _ = cpu.percent()
        usleep(300_000)
        let c = cpu.percent()
        check(c != nil && c! >= 0 && c! <= 100, "CPU 읽기")
        if let g = readGPU() { check(g >= 0 && g <= 100, "GPU 읽기 \(g)") } else { print("--   GPU 값을 알려 주지 않는 맥") }
        check(!readNetCounters().isEmpty, "인터넷 장치 합계 읽기")
        let counter = NetCounter()
        check(counter.delta() == nil, "처음에는 차이가 없다")
        check(counter.delta() != nil, "두 번째부터 차이가 나온다")
        check(counterDelta(old: 100, new: 250) == 150, "합계 차이")
        check(counterDelta(old: 4_294_967_000, new: 200) == 496, "4GB 에서 0 으로 돌아가도 이어서 센다")
        check(parseNettopOutput(",bytes_in,bytes_out,\nA.1,9,9,\n,bytes_in,bytes_out,\nA.1,5,6,\nB.2,0,1,\n") == [NetRow(name: "A", pid: 1, down: 5, up: 6), NetRow(name: "B", pid: 2, down: 0, up: 1)], "nettop 두 번째 묶음만")
        check(parseNettopOutput(",bytes_in,bytes_out,\nA.1,9,9,\n") == nil, "묶음이 하나면 아직 없음")
        let nt = NetTop()
        var got: [NetRow]?
        nt.onSample = { got = $0; nt.stop() }
        nt.start()
        let until = Date().addingTimeInterval(6)
        while got == nil && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        check(got != nil && !got!.isEmpty, "nettop 으로 앱별 인터넷 읽기 \(got?.count ?? 0)개")
        let sampler = ProcSampler()
        let first = sampler.sample()
        check(first.count > 20, "프로세스 읽기 \(first.count)개")
        check(first.allSatisfy { $0.cpu == nil }, "처음에는 CPU 비교값이 없다")
        usleep(300_000)
        let second = sampler.sample()
        check(second.contains { $0.cpu != nil }, "두 번째부터 CPU 가 나온다")
        let memTop = topGroups(second.map { ($0.group, $0.memory) })
        check(memTop.count == 5, "메모리 많이 쓰는 앱 5개")
        print("     메모리 상위:", memTop.map { "\($0.group.name) \(memText($0.value))" }.joined(separator: ", "))

        print(failed == 0 ? "모두 통과" : "\(failed)개 실패")
        exit(failed == 0 ? 0 : 1)
    }
}
