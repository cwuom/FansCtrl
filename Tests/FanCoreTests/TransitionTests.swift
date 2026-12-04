import Testing
@testable import FanCore

/// 回归：切换档位时转速不能突变（用户反馈“切换档位时忽然有噪音”）
@Suite struct TransitionTests {
    private let spec = FanSpec(index: 0, minRPM: 2317, maxRPM: 6550)
    private var up: Double { ControllerTuning.appleSilicon.rampUpPerSecond }
    private var down: Double { ControllerTuning.appleSilicon.rampDownPerSecond }

    private func fans(actual: Double?, system: Double? = nil) -> [FanSample] {
        [FanSample(spec: spec, actualRPM: actual, systemTargetRPM: system)]
    }

    /// 驱动若干步，返回每步的目标转速（nil 表示交还系统）
    private func run(_ c: inout FanController, _ profile: FanProfile, temp: Double, from t0: Double, steps: Int,
                     actual: inout Double) -> [Double?] {
        var out: [Double?] = []
        for i in 0..<steps {
            let d = c.step(profile: profile, temp: temp, thermal: .nominal, fans: fans(actual: actual), now: t0 + Double(i) * 2)
            let target = d.targets?[0]
            if let target { actual = target }
            out.append(target)
        }
        return out
    }

    @Test func maxProfileRampsUpInsteadOfJumping() throws {
        var c = FanController()
        let d = c.step(profile: .max, temp: 60, thermal: .nominal, fans: fans(actual: 2400, system: 2400), now: 0)
        let first = try #require(d.targets?[0])
        #expect(first <= 2400 + up * 2 + 1)
    }

    @Test func manualToCapNeverHandsBackInBetween() {
        var c = FanController()
        var actual = 2400.0
        _ = run(&c, .performance, temp: 85, from: 0, steps: 10, actual: &actual)
        #expect(actual > 4000)
        c.profileChanged()
        let targets = run(&c, .library, temp: 85, from: 20, steps: 20, actual: &actual)
        #expect(!targets.contains(where: { $0 == nil }), "从手动档切到封顶档不能先交还系统（会被系统突然拉高）")
        var prev = 4000.0
        for t in targets.compactMap({ $0 }) {
            #expect(prev - t <= down * 2 + 1, "降速必须平滑")
            prev = t
        }
        #expect(abs(actual - (2317 + 0.12 * (6550 - 2317))) <= 80, "最终平滑落到封顶值")
    }

    @Test func profileChangeKeepsContinuity() throws {
        var c = FanController()
        var actual = 2400.0
        _ = run(&c, .performance, temp: 85, from: 0, steps: 10, actual: &actual)
        let before = actual
        c.profileChanged()
        let d = c.step(profile: .balanced, temp: 85, thermal: .nominal, fans: fans(actual: before), now: 20)
        let after = try #require(d.targets?[0])
        #expect(abs(after - before) <= max(up, down) * 2 + 1)
    }

    @Test func capReleasesOnlyWhenTrulyCool() {
        var c = FanController()
        _ = c.step(profile: .library, temp: 85, thermal: .nominal, fans: fans(actual: 5000, system: 5000), now: 0)
        var d = ControlDecision.automatic(.system)
        for i in 1...30 {
            d = c.step(profile: .library, temp: 66, thermal: .nominal, fans: fans(actual: 2830), now: Double(i) * 2)
        }
        #expect(d.state == .capped, "66°C 时系统多半仍想高转速，交还会立刻再被封顶，造成忽高忽低")
        for i in 31...60 {
            d = c.step(profile: .library, temp: 50, thermal: .nominal, fans: fans(actual: 2830), now: Double(i) * 2)
        }
        #expect(d == .automatic(.system))
    }

