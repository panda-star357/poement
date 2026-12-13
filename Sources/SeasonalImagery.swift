import Foundation

enum Season: String, CaseIterable {
    case spring
    case summer
    case autumn
    case winter
}

enum DayPeriod: String, CaseIterable {
    case dawn
    case morning
    case midday
    case afternoon
    case dusk
    case evening
    case lateNight
}

struct ImageryFlags: OptionSet {
    let rawValue: UInt32

    static let spring    = ImageryFlags(rawValue: 1 << 0)
    static let summer    = ImageryFlags(rawValue: 1 << 1)
    static let autumn    = ImageryFlags(rawValue: 1 << 2)
    static let winter    = ImageryFlags(rawValue: 1 << 3)

    static let dawn      = ImageryFlags(rawValue: 1 << 4)
    static let morning   = ImageryFlags(rawValue: 1 << 5)
    static let midday    = ImageryFlags(rawValue: 1 << 6)
    static let afternoon = ImageryFlags(rawValue: 1 << 7)
    static let dusk      = ImageryFlags(rawValue: 1 << 8)
    static let evening   = ImageryFlags(rawValue: 1 << 9)
    static let lateNight = ImageryFlags(rawValue: 1 << 10)

    static let rain      = ImageryFlags(rawValue: 1 << 11)
    static let snow      = ImageryFlags(rawValue: 1 << 12)
    static let moon      = ImageryFlags(rawValue: 1 << 13)
    static let blossom   = ImageryFlags(rawValue: 1 << 14)
    static let wind      = ImageryFlags(rawValue: 1 << 15)
    static let lotus     = ImageryFlags(rawValue: 1 << 16)
    static let osmanthus = ImageryFlags(rawValue: 1 << 17)
    static let plum      = ImageryFlags(rawValue: 1 << 18)
    static let willow    = ImageryFlags(rawValue: 1 << 19)
    static let cicada    = ImageryFlags(rawValue: 1 << 20)
    static let homesick  = ImageryFlags(rawValue: 1 << 21)
    static let solitude  = ImageryFlags(rawValue: 1 << 22)

    static let allSeasons: ImageryFlags = [.spring, .summer, .autumn, .winter]

    static func forSeason(_ season: Season) -> ImageryFlags {
        switch season {
        case .spring: return .spring
        case .summer: return .summer
        case .autumn: return .autumn
        case .winter: return .winter
        }
    }

    static func forDayPeriod(_ period: DayPeriod) -> ImageryFlags {
        switch period {
        case .dawn: return .dawn
        case .morning: return .morning
        case .midday: return .midday
        case .afternoon: return .afternoon
        case .dusk: return .dusk
        case .evening: return .evening
        case .lateNight: return .lateNight
        }
    }
}

struct SolarTermInfo {
    let name: String
    let season: Season
    let motifFlags: ImageryFlags
}

struct SeasonalContext {
    let season: Season
    let dayPeriod: DayPeriod
    let solarTerm: SolarTermInfo?
}

