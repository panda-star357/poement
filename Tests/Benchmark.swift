import AppKit
import Foundation

// MARK: - 10,000-Draw Rotation Benchmark (Old v1.0 vs New v1.2.1)

private struct BenchmarkMetrics {
    let name: String
    let totalDraws: Int
    let groupCounts: [PoemGroup: Int]
    let uniquePoems: Int
    let totalPool: Int
    let recent300Repeats: Int
    let recent5AuthorRepeats: Int
    let avgDaily160Repeats: Double
    let singlePoemForeignSharePct: Double
}

private func simulateBenchmark(name: String, draws: Int, pool: [NormalizedPoem], picker: (_ history: [NormalizedPoem]) -> NormalizedPoem) -> BenchmarkMetrics {
    var history: [NormalizedPoem] = []
    history.reserveCapacity(draws)
    var groupCounts: [PoemGroup: Int] = [:]
    var recent300Repeats = 0
    var recent5AuthorRepeats = 0
    var uniqueSet = Set<String>()

    let foreignAuthorsCount = Dictionary(grouping: pool.filter { $0.group == .foreign }, by: \.author)
    let singleForeignKeys = Set(foreignAuthorsCount.values.filter { $0.count == 1 }.flatMap { $0.map(\.key) })
    var singleForeignHits = 0

    for _ in 0..<draws {
        let picked = picker(history)
        if history.suffix(300).contains(where: { $0.key == picked.key }) {
            recent300Repeats += 1
        }
        if history.suffix(5).contains(where: { $0.author == picked.author }) {
            recent5AuthorRepeats += 1
        }
        history.append(picked)
        uniqueSet.insert(picked.key)
        groupCounts[picked.group, default: 0] += 1
        if singleForeignKeys.contains(picked.key) {
            singleForeignHits += 1
        }
    }

    var chunkRepeatsTotal = 0
    let chunks = draws / 160
    for c in 0..<chunks {
        let slice = history[(c * 160)..<((c + 1) * 160)]
        let uniq = Set(slice.map(\.key)).count
        chunkRepeatsTotal += (160 - uniq)
    }

    return BenchmarkMetrics(
        name: name,
        totalDraws: draws,
        groupCounts: groupCounts,
        uniquePoems: uniqueSet.count,
        totalPool: pool.count,
        recent300Repeats: recent300Repeats,
        recent5AuthorRepeats: recent5AuthorRepeats,
        avgDaily160Repeats: chunks > 0 ? Double(chunkRepeatsTotal) / Double(chunks) : 0.0,
        singlePoemForeignSharePct: Double(singleForeignHits) * 100.0 / Double(draws)
    )
}

