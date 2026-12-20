// 和暦・干支・年齢・移動換算の基礎ロジックを検証する

import XCTest
@testable import AgeMemo

final class CoreLogicTests: XCTestCase {
    /// 自分の誕生日時点と、その年の誕生日に迎える年齢は別に求める
    func testFamilyAgeOnBirthDate() throws {
        let mother = FamilyMember(id: .person(UUID()), name: "母", birthday: try XCTUnwrap(CalendarDay(isoString: "1962-10-05")))
        let birthday = try XCTUnwrap(CalendarDay(isoString: "1990-04-01"))
        XCTAssertEqual(mother.age(in: 1990, showsNegativeAges: false), 28)
        XCTAssertEqual(mother.age(on: birthday), 27)
        XCTAssertEqual(mother.age(on: try XCTUnwrap(CalendarDay(isoString: "1990-10-05"))), 28)
        XCTAssertEqual(mother.age(on: mother.birthday), 0)
        XCTAssertNil(mother.age(on: try XCTUnwrap(CalendarDay(isoString: "1962-10-04"))))
        XCTAssertNil(mother.age(in: 1961, showsNegativeAges: false))
        XCTAssertEqual(mother.age(in: 1961, showsNegativeAges: true), -1)
    }

    /// 同じ名前でもIDで区別し、記念日や日付の確認待ちは含めない
    func testFamilyComparisonMembers() throws {
        let date = try XCTUnwrap(CalendarDay(isoString: "2000-02-29"))
        let first = Person(name: "葵", birthDate: date)
        let second = Person(name: "葵", birthDate: date)
        let anniversary = Person(name: "結婚", birthDate: date, kind: .anniversary)
        var pending = Person(name: "確認待ち", birthDate: date)
        pending.unconfirmedLegacyBirthDate = Date()
        let people = [first, anniversary, pending, second]
        let family = FamilyMember.members(ownBirthday: date, people: people, selectedID: second.id)
        XCTAssertEqual(family.map(\.id), [.myself, .person(second.id), .person(first.id)])
        let roster = FamilyMember.members(ownBirthday: nil, people: people, selectedID: anniversary.id)
        XCTAssertEqual(roster.map(\.id), [.person(first.id), .person(second.id)])
        XCTAssertEqual(roster.first?.age(on: try XCTUnwrap(CalendarDay(isoString: "2025-02-28"))), 24)
        XCTAssertEqual(roster.first?.age(on: try XCTUnwrap(CalendarDay(isoString: "2025-03-01"))), 25)
    }