enum SeasonalClock {
    private static let termSpecs: [(longitude: Double, info: SolarTermInfo)] = [
        (0,   SolarTermInfo(name: "春分", season: .spring, motifFlags: [.spring, .blossom, .willow])),
        (15,  SolarTermInfo(name: "清明", season: .spring, motifFlags: [.spring, .rain, .willow, .homesick])),
        (30,  SolarTermInfo(name: "谷雨", season: .spring, motifFlags: [.spring, .rain, .blossom])),
        (45,  SolarTermInfo(name: "立夏", season: .summer, motifFlags: [.summer, .wind])),
        (60,  SolarTermInfo(name: "小满", season: .summer, motifFlags: [.summer, .rain])),
        (75,  SolarTermInfo(name: "芒种", season: .summer, motifFlags: [.summer, .rain, .cicada])),
        (90,  SolarTermInfo(name: "夏至", season: .summer, motifFlags: [.summer, .lotus, .cicada])),
        (105, SolarTermInfo(name: "小暑", season: .summer, motifFlags: [.summer, .lotus, .cicada])),
        (120, SolarTermInfo(name: "大暑", season: .summer, motifFlags: [.summer, .lotus, .cicada])),
        (135, SolarTermInfo(name: "立秋", season: .autumn, motifFlags: [.autumn, .wind])),
        (150, SolarTermInfo(name: "处暑", season: .autumn, motifFlags: [.autumn, .wind])),
        (165, SolarTermInfo(name: "白露", season: .autumn, motifFlags: [.autumn, .moon, .homesick])),
        (180, SolarTermInfo(name: "秋分", season: .autumn, motifFlags: [.autumn, .moon, .osmanthus])),
        (195, SolarTermInfo(name: "寒露", season: .autumn, motifFlags: [.autumn, .wind, .osmanthus])),
        (210, SolarTermInfo(name: "霜降", season: .autumn, motifFlags: [.autumn, .wind, .solitude])),
        (225, SolarTermInfo(name: "立冬", season: .winter, motifFlags: [.winter, .wind])),
        (240, SolarTermInfo(name: "小雪", season: .winter, motifFlags: [.winter, .snow])),
        (255, SolarTermInfo(name: "大雪", season: .winter, motifFlags: [.winter, .snow, .plum])),
        (270, SolarTermInfo(name: "冬至", season: .winter, motifFlags: [.winter, .snow, .homesick, .solitude])),
        (285, SolarTermInfo(name: "小寒", season: .winter, motifFlags: [.winter, .plum, .snow])),
        (300, SolarTermInfo(name: "大寒", season: .winter, motifFlags: [.winter, .plum, .snow])),
        (315, SolarTermInfo(name: "立春", season: .spring, motifFlags: [.spring, .wind, .blossom])),
        (330, SolarTermInfo(name: "雨水", season: .spring, motifFlags: [.spring, .rain, .willow])),
        (345, SolarTermInfo(name: "惊蛰", season: .spring, motifFlags: [.spring, .rain, .blossom])),
    ]

    /// Apparent solar ecliptic longitude in degrees [0, 360).
    static func solarLongitude(for date: Date) -> Double {
        let jd = 2440587.5 + date.timeIntervalSince1970 / 86400.0
        let d = jd - 2451545.0
        let gDeg = (357.529 + 0.98560028 * d).truncatingRemainder(dividingBy: 360.0)
        let gRad = gDeg * .pi / 180.0
        let q = 280.459 + 0.98564736 * d
        var lambda = (q + 1.915 * sin(gRad) + 0.020 * sin(2 * gRad)).truncatingRemainder(dividingBy: 360.0)
        if lambda < 0 { lambda += 360.0 }
        return lambda
    }

    static func season(for date: Date) -> Season {
        let lambda = solarLongitude(for: date)
        if lambda >= 315 || lambda < 45 { return .spring }
        if lambda < 135 { return .summer }
        if lambda < 225 { return .autumn }
        return .winter
    }

    static func activeSolarTerm(for date: Date) -> SolarTermInfo? {
        let lambda = solarLongitude(for: date)
        var best: (dist: Double, info: SolarTermInfo)?
        for spec in termSpecs {
            let rawDiff = abs(lambda - spec.longitude)
            let dist = min(rawDiff, 360.0 - rawDiff)
            if dist <= 3.0 {
                if best == nil || dist < best!.dist {
                    best = (dist, spec.info)
                }
            }
        }
        return best?.info
    }

    static func dayPeriod(for date: Date, calendar: Calendar = .current) -> DayPeriod {
        let hour = calendar.component(.hour, from: date)
        switch hour {
        case 5..<8:   return .dawn
        case 8..<11:  return .morning
        case 11..<14: return .midday
        case 14..<17: return .afternoon
        case 17..<20: return .dusk
        case 20..<23: return .evening
        default:      return .lateNight
        }
    }

    static func context(for date: Date, calendar: Calendar = .current) -> SeasonalContext {
        SeasonalContext(
            season: season(for: date),
            dayPeriod: dayPeriod(for: date, calendar: calendar),
            solarTerm: activeSolarTerm(for: date)
        )
    }
}

/// Builds and caches a lightweight offline imagery index across the loaded library.
final class SeasonalImageryIndex {
    private let lock = NSLock()
    private var flagsByKey: [String: ImageryFlags] = [:]
    private var rebuildGeneration: UInt64 = 0
    private let workerQueue = DispatchQueue(label: "com.piankeshi.seasonal.index", qos: .utility)

    private struct ZhEntry {
        let units: [UInt16]
        let flag: ImageryFlags
    }