func runBenchmark() -> Int32 {
    let settings = LibraryStore.loadSettings(seedOnly: true)
    let baseEngine = RotationEngine(settings: settings, persistChanges: false)
    baseEngine.reloadLibraries(advanceIfNeeded: false)
    let pool = baseEngine.filteredPool(for: .all)
    guard pool.count > 10 else {
        print("BENCHMARK FAIL: pool too small (\(pool.count))")
        return 1
    }

    let draws = 10_000

    let oldMetrics = simulateBenchmark(name: "旧版 v1.0（均等分类+均等作者+仅避上一首）", draws: draws, pool: pool) { hist in
        let ex = hist.last?.key
        let choices = pool.filter { $0.key != ex }
        let byGroup = Dictionary(grouping: choices, by: \.group)
        let g = byGroup.keys.randomElement()!
        let byAuthor = Dictionary(grouping: byGroup[g]!, by: \.author)
        let a = byAuthor.keys.randomElement()!
        return byAuthor[a]!.randomElement()!
    }

    var eqSettings = settings
    eqSettings.categoryWeightMode = .equal
    eqSettings.balanceCategories = true
    eqSettings.balanceAuthors = true
    eqSettings.useSqrtAuthorWeight = true
    let eqEngine = RotationEngine(settings: eqSettings, persistChanges: false)
    eqEngine.reloadLibraries(advanceIfNeeded: false)
    let eqMetrics = simulateBenchmark(name: "新版 v1.2.1（原均衡模式+√N作者+300首记忆）", draws: draws, pool: pool) { _ in
        eqEngine.next(isManual: false)
        return eqEngine.currentPoem!
    }

    var recSettings = eqSettings
    recSettings.categoryWeightMode = .recommended
    let recEngine = RotationEngine(settings: recSettings, persistChanges: false)
    recEngine.reloadLibraries(advanceIfNeeded: false)
    let recMetrics = simulateBenchmark(name: "新版 v1.2.1（推荐比例 30/15/40/15+动态补偿）", draws: draws, pool: pool) { _ in
        recEngine.next(isManual: false)
        return recEngine.currentPoem!
    }

    print("=== 10,000 次轮播模拟对比（诗库总数：\(pool.count) 首）===")
    for m in [oldMetrics, eqMetrics, recMetrics] {
        let cov = Double(m.uniquePoems) * 100.0 / Double(m.totalPool)
        let cPct = Double(m.groupCounts[.classical] ?? 0) * 100.0 / Double(m.totalDraws)
        let mPct = Double(m.groupCounts[.modernChinese] ?? 0) * 100.0 / Double(m.totalDraws)
        let pPct = Double(m.groupCounts[.privateModern] ?? 0) * 100.0 / Double(m.totalDraws)
        let fPct = Double(m.groupCounts[.foreign] ?? 0) * 100.0 / Double(m.totalDraws)
        print("\n[\(m.name)]")
        print(String(format: "  分类分布: 古典 %.1f%% | 近现代 %.1f%% | 私人现当代 %.1f%% | 外国 %.1f%%", cPct, mPct, pPct, fPct))
        print(String(format: "  作品覆盖: %d / %d (%.1f%%)", m.uniquePoems, m.totalPool, cov))
        print(String(format: "  300首近期重复: %d 次 | 日均160次重复: %.1f 次 | 5首内同作者重复: %d 次", m.recent300Repeats, m.avgDaily160Repeats, m.recent5AuthorRepeats))
        print(String(format: "  16位单首外国诗人总占比: %.2f%%", m.singlePoemForeignSharePct))
    }

    // 5-scenario seasonal simulation (2,000 draws each)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
    let scenarios: [(label: String, seasonalOn: Bool, date: Date)] = [
        ("春季清晨（清明 07:00）", true, cal.date(from: DateComponents(year: 2026, month: 4, day: 5, hour: 7))!),
        ("夏季正午（夏至 13:00）", true, cal.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 13))!),
        ("秋季黄昏（秋分 18:00）", true, cal.date(from: DateComponents(year: 2026, month: 9, day: 23, hour: 18))!),
        ("冬季深夜（冬至 23:30）", true, cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 23, minute: 30))!),
        ("应时关闭基线（同冬至夜）", false, cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 23, minute: 30))!),
    ]

    let simIndex = SeasonalImageryIndex()
    simIndex.rebuildSync(poems: pool)
    let simDraws = 2_000
    print("\n=== 五场景应时选诗模拟（各 \(simDraws) 次，推荐比例 30/15/40/15）===")
    for sc in scenarios {
        var scSettings = recSettings
        scSettings.seasonalSelection = sc.seasonalOn
        let scEngine = RotationEngine(settings: scSettings, persistChanges: false)
        scEngine.reloadLibraries(advanceIfNeeded: false)
        let ctx = SeasonalClock.context(for: sc.date, calendar: cal)
        var seasonalMatchedHits = 0
        let scMetrics = simulateBenchmark(name: sc.label, draws: simDraws, pool: pool) { _ in
            scEngine.next(isManual: false, at: sc.date)
            let p = scEngine.currentPoem!
            if simIndex.weightMultiplier(for: p.key, context: ctx) > 1.001 {
                seasonalMatchedHits += 1
            }
            return p
        }
        let cPct = Double(scMetrics.groupCounts[.classical] ?? 0) * 100.0 / Double(simDraws)
        let mPct = Double(scMetrics.groupCounts[.modernChinese] ?? 0) * 100.0 / Double(simDraws)
        let pPct = Double(scMetrics.groupCounts[.privateModern] ?? 0) * 100.0 / Double(simDraws)
        let fPct = Double(scMetrics.groupCounts[.foreign] ?? 0) * 100.0 / Double(simDraws)
        let hitPct = Double(seasonalMatchedHits) * 100.0 / Double(simDraws)
        print(String(format: "  [%@] 分类 %.1f%%/%.1f%%/%.1f%%/%.1f%% | 应时命中 %.1f%% | 300内重复 %d", sc.label, cPct, mPct, pPct, fPct, hitPct, scMetrics.recent300Repeats))
    }
    return 0
}