    /// 初回は自分だけを選び、選択なしを含めて再起動後も維持する
    @MainActor
    func testComparisonSelection() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let first = MemoOwner.person(UUID())
        let second = MemoOwner.person(UUID())
        XCTAssertTrue(settings.compares(.myself))
        XCTAssertFalse(settings.compares(first))
        settings.setComparison(false, for: .myself)
        settings.setComparison(true, for: first)
        let reopened = AppSettings(defaults: defaults)
        XCTAssertFalse(reopened.compares(.myself))
        XCTAssertTrue(reopened.compares(first))
        XCTAssertFalse(reopened.compares(second))
        reopened.setComparison(false, for: first)
        let empty = AppSettings(defaults: defaults)
        XCTAssertFalse(empty.compares(.myself))
        XCTAssertFalse(empty.compares(first))
    }

    /// 最小幅ちょうどでは横送りを使わず、1pt足りない場合だけ横送りにする
    func testComparisonLayout() {
        let fitted = ComparisonLayout(width: 375, count: 6, scale: 1)
        XCTAssertFalse(fitted.needsScrolling)
        XCTAssertEqual(fitted.yearWidth + 6 * fitted.memberWidth, 375, accuracy: 0.001)
        let boundary = ComparisonLayout(width: 262, count: 6, scale: 1)
        XCTAssertFalse(boundary.needsScrolling)
        // 西暦4桁と人物6人分の年齢3桁を確保する
        XCTAssertEqual(boundary.yearWidth, 46)
        XCTAssertEqual(boundary.memberWidth, 36)
        XCTAssertEqual(boundary.inset, 1)
        let overflow = ComparisonLayout(width: 261, count: 6, scale: 1)
        XCTAssertTrue(overflow.needsScrolling)
        XCTAssertEqual(overflow.contentWidth, 262)
        XCTAssertTrue(ComparisonLayout(width: 366, count: 6, scale: 1.4).needsScrolling)
    }

    /// 人数や文字サイズで列が狭くなると、数字の幅を保って単位を省く
    func testComparisonAgeUnit() {
        XCTAssertTrue(ComparisonLayout(width: 375, count: 3, scale: 1).showsAgeUnit)
        XCTAssertFalse(ComparisonLayout(width: 375, count: 6, scale: 1).showsAgeUnit)
        let enlarged = ComparisonLayout(width: 375, count: 3, scale: 2)
        XCTAssertFalse(enlarged.showsAgeUnit)
        // 年の列は拡大を1.6倍（94×1.6）で止め、残りの幅を人物の列で分ける。
        // 人物の列は最小幅（36×2）を下回らず、単位の「歳」が収まる幅（60×2）には届かない
        XCTAssertEqual(enlarged.yearWidth, 94 * 1.6, accuracy: 0.001)
        XCTAssertEqual(enlarged.memberWidth, (375 - 94 * 1.6) / 3, accuracy: 0.001)
        XCTAssertFalse(enlarged.needsScrolling)
    }

    /// 当日・年越し・未来の登録日・うるう日の残り日数を確かめる
    func testRosterCountdown() throws {
        let today = try XCTUnwrap(CalendarDay(isoString: "2026-12-31"))
        XCTAssertEqual(today.nextOccurrence(from: today)?.days, 0)
        let newYear = try XCTUnwrap(CalendarDay(isoString: "1990-01-01"))
        XCTAssertEqual(newYear.nextOccurrence(from: today)?.days, 1)
        XCTAssertEqual(newYear.nextOccurrence(from: today)?.year, 2027)
        let future = try XCTUnwrap(CalendarDay(isoString: "2028-01-01"))
        XCTAssertEqual(future.nextOccurrence(from: today)?.days, 366)

        let leapDay = try XCTUnwrap(CalendarDay(isoString: "2000-02-29"))
        let february = try XCTUnwrap(CalendarDay(isoString: "2027-02-28"))
        XCTAssertEqual(leapDay.nextOccurrence(from: february)?.days, 0)
        let march = try XCTUnwrap(CalendarDay(isoString: "2027-03-01"))
        XCTAssertEqual(leapDay.nextOccurrence(from: march)?.days, 365)
    }

    func testMonthCalendarFollowsWeekStart() {
        // 2026年10月1日は木曜日。開始曜日を変えても見出しと空欄を揃える
        XCTAssertEqual(MonthCalendarWeekLayout.weekdayIndices(firstWeekday: 1), [0, 1, 2, 3, 4, 5, 6])
        XCTAssertEqual(MonthCalendarWeekLayout.weekdayIndices(firstWeekday: 2), [1, 2, 3, 4, 5, 6, 0])
        XCTAssertEqual(MonthCalendarWeekLayout.weekdayIndices(firstWeekday: 7), [6, 0, 1, 2, 3, 4, 5])
        XCTAssertEqual(MonthCalendarWeekLayout.leadingEmptyDays(monthStartWeekday: 5, firstWeekday: 1), 4)
        XCTAssertEqual(MonthCalendarWeekLayout.leadingEmptyDays(monthStartWeekday: 5, firstWeekday: 2), 3)
        XCTAssertEqual(MonthCalendarWeekLayout.leadingEmptyDays(monthStartWeekday: 5, firstWeekday: 7), 5)
    }

    func testCurrentYearUsesGregorianCalendar() {
        let date = AppConfig.gregorianCalendar.date(
            from: DateComponents(year: 2026, month: 10, day: 5)
        )!
        // 同じ日が和暦8年でも年齢計算には西暦2026年を渡す
        XCTAssertEqual(Calendar(identifier: .japanese).component(.year, from: date), 8)
        XCTAssertEqual(Calendar(identifier: .buddhist).component(.year, from: date), 2569)
        let currentYear = AppConfig.gregorianCalendar.component(.year, from: date)
        XCTAssertEqual(currentYear, 2026)
        XCTAssertEqual(AgeCalculator.displayedAge(for: 1988, mode: .age, birthDate: nil, currentYear: currentYear), 38)
    }

    func testJapaneseEraExamples() {
        let expected = [
            1600: "慶長5年",
            1700: "元禄13年",
            1800: "寛政12年",
            2026: "令和8年",
            2100: "令和82年",
        ]

        for (year, displayText) in expected {
            XCTAssertEqual(JapaneseEra.spans(in: year).map(\.displayText).joined(separator: "/"), displayText)
        }
    }

    func testEraTransitionDates() {
        let transitions = JapaneseEra.makeRows().flatMap { row in
            row.eraSpans.dropFirst().map { (row.gregorian, $0.startMonth, $0.startDay) }
        }
        XCTAssertEqual(transitions.count, 40)
        XCTAssertTrue(transitions.contains { $0 == (2019, 5, 1) })
        XCTAssertTrue(transitions.contains { $0 == (1989, 1, 8) })
    }

    func testPreMeijiEraTransitionUsesGregorianDate() {
        // 元和は慶長20年7月13日。Foundation の和暦は旧暦の月日のまま7月13日にしていた
        XCTAssertEqual(JapaneseEra.transitions(year: 1615, month: 9)[5]?.eraName, "元和")
        XCTAssertTrue(JapaneseEra.transitions(year: 1615, month: 7).isEmpty)
        // 正保は寛永21年12月16日で西暦では翌年1月。年数えは対照表どおり1644年を元年とする
        XCTAssertEqual(JapaneseEra.spans(in: 1644).map(\.displayText), ["寛永21年", "正保元年"])
        XCTAssertEqual(JapaneseEra.spans(in: 1644).last.map { [$0.startYear, $0.startMonth, $0.startDay] }, [1645, 1, 13])
        XCTAssertEqual(JapaneseEra.transitions(year: 1645, month: 1)[13]?.eraName, "正保")
        XCTAssertTrue(JapaneseEra.transitions(year: 1644, month: 12).isEmpty)
    }

    func testZodiacExamples() {
        XCTAssertEqual(StemBranch.value(for: 1600).kanji, "庚子")
        XCTAssertEqual(StemBranch.value(for: 1868).kanji, "戊辰")
        XCTAssertEqual(StemBranch.value(for: 1926).kanji, "丙寅")
        XCTAssertEqual(StemBranch.value(for: 2026).kanji, "丙午")
        XCTAssertEqual(StemBranch.value(for: 2100).kanji, "庚申")
    }

    func testAgeBeforeAndAfterBirthYear() throws {
        let birthDate = try XCTUnwrap(CalendarDay(year: 1988, month: 6, day: 1))
        XCTAssertEqual(AgeCalculator.age(in: 1986, birthDate: birthDate), -2)
        XCTAssertEqual(AgeCalculator.age(in: 1988, birthDate: birthDate), 0)
        XCTAssertEqual(AgeCalculator.age(in: 2026, birthDate: birthDate), 38)
        XCTAssertNil(AgeCalculator.age(in: 2026, birthDate: nil))
    }

    func testAgeModeUsesRowYearAsBirthYear() {
        XCTAssertEqual(
            AgeCalculator.displayedAge(
                for: 2026,
                mode: .age,
                birthDate: nil,
                currentYear: 2026
            ),
            0
        )
        XCTAssertEqual(
            AgeCalculator.displayedAge(
                for: 2027,
                mode: .age,
                birthDate: nil,
                currentYear: 2026
            ),
            -1
        )
    }

    func testPersonModeUsesPersonBirthDate() {
        let birthDate = CalendarDay(year: 1950, month: 5, day: 3)!
        XCTAssertEqual(
            AgeCalculator.displayedAge(
                for: 2026,
                mode: .person,
                birthDate: birthDate,
                currentYear: 2026
            ),
            76
        )
    }

    func testBirthYearForAge() {
        XCTAssertEqual(AgeCalculator.birthYear(forAge: 38, currentYear: 2026), 1988)
        XCTAssertEqual(AgeCalculator.birthYear(forAge: 0, currentYear: 2026), 2026)
        XCTAssertEqual(AgeCalculator.birthYear(forAge: -1, currentYear: 2026), 2027)
    }

    func testYearForPersonalAge() throws {
        let birthDate = try XCTUnwrap(
            CalendarDay(year: 1988, month: 6, day: 1)
        )
        XCTAssertEqual(AgeCalculator.year(forAge: 10, birthDate: birthDate), 1998)
        XCTAssertEqual(AgeCalculator.year(forAge: 0, birthDate: birthDate), 1988)
        XCTAssertEqual(AgeCalculator.year(forAge: -2, birthDate: birthDate), 1986)
    }

    /// 記念日は登録年を0周年として前年・登録年・翌年を数える
    func testAnniversaryCount() throws {
        let startDate = try XCTUnwrap(
            CalendarDay(year: 1995, month: 3, day: 2)
        )
        XCTAssertEqual(AgeCalculator.anniversaryCount(for: 1994, startDate: startDate), -1)
        XCTAssertEqual(AgeCalculator.anniversaryCount(for: 1995, startDate: startDate), 0)
        XCTAssertEqual(AgeCalculator.anniversaryCount(for: 1996, startDate: startDate), 1)
    }

    /// 記念日一覧の周年指定を登録年から西暦年へ逆算する
    func testYearForAnniversaryJump() throws {
        let startDate = try XCTUnwrap(
            CalendarDay(year: 1995, month: 3, day: 2)
        )
        XCTAssertEqual(AgeCalculator.year(forAnniversary: 0, startDate: startDate), 1995)
        XCTAssertEqual(AgeCalculator.year(forAnniversary: 31, startDate: startDate), 2026)
        XCTAssertEqual(AgeCalculator.year(forAnniversary: -1, startDate: startDate), 1994)
    }

    /// 誕生日前・当日・誕生日後で今日時点の満年齢が切り替わる
    func testCurrentActualAgeAroundBirthday() throws {
        let birthDate = try XCTUnwrap(CalendarDay(year: 1995, month: 3, day: 2))
        let before = try XCTUnwrap(CalendarDay(year: 2026, month: 3, day: 1))
        let birthday = try XCTUnwrap(CalendarDay(year: 2026, month: 3, day: 2))
        let after = try XCTUnwrap(CalendarDay(year: 2026, month: 3, day: 3))

        XCTAssertEqual(AgeCalculator.currentActualAge(birthDate: birthDate, today: before), 30)
        XCTAssertEqual(AgeCalculator.currentActualAge(birthDate: birthDate, today: birthday), 31)
        XCTAssertEqual(AgeCalculator.currentActualAge(birthDate: birthDate, today: after), 31)
        XCTAssertTrue(AgeCalculator.isBeforeBirthday(birthDate: birthDate, today: before))
        XCTAssertFalse(AgeCalculator.isBeforeBirthday(birthDate: birthDate, today: birthday))
        XCTAssertFalse(AgeCalculator.isBeforeBirthday(birthDate: birthDate, today: after))
    }

    /// 2月29日生まれはうるう年の誕生日当日に満年齢が切り替わる
    func testLeapDayBirthday() throws {
        let birthDate = try XCTUnwrap(CalendarDay(year: 2000, month: 2, day: 29))
        let before = try XCTUnwrap(CalendarDay(year: 2024, month: 2, day: 28))
        let birthday = try XCTUnwrap(CalendarDay(year: 2024, month: 2, day: 29))

        XCTAssertEqual(AgeCalculator.currentActualAge(birthDate: birthDate, today: before), 23)
        XCTAssertEqual(AgeCalculator.currentActualAge(birthDate: birthDate, today: birthday), 24)
        XCTAssertTrue(AgeCalculator.isBeforeBirthday(birthDate: birthDate, today: before))
        XCTAssertFalse(AgeCalculator.isBeforeBirthday(birthDate: birthDate, today: birthday))
    }

    /// 数え年は生まれた時点で1歳、以後元日ごとに1つ増える
    func testTraditionalAgeConversion() {
        XCTAssertEqual(AgeCalculator.traditionalAge(fromActual: 0), 1)
        XCTAssertEqual(AgeCalculator.traditionalAge(fromActual: 60), 61)
        // 生まれる前は数え年の考え方が当てはまらないのでそのまま返す
        XCTAssertEqual(AgeCalculator.traditionalAge(fromActual: -1), -1)
        XCTAssertEqual(AgeCalculator.actualAge(fromTraditional: 61), 60)
        XCTAssertEqual(AgeCalculator.actualAge(fromTraditional: 1), 0)
    }

    /// 賀寿と厄年はもともと数え年で見るため、満年齢から1つずらして判定する
    func testLongevityAndUnluckyYearUseTraditionalAge() {
        XCTAssertEqual(Longevity.forActualAge(60)?.name, "還暦")
        XCTAssertNil(Longevity.forActualAge(61))
        // 男性の本厄42歳（数え）は満41歳の行に出る
        XCTAssertEqual(UnluckyYear.forActualAge(41, gender: .male)?.phase, .main)
        XCTAssertEqual(UnluckyYear.forActualAge(41, gender: .male)?.isMajor, true)
    }

    func testEraChoiceUsesActualFirstYear() throws {
        let choices = JapaneseEra.eraChoices(from: JapaneseEra.makeRows())
        let keicho = try XCTUnwrap(choices.first { $0.name == "慶長" })
        XCTAssertEqual(keicho.firstGregorianYear, 1596)
    }

    func testSchoolGradeFromElementaryToUniversity() throws {
        // 小学校入学年から大学4年までを各年の学年表記へ変換する
        let birthDate = try XCTUnwrap(
            CalendarDay(year: 2018, month: 4, day: 2)
        )
        XCTAssertEqual(SchoolAge.milestone(inYear: 2025, birthDate: birthDate)?.shortName, "小1")
        XCTAssertEqual(SchoolAge.milestone(inYear: 2030, birthDate: birthDate)?.shortName, "小6")
        XCTAssertEqual(SchoolAge.milestone(inYear: 2031, birthDate: birthDate)?.shortName, "中1")
        XCTAssertEqual(SchoolAge.milestone(inYear: 2034, birthDate: birthDate)?.shortName, "高1")
        XCTAssertEqual(SchoolAge.milestone(inYear: 2037, birthDate: birthDate)?.shortName, "大1")
        XCTAssertEqual(SchoolAge.milestone(inYear: 2040, birthDate: birthDate)?.shortName, "大4")
        XCTAssertNil(SchoolAge.milestone(inYear: 2041, birthDate: birthDate))
    }
}

