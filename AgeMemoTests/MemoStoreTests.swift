// メモの文字数制限・削除・JSON保存を検証する

import XCTest
@testable import AgeMemo

@MainActor
final class MemoStoreTests: XCTestCase {
    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("memos.json", isDirectory: false)
    }

    override func tearDown() {
        if let directory = fileURL?.deletingLastPathComponent() {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    func testRoundTripAndDelete() {
        let store = MemoStore(fileURL: fileURL)
        store.update(year: 2026, text: "テスト", owner: .myself)
        store.flushPendingSave()

        let loaded = MemoStore(fileURL: fileURL)
        XCTAssertEqual(loaded.text(for: 2026, owner: .myself), "テスト")

        loaded.update(year: 2026, text: "", owner: .myself)
        loaded.flushPendingSave()
        XCTAssertNil(MemoStore(fileURL: fileURL).text(for: 2026, owner: .myself))
    }

    /// 上限での先頭・途中への挿入や貼り付けは末尾も更新日時も変えない
    func testMaximumLength() {
        let store = MemoStore(fileURL: fileURL)
        let original = String(repeating: "あ", count: AppConfig.maximumMemoLength - 2) + "末尾"
        store.update(year: 2026, text: original, owner: .myself)
        store.flushPendingSave()
        let previous = store.snapshot()
        for edit in ["先" + original, String(original.dropLast(2)) + "追記末尾", original + "後"] {
            store.update(year: 2026, text: edit, owner: .myself)
            store.flushPendingSave()
            XCTAssertEqual(store.snapshot(), previous)
        }
        XCTAssertEqual(MemoStore(fileURL: fileURL).text(for: 2026, owner: .myself), original)
        // 上限以内の置き換えは通常どおり反映する
        let replaced = "い" + String(original.dropFirst())
        store.update(year: 2026, text: replaced, owner: .myself)
        store.flushPendingSave()
        XCTAssertEqual(store.text(for: 2026, owner: .myself), replaced)
    }

    /// 自分と名簿を分け、空白・改行だけの年と表示範囲外の年を除外する
    func testYearsWithMemosByOwner() {
        let store = MemoStore(fileURL: fileURL)
        let person = MemoOwner.person(UUID())
        let anniversary = MemoOwner.person(UUID())
        XCTAssertTrue(store.yearsWithMemos(for: .myself).isEmpty)
        store.update(year: 1989, text: "進学", owner: .myself)
        store.update(year: 2020, text: "　 \n\t", owner: .myself)
        store.update(year: 2026, text: "夏休み\n京都旅行", owner: .myself)
        store.update(year: AppConfig.yearRange.upperBound + 1, text: "範囲外", owner: .myself)
        store.update(year: 2026, text: "誕生日", owner: person)
        store.update(year: 2000, text: "結婚", owner: anniversary)

        XCTAssertEqual(store.yearsWithMemos(for: .myself), [1989, 2026])
        XCTAssertEqual(store.yearsWithMemos(for: person), [2026])
        XCTAssertEqual(store.yearsWithMemos(for: anniversary), [2000])

        // 最後のメモを消した直後と再読み込み後の両方で件数を確かめる
        store.update(year: 2026, text: "", owner: person)
        XCTAssertTrue(store.yearsWithMemos(for: person).isEmpty)
        store.flushPendingSave()
        let loaded = MemoStore(fileURL: fileURL)
        XCTAssertTrue(loaded.yearsWithMemos(for: person).isEmpty)
        XCTAssertEqual(loaded.yearsWithMemos(for: .myself), [1989, 2026])
        XCTAssertEqual(loaded.yearsWithMemos(for: anniversary), [2000])
    }

    /// 同じ年でも持ち主が違えば別のメモとして保存される
    func testMemosAreSeparatePerOwner() {
        let first = UUID()
        let second = UUID()
        let store = MemoStore(fileURL: fileURL)
        store.update(year: 2026, text: "自分のメモ", owner: .myself)
        store.update(year: 2026, text: "1人目のメモ", owner: .person(first))
        store.update(year: 2026, text: "2人目のメモ", owner: .person(second))
        store.flushPendingSave()

        let loaded = MemoStore(fileURL: fileURL)
        XCTAssertEqual(loaded.text(for: 2026, owner: .myself), "自分のメモ")
        XCTAssertEqual(loaded.text(for: 2026, owner: .person(first)), "1人目のメモ")
        XCTAssertEqual(loaded.text(for: 2026, owner: .person(second)), "2人目のメモ")
    }

    /// 名簿から人を消しても、他の持ち主のメモは残る
    func testRemoveAllForOwner() {
        let personID = UUID()
        let store = MemoStore(fileURL: fileURL)
        store.update(year: 2026, text: "自分のメモ", owner: .myself)
        store.update(year: 2026, text: "この人のメモ", owner: .person(personID))
        XCTAssertTrue(store.hasMemos(for: .person(personID)))

        store.removeAll(for: .person(personID))
        store.flushPendingSave()
        XCTAssertFalse(store.hasMemos(for: .person(personID)))

        let loaded = MemoStore(fileURL: fileURL)
        XCTAssertNil(loaded.text(for: 2026, owner: .person(personID)))
        XCTAssertEqual(loaded.text(for: 2026, owner: .myself), "自分のメモ")
    }

    /// 削除を保存できない場合は画面上のメモも残す
    func testRemoveAllFailureKeepsCurrentMemo() throws {
        let personID = UUID()
        let store = MemoStore(fileURL: fileURL)
        store.update(year: 2026, text: "残すメモ", owner: .person(personID))
        store.flushPendingSave()
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        XCTAssertFalse(store.removeAll(for: .person(personID)))
        XCTAssertEqual(store.text(for: 2026, owner: .person(personID)), "残すメモ")
        XCTAssertEqual(store.lastError, .saveFailed)
    }

    /// 1.0.0形式（持ち主の区別がない）のメモは自分のメモとして読み込む
    func testLegacyDocumentMigratesToMyself() throws {
        // 旧版の上限まで入力したメモの末尾も移行する
        let original = String(repeating: "あ", count: 395) + "平成に改元"
        let legacy = """
        {
          "version": 1,
          "memos": { "1989": { "text": "\(original)", "updatedAt": "2026-09-05T00:00:00Z" } }
        }
        """
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(legacy.utf8).write(to: fileURL, options: .atomic)

        let store = MemoStore(fileURL: fileURL)
        XCTAssertEqual(store.text(for: 1989, owner: .myself), original)

        // 書き戻すと version 2 の形になり、次回以降もそのまま読める
        store.flushPendingSave()
        let reloaded = MemoStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.text(for: 1989, owner: .myself), original)
        XCTAssertNil(reloaded.lastError)
    }

    /// 旧版の長文は前後の空白だけを整え、編集・再起動後も全文を残す
    func testLongMemoSurvivesEditingAndReload() throws {
        let longText = "  " + String(repeating: "あ", count: AppConfig.maximumMemoLength + 10) + "  "
        let document = """
        {
          "version": 2,
          "myself": { "2026": { "text": "\(longText)", "updatedAt": "2026-09-05T00:00:00Z" } },
          "people": {}
        }
        """
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(document.utf8).write(to: fileURL, options: .atomic)

        let loaded = MemoStore(fileURL: fileURL)
        let original = longText.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(loaded.text(for: 2026, owner: .myself), original)
        let limit = MemoStore.editingLimit(for: original)
        XCTAssertEqual(limit, 400)
        XCTAssertEqual(MemoStore.editingLimit(for: "通常"), AppConfig.maximumMemoLength)
        let edited = original + "末尾"
        loaded.update(year: 2026, text: edited, owner: .myself)
        loaded.flushPendingSave()
        XCTAssertEqual(MemoStore(fileURL: fileURL).text(for: 2026, owner: .myself), edited)

        // 編集途中で一度短くして自動保存しても、同じ画面では書き直せる
        loaded.update(year: 2026, text: "途中", owner: .myself, editingLimit: limit)
        loaded.flushPendingSave()
        loaded.update(year: 2026, text: original, owner: .myself, editingLimit: limit)
        loaded.flushPendingSave()
        XCTAssertEqual(MemoStore(fileURL: fileURL).text(for: 2026, owner: .myself), original)
    }
}