    /// 回归：图书馆档高负载后降温，系统自身调速仍处于高转速状态，交还时风扇被拉到 6000 RPM，
    /// 随即又被封顶、再交还，2～6k 来回抖一分多钟（用户反馈“图书馆有时会非常吵”）
    @Test func capDoesNotFlapWhenSystemIsStillWoundUp() {
        var c = FanController()
        let ceiling = 2317 + 0.12 * (6550 - 2317)
        // 模拟系统：被交还时立刻要 6000 并把风扇拉上去；手动时风扇跟随写入的目标
        var actual = 5000.0
        var auto = true
        var handBacks = 0
        var loudTicks = 0
        for i in 0..<90 {
            let temp = i < 5 ? 90.0 : 52.0
            let d = c.step(profile: .library, temp: temp, thermal: .nominal,
                           fans: fans(actual: actual, system: auto ? 6000 : nil), now: Double(i) * 2)
            if let t = d.targets?[0] {
                if auto && i >= 5 {
                    #expect(abs(t - ceiling) <= 1, "交还失败后直接压回封顶，不从 6000 慢慢降")
                }
                actual = t
                auto = false
            } else {
                if !auto { handBacks += 1 }
                auto = true
                actual = 6000
            }
            if i >= 5 && actual > ceiling + 100 { loudTicks += 1 }
        }
        // 180 秒内：冷却驻留后首次尝试，之后按 30s、60s 退避，最多 3 次
        #expect(handBacks <= 3, "交还失败后必须退避，不能每个周期都交还")
        #expect(loudTicks <= handBacks, "每次失败的交还最多吵一个采样周期")
    }

    @Test func successfulHandBackResetsBackoff() {
        var c = FanController()
        var d = c.step(profile: .library, temp: 90, thermal: .nominal, fans: fans(actual: 5000, system: 5000), now: 0)
        var t = 0.0
        // 第一次交还失败
        while d.state == .capped && t < 1000 {
            t += 2
            d = c.step(profile: .library, temp: 52, thermal: .nominal, fans: fans(actual: 2830), now: t)
        }
        t += 2
        d = c.step(profile: .library, temp: 52, thermal: .nominal, fans: fans(actual: 6000, system: 6000), now: t)
        #expect(d.state == .capped)
        // 退避结束后再次交还，这次系统安静
        while d.state == .capped && t < 1000 {
            t += 2
            d = c.step(profile: .library, temp: 52, thermal: .nominal, fans: fans(actual: 2830), now: t)
        }
        for _ in 0..<10 {
            t += 2
            d = c.step(profile: .library, temp: 52, thermal: .nominal, fans: fans(actual: 0, system: 0), now: t)
            #expect(d == .automatic(.system))
        }
        // 再次升温被封顶、降温后，按初始驻留时间交还，而不是沿用翻倍后的退避
        t += 2
        d = c.step(profile: .library, temp: 90, thermal: .nominal, fans: fans(actual: 5000, system: 5000), now: t)
        #expect(d.state == .capped)
        let cappedAt = t
        while d.state == .capped && t < cappedAt + 200 {
            t += 2
            d = c.step(profile: .library, temp: 52, thermal: .nominal, fans: fans(actual: 2830), now: t)
        }
        #expect(d == .automatic(.system))
        #expect(t - cappedAt <= 60)
    }

    /// 回归：图书馆档交还系统期间，系统突然要高转速，风扇在两次控制周期之间已被拉高。
    /// 接管时必须直接压回封顶，而不是从高转速按降速斜率慢慢降（用户反馈“还是会忽然吵一下”）
    @Test func systemSpikeUnderCapIsCutStraightToCeiling() throws {
        var c = FanController()
        let ceiling = (2317 + 0.12 * (6550 - 2317)).rounded()
        var d = c.step(profile: .library, temp: 70, thermal: .nominal, fans: fans(actual: 2500, system: 2500), now: 0)
        #expect(d == .automatic(.system))
        d = c.step(profile: .library, temp: 70, thermal: .nominal, fans: fans(actual: 3600, system: 5000), now: 0.25)
        #expect(d.state == .capped)
        #expect(try #require(d.targets?[0]) == ceiling)
    }

    @Test func fastCheckOnlyFiresWhileCapProfileIsHandedBack() {
        var c = FanController()
        let loud = fans(actual: 2500, system: 4000)
        #expect(c.systemExceedsCap(profile: .library, fans: loud))
        #expect(!c.systemExceedsCap(profile: .library, fans: fans(actual: 2500, system: 2600)), "没超过封顶不接管")
        #expect(!c.systemExceedsCap(profile: .balanced, fans: loud), "曲线档不走封顶逻辑")
        #expect(!c.systemExceedsCap(profile: .library, fans: fans(actual: 2800, system: nil)), "手动模式下看不到系统意图")

        _ = c.step(profile: .library, temp: 70, thermal: .nominal, fans: loud, now: 0)
        #expect(!c.systemExceedsCap(profile: .library, fans: loud), "已在封顶中")

        var hot = FanController()
        #expect(hot.step(profile: .library, temp: 104, thermal: .nominal, fans: loud, now: 0) == .automatic(.released))
        #expect(!hot.systemExceedsCap(profile: .library, fans: loud), "过热放开期间必须让系统全力散热")
    }
}