@MainActor
final class AppSettingsTests: XCTestCase {
    /// 既定は両方。旧版の表示設定を引き継ぎ、新しい選択を再起動後も優先する
    func testZodiacDisplayMigrationAndPersistence() throws {
        let suiteName = "AppSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(AppSettings(defaults: defaults).zodiacDisplay, .both)
        defaults.set(false, forKey: "showsZodiac")
        XCTAssertEqual(AppSettings(defaults: defaults).zodiacDisplay, .hidden)
        defaults.set(true, forKey: "showsZodiac")
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.zodiacDisplay, .both)
        for mode in ZodiacDisplay.allCases {
            settings.zodiacDisplay = mode
            XCTAssertEqual(AppSettings(defaults: defaults).zodiacDisplay, mode)
        }
    }

    /// 入学・卒業と長寿祝いは既定でオン、厄年と九星はオフ。オフにした選択は再起動後も保つ
    func testAuxiliaryDisplayDefaults() throws {
        let suiteName = "AppSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.showsSchoolAge)
        XCTAssertTrue(settings.showsLongevity)
        XCTAssertFalse(settings.showsUnluckyYear)
        XCTAssertFalse(settings.showsNineStar)
        settings.showsSchoolAge = false
        settings.showsLongevity = false
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertFalse(reloaded.showsSchoolAge)
        XCTAssertFalse(reloaded.showsLongevity)
    }

    /// 新規利用時は補助的な数え年を表示しない
    func testTraditionalAgeDefaultsToOff() throws {
        let suiteName = "AppSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.showsTraditionalAge)
    }

    /// カレンダーは従来の表示で始まり、項目ごとに選択を記憶する
    func testCalendarDisplayPreferences() throws {
        let suiteName = "AppSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.showsRokuyo)
        XCTAssertTrue(settings.showsMoonPhase)

        settings.showsRokuyo = false
        let moonOnly = AppSettings(defaults: defaults)
        XCTAssertFalse(moonOnly.showsRokuyo)
        XCTAssertTrue(moonOnly.showsMoonPhase)

        moonOnly.showsMoonPhase = false
        let datesOnly = AppSettings(defaults: defaults)
        XCTAssertFalse(datesOnly.showsRokuyo)
        XCTAssertFalse(datesOnly.showsMoonPhase)

        datesOnly.showsRokuyo = true
        let rokuyoOnly = AppSettings(defaults: defaults)
        XCTAssertTrue(rokuyoOnly.showsRokuyo)
        XCTAssertFalse(rokuyoOnly.showsMoonPhase)
    }

    /// 負の値は初期状態で隠し、表示の選択を次回も引き継ぐ
    func testNegativeAgePreference() throws {
        let suiteName = "AppSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.showsNegativeAges)
        settings.showsNegativeAges = true
        XCTAssertTrue(AppSettings(defaults: defaults).showsNegativeAges)
    }

    /// 生まれ年一覧と自分・名簿一覧は別々に並び順を保持する
    func testSortOrdersAreStoredSeparately() throws {
        let suiteName = "AppSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.toggleYearSortOrder(for: .age)
        XCTAssertEqual(settings.yearSortOrder(for: .age), .descending)
        XCTAssertEqual(settings.yearSortOrder(for: .personal), .ascending)
        XCTAssertEqual(settings.yearSortOrder(for: .person), .ascending)

        settings.toggleYearSortOrder(for: .person)
        XCTAssertEqual(settings.yearSortOrder(for: .personal), .descending)
        XCTAssertEqual(AppSettings(defaults: defaults).yearSortOrder(for: .age), .descending)
    }
}