    private static let zhRules: [(flag: ImageryFlags, keywords: [String])] = [
        (.spring,    ["春天", "春日", "春风", "春雨", "春夜", "春水", "春色", "春光", "早春", "暮春", "阳春", "新春", "桃花", "柳絮", "燕子", "清明", "芳草", "东风", "杏花", "萌芽", "杨柳", "立春", "惊蛰", "谷雨", "莺飞"]),
        (.summer,    ["夏天", "夏日", "夏夜", "夏风", "初夏", "盛夏", "长夏", "荷花", "荷叶", "莲花", "采莲", "蝉鸣", "蝉声", "竹影", "骤雨", "纳凉", "榴花", "萤火", "蛙声", "梅雨", "炎夏", "立夏", "夏至", "小暑", "大暑"]),
        (.autumn,    ["秋天", "秋日", "秋风", "秋雨", "秋夜", "秋水", "秋色", "秋月", "秋思", "秋霜", "初秋", "深秋", "暮秋", "桂花", "梧桐", "白露", "寒露", "霜降", "立秋", "落叶", "黄叶", "红叶", "枫叶", "菊花", "重阳", "寒蝉", "西风", "鸿雁", "孤雁", "蟋蟀"]),
        (.winter,    ["冬天", "冬日", "冬夜", "寒冬", "初冬", "残冬", "飞雪", "白雪", "大雪", "小雪", "风雪", "瑞雪", "踏雪", "江雪", "红梅", "腊梅", "寒梅", "梅花", "寒江", "炉火", "围炉", "岁暮", "岁晚", "冰雪", "冰霜", "结冰", "朔风", "腊月", "立冬", "冬至", "小寒", "大寒"]),

        (.dawn,      ["清晨", "晨曦", "晨光", "晨露", "早晨", "朝露", "朝霞", "朝阳", "鸡鸣", "初阳", "日出", "旭日", "拂晓", "破晓", "黎明", "平明", "早行", "晓风", "晓雾", "晓色"]),
        (.morning,   ["山林", "远行", "长途", "晴空", "草木", "青青", "青山", "春山", "早春", "登高", "晴日", "游山", "苍翠"]),
        (.midday,    ["午后", "午睡", "午眠", "昼眠", "正午", "日中", "日午", "闲眠", "庭院", "茶烟", "煮茶", "烹茶", "试茶", "饮茶", "日长", "槐阴", "绿阴"]),
        (.afternoon, ["云影", "白云", "浮云", "流水", "溪水", "小溪", "独坐", "静坐", "书卷", "读书", "偷闲", "松风", "泉声", "竹林", "渔舟"]),
        (.dusk,      ["落日", "日落", "日暮", "夕阳", "晚霞", "黄昏", "傍晚", "薄暮", "斜阳", "残阳", "余晖", "暮色", "暮归", "归舟", "归鸟", "炊烟", "昏鸦"]),
        (.evening,   ["明月", "新月", "残月", "月光", "月色", "月影", "月明", "望月", "对月", "灯火", "孤灯", "青灯", "渔火", "相思", "怀人", "夜色", "夜晚", "窗前", "星河", "银河"]),
        (.lateNight, ["深夜", "夜深", "夜半", "半夜", "午夜", "寂静", "星辰", "繁星", "满天星", "梦境", "入梦", "惊梦", "三更", "五更", "更深", "静夜", "孤灯", "枕上"]),

        (.rain,      ["细雨", "夜雨", "春雨", "秋雨", "烟雨", "微雨", "骤雨", "梅雨", "风雨", "暮雨", "雨声", "下雨", "落雨"]),
        (.snow,      ["飞雪", "白雪", "残雪", "大雪", "小雪", "风雪", "瑞雪", "落雪", "雪花", "踏雪", "江雪", "冰雪"]),
        (.moon,      ["明月", "新月", "残月", "月光", "月色", "月影", "月明", "望月", "对月", "清辉", "婵娟", "秋月"]),
        (.blossom,   ["桃花", "杏花", "梅花", "梨花", "海棠", "樱花", "荷花", "桂花", "菊花", "百花", "繁花", "落花", "花开"]),
        (.wind,      ["清风", "东风", "西风", "朔风", "春风", "秋风", "夏风", "微风", "晚风", "江风", "松风", "寒风", "晓风"]),
        (.lotus,     ["荷花", "荷叶", "莲花", "采莲", "莲叶", "芙蕖", "芙蓉"]),
        (.osmanthus, ["桂花", "木犀", "丹桂", "秋桂"]),
        (.plum,      ["梅花", "寒梅", "红梅", "腊梅", "白梅", "探梅", "暗香", "疏影"]),
        (.willow,    ["杨柳", "柳絮", "垂柳", "新柳", "折柳", "柳丝", "柳色", "柳暗"]),
        (.cicada,    ["蝉鸣", "蝉声", "寒蝉", "秋蝉", "鸣蝉"]),
        (.homesick,  ["故乡", "思乡", "归乡", "还乡", "家山", "乡书", "异乡", "客愁", "羁旅", "万里"]),
        (.solitude,  ["独坐", "孤独", "孤寂", "孤舟", "孤灯", "孤影", "孤雁", "寂寞", "寂静", "静夜", "悄然", "幽独"])
    ]

