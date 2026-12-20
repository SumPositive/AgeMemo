// 表示設定と生年月日を端末内へ保存する

import Observation
import SwiftUI

/// 年表の干支欄は十二支の絵文字と漢字を選べる。年詳細の解説は常に残す
enum ZodiacDisplay: String, CaseIterable, Identifiable {
    case emoji
    case kanji
    case both
    case hidden

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .emoji: "絵文字のみ"
        case .kanji: "漢字のみ"
        case .both: "両方"
        case .hidden: "非表示"
        }
    }

    /// 干支の表記は言語にかかわらず同じ文字を使う
    func text(for branch: EarthlyBranch) -> String? {
        switch self {
        case .emoji: branch.emoji
        case .kanji: branch.kanji
        case .both: "\(branch.emoji) \(branch.kanji)"
        case .hidden: nil
        }
    }
}

enum AppFontScale: Int, CaseIterable, Identifiable {
    case system
    case standard
    case large
    case extraLarge

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .system: "自動"
        case .standard: "標準"
        case .large: "大"
        case .extraLarge: "特大"
        }
    }

    var followsSystem: Bool { self == .system }

    var dynamicTypeSize: DynamicTypeSize {
        switch self {
        case .system, .standard: .large
        case .large: .xxxLarge
        case .extraLarge: .accessibility2
        }
    }

    /// 画面へ適用する文字サイズの幅。
    ///
    /// 「自動」はシステムの値をそのまま通す（全域）。App 構造体の `@Environment(\.dynamicTypeSize)`
    /// にはシステムの値が届かず常に `.large` になるため、値を読んで押し付けると
    /// システムで大きくしても「標準」に戻ってしまう。固定のときは1点の幅にする
    var dynamicTypeSizeRange: ClosedRange<DynamicTypeSize> {
        followsSystem ? DynamicTypeSize.xSmall...DynamicTypeSize.accessibility5 : dynamicTypeSize...dynamicTypeSize
    }
}

enum AppearanceMode: Int, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .system: "自動"
        case .light: "ライト"
        case .dark: "ダーク"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// 一覧の並び順。西暦・和暦・年齢はいずれも西暦年の単調な関数なので、
/// 3列は同じ1つの並び順を別の見え方で示しているにすぎない。
/// そのため昇降はこの1つの値だけで表す
enum YearSortOrder: Int, CaseIterable, Identifiable {
    /// 西暦の小さい順（過去が上）
    case ascending
    /// 西暦の大きい順（未来が上）
    case descending

    var id: Int { rawValue }

    var toggled: YearSortOrder {
        self == .ascending ? .descending : .ascending
    }

    /// 起動時の並び順。どの一覧も西暦の小さい順から始まる
    static let `default`: YearSortOrder = .ascending
}