final class YearColumnMetricsTests: XCTestCase {
    /// 一覧には十干を含めず、選んだ十二支の表記だけを出す
    func testZodiacDisplayText() {
        XCTAssertEqual(ZodiacDisplay.emoji.text(for: .horse), "🐴")
        XCTAssertEqual(ZodiacDisplay.kanji.text(for: .horse), "午")
        XCTAssertEqual(ZodiacDisplay.both.text(for: .horse), "🐴 午")
        XCTAssertNil(ZodiacDisplay.hidden.text(for: .horse))
    }

    /// 干支が非表示でも九星は残し、単独の干支は両方表示より幅を詰める
    func testZodiacColumnWidths() {
        for mode in ZodiacDisplay.allCases {
            let layout = YearColumnMetrics.layout(
                availableWidth: 375, fontSize: 17, zodiacDisplay: mode,
                wantsNineStar: true, wantsBadgeColumn: false
            )
            XCTAssertEqual(layout.columns.zodiacDisplay, mode)
            XCTAssertTrue(layout.columns.showsZodiacColumn)
            XCTAssertEqual(layout.columns.stacksNineStar, mode != .hidden)
            XCTAssertEqual(layout.columns.zodiacWidth(fontSize: 17), 17 * 0.7 * 4, accuracy: 0.001)
        }

        let widths = ZodiacDisplay.allCases.map { mode in
            YearColumnMetrics.Columns(zodiacDisplay: mode, showsNineStar: false, reservesBadgeColumn: false)
                .zodiacWidth(fontSize: 20)
        }
        XCTAssertEqual(widths, [30, 30, 52, 0])
    }