    private static let enRules: [(flag: ImageryFlags, keywords: [String])] = [
        (.spring,    ["spring", "blossom", "blossoms", "april", "daffodil", "swallow"]),
        (.summer,    ["summer", "midsummer", "lotus", "june", "july", "cicada"]),
        (.autumn,    ["autumn", "october", "september", "november", "harvest"]),
        (.winter,    ["winter", "snow", "frost", "december", "january", "icicle"]),
        (.dawn,      ["dawn", "morning", "sunrise", "daybreak", "dew"]),
        (.morning,   ["forest", "sky", "meadow", "sunlight"]),
        (.midday,    ["noon", "midday", "tea", "garden", "courtyard"]),
        (.afternoon, ["stream", "cloud", "book", "afternoon", "breeze"]),
        (.dusk,      ["sunset", "dusk", "twilight", "sundown"]),
        (.evening,   ["evening", "moon", "moonlight", "lantern", "lamp"]),
        (.lateNight, ["midnight", "star", "stars", "dream", "dreams", "nightfall"]),
        (.rain,      ["rain", "raindrop", "drizzle", "shower"]),
        (.snow,      ["snow", "snowfall", "snowflake"]),
        (.moon,      ["moon", "moonlight", "crescent"]),
        (.blossom,   ["blossom", "blossoms", "petal", "petals"]),
        (.wind,      ["wind", "winds", "breeze"]),
        (.lotus,     ["lotus"]),
        (.willow,    ["willow", "willows"]),
        (.cicada,    ["cicada", "cicadas"]),
        (.homesick,  ["home", "homeland", "homesick"]),
        (.solitude,  ["alone", "solitude", "lonely", "loneliness"])
    ]

    private static let zhBucket: [UInt16: [ZhEntry]] = {
        var bucket: [UInt16: [ZhEntry]] = [:]
        for rule in zhRules {
            for kw in rule.keywords {
                let units = Array(kw.utf16)
                guard let first = units.first else { continue }
                bucket[first, default: []].append(ZhEntry(units: units, flag: rule.flag))
            }
        }
        return bucket
    }()

    private static let enWordMap: [String: ImageryFlags] = {
        var map: [String: ImageryFlags] = [:]
        for rule in enRules {
            for kw in rule.keywords {
                map[kw, default: []].insert(rule.flag)
            }
        }
        return map
    }()