@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    // 一覧の余白は共通とし、文字サイズは個別に保存する
    var fontScale: AppFontScale {
        didSet { defaults.set(fontScale.rawValue, forKey: Key.fontScale) }
    }

    /// 以前「標準／大／特大」を選んだ人だけ、戻せるよう設定画面に選択肢を残す。
    /// 起動時の値で決め、自動に変えても次回起動までは選択肢を残して戻せるようにする
    let keepsFontScaleChoices: Bool

    var appearanceMode: AppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: Key.appearanceMode) }
    }

    /// 「生まれ年」一覧の並び順。年齢が西暦と逆向きに増える一覧なので、
    /// 自分／名簿とは求める向きが違う。それぞれ別に覚える
    var birthYearListSortOrder: YearSortOrder {
        didSet { defaults.set(birthYearListSortOrder.rawValue, forKey: Key.birthYearListSortOrder) }
    }

    /// 「自分」「名簿」一覧の並び順。どちらも一人の年齢を追う一覧なので同じ値を使う
    var personListSortOrder: YearSortOrder {
        didSet { defaults.set(personListSortOrder.rawValue, forKey: Key.personListSortOrder) }
    }

    /// 一覧の並び順。見出しの矢印をタップして切り替える
    func yearSortOrder(for mode: AgeDisplayMode) -> YearSortOrder {
        switch mode {
        case .age: birthYearListSortOrder
        case .personal, .person: personListSortOrder
        }
    }

    /// その一覧の並び順を反転する
    func toggleYearSortOrder(for mode: AgeDisplayMode) {
        switch mode {
        case .age: birthYearListSortOrder = birthYearListSortOrder.toggled
        case .personal, .person: personListSortOrder = personListSortOrder.toggled
        }
    }

    /// 年詳細で選んだ暦の表示をすべての年で共有する
    var showsRokuyo: Bool {
        didSet { defaults.set(showsRokuyo, forKey: Key.showsRokuyo) }
    }

    var showsMoonPhase: Bool {
        didSet { defaults.set(showsMoonPhase, forKey: Key.showsMoonPhase) }
    }

    /// 負の年齢と周年は一覧だけで表示を切り替える
    var showsNegativeAges: Bool {
        didSet { defaults.set(showsNegativeAges, forKey: Key.showsNegativeAges) }
    }

    /// 数え年を補足として表示するか。一覧の年齢列は常に満年齢
    var showsTraditionalAge: Bool {
        didSet { defaults.set(showsTraditionalAge, forKey: Key.showsTraditionalAge) }
    }

    /// 厄年の判定に使う性別。未指定なら厄年を表示しない
    var gender: Gender {
        didSet { defaults.set(gender.rawValue, forKey: Key.gender) }
    }

    /// 選択肢の並びを変えても表示設定を保てるよう文字列で保存する
    var zodiacDisplay: ZodiacDisplay {
        didSet { defaults.set(zodiacDisplay.rawValue, forKey: Key.zodiacDisplay) }
    }

    /// 還暦などの長寿祝いを一覧に表示する
    var showsLongevity: Bool {
        didSet { defaults.set(showsLongevity, forKey: Key.showsLongevity) }
    }

    /// 厄年を一覧に表示する
    var showsUnluckyYear: Bool {
        didSet { defaults.set(showsUnluckyYear, forKey: Key.showsUnluckyYear) }
    }

    /// 入学・卒業の年を表示する
    var showsSchoolAge: Bool {
        didSet { defaults.set(showsSchoolAge, forKey: Key.showsSchoolAge) }
    }

    /// 九星気学の本命星を表示する
    var showsNineStar: Bool {
        didSet { defaults.set(showsNineStar, forKey: Key.showsNineStar) }
    }

    /// 移動シートで最後に選んだ入力種別
    var lastJumpSelectionID: String? {
        didSet {
            if let lastJumpSelectionID {
                defaults.set(lastJumpSelectionID, forKey: Key.lastJumpSelectionID)
            } else {
                defaults.removeObject(forKey: Key.lastJumpSelectionID)
            }
        }
    }

    /// 移動シートで最後に入力した符号付きの値
    var lastJumpInput: Int? {
        didSet {
            if let lastJumpInput {
                defaults.set(lastJumpInput, forKey: Key.lastJumpInput)
            } else {
                defaults.removeObject(forKey: Key.lastJumpInput)
            }
        }
    }

    /// 移動シートの入力種別ごとの実行回数。よく使う種別をすぐ選べるようにするために数える
    private(set) var jumpSelectionUseCounts: [String: Int] {
        didSet { defaults.set(jumpSelectionUseCounts, forKey: Key.jumpSelectionUseCounts) }
    }

    /// 移動を実行したときに、その入力種別の回数を1つ増やす
    func recordJumpSelectionUse(id: String) {
        jumpSelectionUseCounts[id, default: 0] += 1
    }

    /// 初回は自分だけを選び、新しく登録した人物は未選択にする
    private var comparisonSelection: Set<String> {
        didSet { defaults.set(Array(comparisonSelection), forKey: Key.comparisonSelection) }
    }

    private func comparisonKey(_ owner: MemoOwner) -> String {
        switch owner {
        case .myself: "myself"
        case .person(let id): id.uuidString
        }
    }

    func compares(_ owner: MemoOwner) -> Bool {
        comparisonSelection.contains(comparisonKey(owner))
    }

    func setComparison(_ enabled: Bool, for owner: MemoOwner) {
        let key = comparisonKey(owner)
        if enabled {
            comparisonSelection.insert(key)
        } else {
            comparisonSelection.remove(key)
        }
    }

    /// メモ欄を一覧と詳細に表示する。持ち主は「自分」と名簿の各人で分かれる
    var showsMemo: Bool {
        didSet { defaults.set(showsMemo, forKey: Key.showsMemo) }
    }

    /// 自分の生年月日。タイムゾーンに左右されない年月日で持ち、"2000-01-01" で保存する
    var birthDate: CalendarDay? {
        didSet {
            if let birthDate {
                defaults.set(birthDate.isoString, forKey: Key.birthDay)
            } else {
                defaults.removeObject(forKey: Key.birthDay)
            }
            // 利用者が保存し直したので、以前の版の日時は使わない
            defaults.removeObject(forKey: Key.legacyBirthDate)
            birthDateNeedsConfirmation = false
        }
    }

    /// 以前の版の日時から年月日を言い切れず、確かめてもらう必要があるか。
    /// そのあいだは元の日時を消さずに残し、画面にはこれまでと同じ日付を出す
    private(set) var birthDateNeedsConfirmation = false

    private let defaults: UserDefaults

    /// 年月日の生年月日を読む。無ければ以前の版の日時を年月日へ直す。
    /// どこで登録しても同じ日付になるときだけ年月日で保存し直し、
    /// 言い切れないときは元の日時を残したまま、確かめてもらう印を付ける
    private static func loadBirthDate(from defaults: UserDefaults) -> (day: CalendarDay?, needsConfirmation: Bool) {
        if let text = defaults.string(forKey: Key.birthDay) {
            return (CalendarDay(isoString: text), false)
        }
        guard let legacy = defaults.object(forKey: Key.legacyBirthDate) as? Date else { return (nil, false) }
        let resolution = CalendarDay.resolvingLegacy(legacy)
        guard resolution.isCertain else { return (resolution.day, true) }
        defaults.set(resolution.day.isoString, forKey: Key.birthDay)
        defaults.removeObject(forKey: Key.legacyBirthDate)
        return (resolution.day, false)
    }

    private enum Key {
        static let fontScale = "fontScale"
        static let appearanceMode = "appearanceMode"
        /// 生年月日（"2000-01-01"）
        static let birthDay = "birthDay"
        /// 以前の版が保存した生年月日（端末の午前0時の Date）
        static let legacyBirthDate = "birthDate"
        static let lastJumpSelectionID = "lastJumpSelectionID"
        static let lastJumpInput = "lastJumpInput"
        static let jumpSelectionUseCounts = "jumpSelectionUseCounts"
        static let comparisonSelection = "comparison.selectedIDs"
        static let legacyComparisonExclusions = "comparison.excludedIDs"
        static let showsMemo = "showsMemo"
        static let showsRokuyo = "showsRokuyo"
        static let showsMoonPhase = "showsMoonPhase"
        static let showsNegativeAges = "showsNegativeAges"
        static let showsTraditionalAge = "showsTraditionalAge"
        static let gender = "gender"
        static let zodiacDisplay = "zodiacDisplay"
        static let legacyShowsZodiac = "showsZodiac"
        static let showsLongevity = "showsLongevity"
        static let showsUnluckyYear = "showsUnluckyYear"
        static let showsSchoolAge = "showsSchoolAge"
        static let showsNineStar = "showsNineStar"
        static let birthYearListSortOrder = "birthYearListSortOrder"
        static let personListSortOrder = "personListSortOrder"
    }

    /// テストでは専用のUserDefaultsを渡し、実データと分離する
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 全員のチェックを外した場合は空の選択を維持し、旧設定の自分のオフも引き継ぐ
        if let saved = defaults.stringArray(forKey: Key.comparisonSelection) {
            comparisonSelection = Set(saved)
        } else {
            let excluded = defaults.stringArray(forKey: Key.legacyComparisonExclusions) ?? []
            comparisonSelection = excluded.contains("myself") ? [] : ["myself"]
        }
        let initialFontScale = AppFontScale(rawValue: defaults.integer(forKey: Key.fontScale)) ?? .system
        fontScale = initialFontScale
        keepsFontScaleChoices = initialFontScale != .system
        appearanceMode = AppearanceMode(rawValue: defaults.integer(forKey: Key.appearanceMode)) ?? .system
        gender = Gender(rawValue: defaults.integer(forKey: Key.gender)) ?? .unspecified
        // 旧版のオンは絵文字と漢字の両方、オフと未設定は非表示を引き継ぐ
        zodiacDisplay = defaults.string(forKey: Key.zodiacDisplay).flatMap(ZodiacDisplay.init(rawValue:))
            ?? (defaults.bool(forKey: Key.legacyShowsZodiac) ? .both : .hidden)
        // 他の補助表示は既定でオフ
        showsLongevity = defaults.bool(forKey: Key.showsLongevity)
        showsUnluckyYear = defaults.bool(forKey: Key.showsUnluckyYear)
        showsSchoolAge = defaults.bool(forKey: Key.showsSchoolAge)
        showsNineStar = defaults.bool(forKey: Key.showsNineStar)
        // 未設定なら 0 ＝ ascending が返り、どちらの一覧も西暦の小さい順で開く
        birthYearListSortOrder = YearSortOrder(rawValue: defaults.integer(forKey: Key.birthYearListSortOrder)) ?? .ascending
        personListSortOrder = YearSortOrder(rawValue: defaults.integer(forKey: Key.personListSortOrder)) ?? .ascending
        let loadedBirthDate = Self.loadBirthDate(from: defaults)
        birthDate = loadedBirthDate.day
        birthDateNeedsConfirmation = loadedBirthDate.needsConfirmation
        lastJumpSelectionID = defaults.string(forKey: Key.lastJumpSelectionID)
        lastJumpInput = defaults.object(forKey: Key.lastJumpInput) as? Int
        jumpSelectionUseCounts = defaults.dictionary(forKey: Key.jumpSelectionUseCounts) as? [String: Int] ?? [:]
        // メモは既定ON、数え年の補足は既定OFF（DESIGN.md §設定）。
        // 既定ONのものは bool(forKey:) だと未設定でも false になるため、
        // object(forKey:) で「未設定」を見分ける
        showsMemo = defaults.object(forKey: Key.showsMemo) as? Bool ?? true
        // 初回と旧版からの移行時は従来どおり両方を表示する
        showsRokuyo = defaults.object(forKey: Key.showsRokuyo) as? Bool ?? true
        showsMoonPhase = defaults.object(forKey: Key.showsMoonPhase) as? Bool ?? true
        showsNegativeAges = defaults.bool(forKey: Key.showsNegativeAges)
        showsTraditionalAge = defaults.bool(forKey: Key.showsTraditionalAge)
    }
}