    /// 広い幅では文字を縮めず、指定した補助列も維持する
    func testWideLayoutKeepsFullScaleAndColumns() {
        let layout = YearColumnMetrics.layout(
            availableWidth: 440,
            fontSize: 17,
            zodiacDisplay: .both,
            wantsNineStar: true,
            wantsBadgeColumn: true
        )
        XCTAssertEqual(layout.scale, 1)
        XCTAssertTrue(layout.columns.showsZodiac)
        XCTAssertTrue(layout.columns.showsNineStar)
        XCTAssertTrue(layout.columns.reservesBadgeColumn)
    }

    /// 狭い幅でも基本3列を残し、計算した幅を画面内へ収める
    func testNarrowLayoutFitsInsideAvailableWidth() {
        let availableWidth: CGFloat = 320
        let fontSize: CGFloat = 40
        let layout = YearColumnMetrics.layout(
            availableWidth: availableWidth,
            fontSize: fontSize,
            zodiacDisplay: .both,
            wantsNineStar: true,
            wantsBadgeColumn: true
        )
        let scaledFontSize = fontSize * layout.scale
        let occupiedWidth = YearColumnMetrics.edgeInset * 2
            + YearColumnMetrics.columnsWidth(fontSize: scaledFontSize, columns: layout.columns)
            + layout.columnSpacing * CGFloat(layout.columns.spacingCount)

        XCTAssertLessThanOrEqual(occupiedWidth, availableWidth + 0.001)
        XCTAssertLessThanOrEqual(layout.scale, 1)
    }
}