@MainActor
final class PersonStoreTests: XCTestCase {
    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("people.json", isDirectory: false)
    }

    override func tearDown() {
        if let directory = fileURL?.deletingLastPathComponent() {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    func testRoundTripUpdateAndDeleteByID() throws {
        let firstDate = try XCTUnwrap(CalendarDay(year: 1963, month: 9, day: 1))
        let updatedDate = try XCTUnwrap(CalendarDay(year: 1964, month: 10, day: 2))
        let store = PersonStore(fileURL: fileURL)

        store.add(name: "本人", birthDate: firstDate, gender: .male)
        let personID = try XCTUnwrap(store.people.first?.id)
        store.update(id: personID, name: "更新後", birthDate: updatedDate, gender: .female)

        // 再読込後も同じIDへ編集内容が保存されることを確認する
        let loaded = PersonStore(fileURL: fileURL)
        XCTAssertEqual(loaded.people.first?.id, personID)
        XCTAssertEqual(loaded.people.first?.name, "更新後")
        XCTAssertEqual(loaded.people.first?.birthDate, updatedDate)
        XCTAssertEqual(loaded.people.first?.gender, .female)

        loaded.delete(id: personID)
        XCTAssertTrue(PersonStore(fileURL: fileURL).people.isEmpty)
    }

    /// 人物と記念日が混在しても、動かした側の順序だけを保存する
    func testMoveWithinRosterGroup() throws {
        let store = PersonStore(fileURL: fileURL)
        let date = try XCTUnwrap(CalendarDay(isoString: "2000-02-29"))
        store.add(name: "母", birthDate: date)
        store.add(name: "開店", birthDate: date, kind: .anniversary)
        store.add(name: "父", birthDate: date)
        store.add(name: "創立", birthDate: date, kind: .anniversary)
        let ids = store.people.map(\.id)
        guard ids.count == 4 else { return XCTFail("名簿の準備に失敗") }

        XCTAssertTrue(store.move(from: IndexSet(integer: 0), to: 2, within: .birthday))
        XCTAssertEqual(store.people.map(\.id), [ids[2], ids[1], ids[0], ids[3]])
        XCTAssertTrue(store.move(from: IndexSet(integer: 1), to: 0, within: .anniversary))
        XCTAssertEqual(PersonStore(fileURL: fileURL).people.map(\.id), [ids[2], ids[3], ids[0], ids[1]])
    }

    /// 記念日の種別が保存後の再読込でも維持される
    func testAnniversaryKindRoundTrip() throws {
        let date = try XCTUnwrap(
            CalendarDay(year: 1995, month: 3, day: 2)
        )
        let store = PersonStore(fileURL: fileURL)
        store.add(name: "創立記念日", birthDate: date, kind: .anniversary)

        let loaded = PersonStore(fileURL: fileURL)
        XCTAssertEqual(loaded.people.first?.kind, .anniversary)
        XCTAssertEqual(loaded.people.first?.birthDate, date)
    }

    /// 1.0.0形式のkindがない名簿は誕生日として読み込む
    func testLegacyDocumentWithoutKindDefaultsToBirthday() throws {
        let date = try XCTUnwrap(
            CalendarDay(year: 1963, month: 9, day: 1)
        )
        let store = PersonStore(fileURL: fileURL)
        store.add(name: "本人", birthDate: date, gender: .male)

        let savedData = try Data(contentsOf: fileURL)
        var document = try XCTUnwrap(
            JSONSerialization.jsonObject(with: savedData) as? [String: Any]
        )
        var people = try XCTUnwrap(document["people"] as? [[String: Any]])
        people[0].removeValue(forKey: "kind")
        document["people"] = people
        try JSONSerialization.data(withJSONObject: document).write(to: fileURL, options: .atomic)

        let loaded = PersonStore(fileURL: fileURL)
        XCTAssertEqual(loaded.people.first?.kind, .birthday)
        XCTAssertEqual(loaded.people.first?.gender, .male)
    }

    /// 保存できない場合は追加を画面上の名簿へも反映しない
    func testAddFailureKeepsCurrentPeople() throws {
        let date = try XCTUnwrap(
            CalendarDay(year: 1963, month: 9, day: 1)
        )
        // 読み込みのあとで保存先をふさぐ。読み込む前にふさぐと、読めないファイルとして保護される
        let store = PersonStore(fileURL: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)
        XCTAssertFalse(store.add(name: "保存できない人", birthDate: date))
        XCTAssertTrue(store.people.isEmpty)
        XCTAssertEqual(store.lastError, .saveFailed)
    }

    /// 編集・削除・並べ替えを保存できない場合も元の名簿を保つ
    func testMutationFailuresKeepCurrentPeople() throws {
        let firstDate = try XCTUnwrap(CalendarDay(year: 1963, month: 9, day: 1))
        let secondDate = try XCTUnwrap(CalendarDay(year: 1964, month: 10, day: 2))
        let store = PersonStore(fileURL: fileURL)
        XCTAssertTrue(store.add(name: "一人目", birthDate: firstDate))
        XCTAssertTrue(store.add(name: "二人目", birthDate: secondDate))
        let original = store.people
        let firstID = try XCTUnwrap(original.first?.id)
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        XCTAssertFalse(store.update(id: firstID, name: "変更後", birthDate: secondDate))
        XCTAssertEqual(store.people, original)
        XCTAssertFalse(store.delete(id: firstID))
        XCTAssertEqual(store.people, original)
        XCTAssertFalse(store.move(from: IndexSet(integer: 0), to: 2))
        XCTAssertEqual(store.people, original)
    }

    /// 起動時に空名と重複IDを除き、名前を現在の上限へ整える
    func testStoredPeopleAreNormalizedWhenLoaded() throws {
        let date = try XCTUnwrap(
            CalendarDay(year: 1963, month: 9, day: 1)
        )
        let outOfRangeDate = try XCTUnwrap(
            CalendarDay(year: AppConfig.yearRange.lowerBound - 1, month: 1, day: 1)
        )
        let duplicateID = UUID()
        let people = [
            Person(id: duplicateID, name: "  " + String(repeating: "名", count: AppConfig.maximumPersonNameLength + 1), birthDate: date),
            Person(id: duplicateID, name: "重複", birthDate: date),
            Person(name: "   ", birthDate: date),
            Person(name: "範囲外", birthDate: outOfRangeDate),
        ]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(["version": 1])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["people"] = try JSONSerialization.jsonObject(with: encoder.encode(people))
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONSerialization.data(withJSONObject: json).write(to: fileURL, options: .atomic)

        let loaded = PersonStore(fileURL: fileURL)
        XCTAssertEqual(loaded.people.count, 1)
        XCTAssertEqual(loaded.people.first?.name.count, AppConfig.maximumPersonNameLength)
        XCTAssertEqual(PersonStore(fileURL: fileURL).people, loaded.people)
    }
}