    var indexedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return flagsByKey.count
    }

    func clear() {
        lock.lock()
        rebuildGeneration &+= 1
        flagsByKey.removeAll()
        lock.unlock()
    }

    func rebuild(poems: [NormalizedPoem]) {
        rebuildSync(poems: poems)
    }

    func rebuildSync(poems: [NormalizedPoem]) {
        lock.lock()
        rebuildGeneration &+= 1
        let targetGen = rebuildGeneration
        lock.unlock()

        let computed = Self.buildMap(poems: poems)

        lock.lock()
        if rebuildGeneration == targetGen {
            flagsByKey = computed
        }
        lock.unlock()
    }

    func rebuildAsync(poems: [NormalizedPoem], completion: (() -> Void)? = nil) {
        lock.lock()
        rebuildGeneration &+= 1
        let targetGen = rebuildGeneration
        lock.unlock()

        workerQueue.async { [weak self] in
            guard let self else { return }
            let computed = Self.buildMap(poems: poems)
            var applied = false
            self.lock.lock()
            if self.rebuildGeneration == targetGen {
                self.flagsByKey = computed
                applied = true
            }
            self.lock.unlock()
            if applied, let completion {
                DispatchQueue.main.async(execute: completion)
            }
        }
    }

    static func computeFlags(title: String, tags: [String], text: String, translation: String) -> ImageryFlags {
        var combined = title
        if !tags.isEmpty {
            combined += " "
            combined += tags.joined(separator: " ")
        }
        combined += "\n"
        combined += text
        if !translation.isEmpty {
            combined += "\n"
            combined += translation
        }

        let units = Array(combined.utf16)
        let uCount = units.count
        var flags = ImageryFlags()
        let zhLookup = zhBucket
        let enLookup = enWordMap

        var i = 0
        while i < uCount {
            let cu = units[i]
            if cu < 0x80 {
                if (cu >= 65 && cu <= 90) || (cu >= 97 && cu <= 122) {
                    let start = i
                    i += 1
                    while i < uCount {
                        let c = units[i]
                        if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) {
                            i += 1
                        } else {
                            break
                        }
                    }
                    let wordLen = i - start
                    if wordLen >= 3 && wordLen <= 11 {
                        var wordBytes: [UInt8] = []
                        wordBytes.reserveCapacity(wordLen)
                        for k in start..<i {
                            let c = units[k]
                            wordBytes.append(UInt8(c >= 65 && c <= 90 ? c + 32 : c))
                        }
                        if let f = enLookup[String(decoding: wordBytes, as: UTF8.self)] {
                            flags.insert(f)
                        }
                    }
                    continue
                }
                i += 1
                continue
            }

            if let candidates = zhLookup[cu] {
                for entry in candidates {
                    let kLen = entry.units.count
                    if i + kLen <= uCount {
                        var matched = true
                        var j = 1
                        while j < kLen {
                            if units[i + j] != entry.units[j] {
                                matched = false
                                break
                            }
                            j += 1
                        }
                        if matched {
                            flags.insert(entry.flag)
                        }
                    }
                }
            }
            i += 1
        }

        // Long anthology poems hitting 3+ seasons lose season specificity so they stay neutral across seasons.
        let seasonCount =
            (flags.contains(.spring) ? 1 : 0) +
            (flags.contains(.summer) ? 1 : 0) +
            (flags.contains(.autumn) ? 1 : 0) +
            (flags.contains(.winter) ? 1 : 0)
        if seasonCount >= 3 {
            flags.subtract(ImageryFlags.allSeasons)
        }

        return flags
    }

    private static func buildMap(poems: [NormalizedPoem]) -> [String: ImageryFlags] {
        var next: [String: ImageryFlags] = [:]
        next.reserveCapacity(poems.count)
        for poem in poems {
            let flags = computeFlags(title: poem.title, tags: poem.tags, text: poem.text, translation: poem.translation)
            if !flags.isEmpty {
                next[poem.key] = flags
            }
        }
        return next
    }

    func flagsSnapshot() -> [String: ImageryFlags] {
        lock.lock()
        defer { lock.unlock() }
        return flagsByKey
    }

    func flags(for poemKey: String) -> ImageryFlags? {
        lock.lock()
        defer { lock.unlock() }
        return flagsByKey[poemKey]
    }

    static func weightMultiplier(flags: ImageryFlags?, context: SeasonalContext) -> Double {
        guard let flags, !flags.isEmpty else { return 1.0 }

        var mult = 1.0
        if flags.contains(ImageryFlags.forSeason(context.season)) {
            mult *= 1.12
        }
        if flags.contains(ImageryFlags.forDayPeriod(context.dayPeriod)) {
            mult *= 1.10
        }
        if let term = context.solarTerm, !flags.intersection(term.motifFlags).isEmpty {
            mult *= 1.20
        }
        return min(1.45, mult)
    }

    func weightMultiplier(for poemKey: String, context: SeasonalContext) -> Double {
        Self.weightMultiplier(flags: flags(for: poemKey), context: context)
    }

    func weightMultiplier(for poemKey: String, at date: Date = Date()) -> Double {
        let context = SeasonalClock.context(for: date)
        return Self.weightMultiplier(flags: flags(for: poemKey), context: context)
    }
}
