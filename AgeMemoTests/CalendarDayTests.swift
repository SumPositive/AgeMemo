// 生年月日・記念日がタイムゾーンで変わらないこと、以前の版の日時を推測で書き換えずに移せることを検証する

import XCTest
@testable import AgeMemo

@MainActor
final class CalendarDayTests: XCTestCase {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private let newYork = TimeZone(identifier: "America/New_York")!

    /// 以前の版が日本で保存した 2000年1月1日（日本時間の午前0時）
    private var legacyTokyoNewYear: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tokyo
        return calendar.date(from: DateComponents(year: 2000, month: 1, day: 1))!
    }

    /// 以前の版がハワイで保存した 2000年1月1日（ハワイ時間の午前0時 = 2000-01-01T10:00:00Z）
    private var legacyHonoluluNewYear: Date {
        Date(timeIntervalSince1970: 946_720_800)
    }

    private func temporaryPeopleURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("people.json")
    }

    func testRejectsNonexistentDays() {
        XCTAssertNil(CalendarDay(year: 2026, month: 2, day: 29))
        XCTAssertNotNil(CalendarDay(year: 2024, month: 2, day: 29))
        XCTAssertNil(CalendarDay(year: 1900, month: 2, day: 29))
        XCTAssertNotNil(CalendarDay(year: 2000, month: 2, day: 29))
        XCTAssertNil(CalendarDay(year: 2026, month: 4, day: 31))
        XCTAssertNil(CalendarDay(year: 2026, month: 13, day: 1))
        XCTAssertNil(CalendarDay(year: 2026, month: 1, day: 0))
    }

    func testISOStringRoundTrip() throws {
        let day = try XCTUnwrap(CalendarDay(year: 1600, month: 3, day: 9))
        XCTAssertEqual(day.isoString, "1600-03-09")
        XCTAssertEqual(CalendarDay(isoString: "1600-03-09"), day)
        XCTAssertNil(CalendarDay(isoString: "2000-1-1"))
        XCTAssertNil(CalendarDay(isoString: "2000-02-30"))
    }

    /// 日本で登録した日付は、どこで開いても同じ日付に確定する
    func testLegacyTokyoDayIsCertainAnywhere() {
        let expected = CalendarDay.LegacyResolution(day: CalendarDay(year: 2000, month: 1, day: 1)!, isCertain: true)
        XCTAssertEqual(CalendarDay.resolvingLegacy(legacyTokyoNewYear, timeZone: tokyo), expected)
        XCTAssertEqual(CalendarDay.resolvingLegacy(legacyTokyoNewYear, timeZone: newYork), expected)
    }

    /// 米国で登録した日付は、米国で開けばそのまま確定する
    func testLegacyNewYorkDayIsCertain() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        let date = calendar.date(from: DateComponents(year: 1988, month: 6, day: 1))!
        let resolution = CalendarDay.resolvingLegacy(date, timeZone: newYork)
        XCTAssertEqual(resolution.day, CalendarDay(year: 1988, month: 6, day: 1))
        XCTAssertTrue(resolution.isCertain)
    }

    /// ハワイの 2000年1月1日 午前0時は UTC+14 では1月2日の午前0時。
    /// 候補で日付が割れるので確定せず、端末のタイムゾーンで読んだ日付を出すだけにする
    func testLegacyHonoluluDayIsNotGuessed() {
        let resolution = CalendarDay.resolvingLegacy(legacyHonoluluNewYear, timeZone: tokyo)
        XCTAssertFalse(resolution.isCertain)
        XCTAssertEqual(resolution.day, CalendarDay(year: 2000, month: 1, day: 1))
        XCTAssertNotEqual(resolution.day, CalendarDay(year: 2000, month: 1, day: 2))
    }

    /// 名簿の以前の版（日時で保存）を読み、年月日の新しい版で書き直す
    func testPersonStoreMigratesLegacyTimestamps() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("people.json")
        let legacy = """
        {"version":1,"people":[{"id":"6E3A0001-0000-4000-8000-000000000009","name":"母",\
        "birthDate":"1999-12-31T15:00:00Z","gender":2,"kind":0}]}
        """
        try Data(legacy.utf8).write(to: url)

        let store = PersonStore(fileURL: url)
        XCTAssertNil(store.lastError)
        XCTAssertEqual(store.people.first?.birthDate, CalendarDay(year: 2000, month: 1, day: 1))

        let saved = try XCTUnwrap(String(data: Data(contentsOf: url), encoding: .utf8))
        XCTAssertTrue(saved.contains("\"2000-01-01\""), saved)
        XCTAssertTrue(saved.contains("\"version\" : 2"), saved)
        XCTAssertEqual(PersonStore(fileURL: url).people, store.people)
    }

    /// 以前の版のバックアップ（日時で保存）も読み込める
    func testLegacyBackupDecodes() throws {
        let legacy = """
        {"version":1,"exportedAt":"2026-09-01T00:00:00Z","appVersion":"1.2.3",\
        "memos":{"myself":{},"people":{}},\
        "people":[{"id":"6E3A0001-0000-4000-8000-000000000009","name":"母",\
        "birthDate":"1938-03-02T15:00:00Z","gender":2,"kind":0}]}
        """
        let document = try BackupCoder.decode(Data(legacy.utf8))
        XCTAssertNoThrow(try BackupValidator.validate(document))
        XCTAssertEqual(document.people.first?.birthDate, CalendarDay(year: 1938, month: 3, day: 3))
    }

    /// 自分の生年月日も、以前の版の日時から年月日へ移して保存し直す
    func testSettingsMigrateLegacyBirthDate() throws {
        let suiteName = "CalendarDayTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(legacyTokyoNewYear, forKey: "birthDate")

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.birthDate, CalendarDay(year: 2000, month: 1, day: 1))
        XCTAssertEqual(defaults.string(forKey: "birthDay"), "2000-01-01")
        XCTAssertNil(defaults.object(forKey: "birthDate"))
        XCTAssertEqual(AppSettings(defaults: defaults).birthDate, CalendarDay(year: 2000, month: 1, day: 1))
    }

    /// 言い切れない名簿の日付は、推測で年月日に書き換えず元の日時のまま残し、保存し直すと確定する
    func testPersonStoreKeepsAmbiguousLegacyTimestamp() throws {
        let url = try temporaryPeopleURL()
        let id = UUID(uuidString: "6E3A0001-0000-4000-8000-000000000009")!
        let legacy = """
        {"version":1,"people":[{"id":"\(id.uuidString)","name":"母",\
        "birthDate":"2000-01-01T10:00:00Z","gender":2,"kind":0}]}
        """
        try Data(legacy.utf8).write(to: url)

        let store = PersonStore(fileURL: url)
        XCTAssertNil(store.lastError)
        let person = try XCTUnwrap(store.people.first)
        XCTAssertTrue(person.needsBirthDateConfirmation)

        // 版を上げて書き直しても、日時は元のまま
        let saved = try XCTUnwrap(String(data: Data(contentsOf: url), encoding: .utf8))
        XCTAssertTrue(saved.contains("2000-01-01T10:00:00Z"), saved)
        XCTAssertTrue(PersonStore(fileURL: url).people.first?.needsBirthDateConfirmation == true)

        // 利用者が日付を保存し直すと年月日に確定する
        let confirmed = try XCTUnwrap(CalendarDay(year: 2000, month: 1, day: 1))
        XCTAssertTrue(store.update(id: id, name: person.name, birthDate: confirmed, gender: person.gender, kind: person.kind))
        let resaved = try XCTUnwrap(String(data: Data(contentsOf: url), encoding: .utf8))
        XCTAssertTrue(resaved.contains("\"2000-01-01\""), resaved)
        XCTAssertFalse(resaved.contains("T10:00:00Z"), resaved)
        let reloaded = try XCTUnwrap(PersonStore(fileURL: url).people.first)
        XCTAssertFalse(reloaded.needsBirthDateConfirmation)
        XCTAssertEqual(reloaded.birthDate, confirmed)
    }

    /// 言い切れない自分の生年月日は、以前の日時を消さずに確かめてもらう印を付ける
    func testSettingsKeepAmbiguousLegacyBirthDate() throws {
        let suiteName = "CalendarDayTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(legacyHonoluluNewYear, forKey: "birthDate")

        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.birthDateNeedsConfirmation)
        XCTAssertNotNil(settings.birthDate)
        XCTAssertNil(defaults.string(forKey: "birthDay"))
        XCTAssertEqual(defaults.object(forKey: "birthDate") as? Date, legacyHonoluluNewYear)
        XCTAssertTrue(AppSettings(defaults: defaults).birthDateNeedsConfirmation)

        let confirmed = try XCTUnwrap(CalendarDay(year: 2000, month: 1, day: 1))
        settings.birthDate = confirmed
        XCTAssertFalse(settings.birthDateNeedsConfirmation)
        XCTAssertEqual(defaults.string(forKey: "birthDay"), "2000-01-01")
        XCTAssertNil(defaults.object(forKey: "birthDate"))
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertFalse(reloaded.birthDateNeedsConfirmation)
        XCTAssertEqual(reloaded.birthDate, confirmed)
    }

    /// 年齢・学齢・九星は年月日だけで決まる
    func testCalculationsUseCalendarDayOnly() throws {
        let birth = try XCTUnwrap(CalendarDay(year: 2000, month: 1, day: 1))
        XCTAssertEqual(AgeCalculator.birthYear(from: birth), 2000)
        XCTAssertEqual(SchoolAge.entranceYear(for: birth), 2006)
        XCTAssertEqual(NineStar.forBirthDate(birth), NineStar.forStarYear(1999))
        let today = try XCTUnwrap(CalendarDay(year: 2026, month: 1, day: 1))
        XCTAssertEqual(AgeCalculator.currentActualAge(birthDate: birth, today: today), 26)
    }
}
