// 読み込めなかった名簿・メモのファイルを、そのあとの操作で上書きしないことを検証する

import XCTest
@testable import AgeMemo

@MainActor
final class UnreadableStoreFileTests: XCTestCase {
    private var directory: URL!
    private var memoURL: URL!
    private var personURL: URL!
    private let broken = Data("{ これは壊れたJSON".utf8)

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        memoURL = directory.appendingPathComponent("memos.json", isDirectory: false)
        personURL = directory.appendingPathComponent("people.json", isDirectory: false)
    }

    override func tearDown() {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    private func birthDate() throws -> CalendarDay {
        try XCTUnwrap(
            CalendarDay(year: 1963, month: 9, day: 1)
        )
    }

    /// 退避したファイル（*.unreadable-*.json）
    private func setAsideFiles(prefix: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("\(prefix).unreadable-") }
    }

    /// 名簿を読めなかったあとに追加しても、元のファイルを新しい1件で上書きしない
    func testAddDoesNotOverwriteUnreadablePersonFile() throws {
        try broken.write(to: personURL)
        let store = PersonStore(fileURL: personURL)
        XCTAssertTrue(store.isProtectingUnreadableFile)
        XCTAssertEqual(store.lastError, .loadFailed)

        XCTAssertFalse(store.add(name: "新しい人", birthDate: try birthDate()))
        XCTAssertTrue(store.people.isEmpty)
        XCTAssertEqual(store.lastError, .loadFailed)
        XCTAssertEqual(try Data(contentsOf: personURL), broken)
    }

    /// 新しい版の名簿ファイルも、読めない間は上書きしない
    func testUnsupportedPersonVersionIsProtected() throws {
        // 対応している版の1つ先（PersonDocument.currentVersion + 1）
        let future = Data(#"{"version":\#(PersonDocument.currentVersion + 1),"people":[]}"#.utf8)
        try future.write(to: personURL)
        let store = PersonStore(fileURL: personURL)
        XCTAssertTrue(store.isProtectingUnreadableFile)

        XCTAssertFalse(store.add(name: "新しい人", birthDate: try birthDate()))
        XCTAssertThrowsError(try store.replaceAll(with: []))
        XCTAssertEqual(try Data(contentsOf: personURL), future)
    }

    /// 所有者のUUIDが不正でも、正常な部分だけで原本を書き換えない
    func testInvalidMemoOwnerProtectsOriginalFile() throws {
        let source = Data("""
        {"version":2,"myself":{"2020":{"text":"自分","updatedAt":"2026-01-01T00:00:00Z"}},
         "people":{"invalid":{"2021":{"text":"保護","updatedAt":"2026-01-01T00:00:00Z"}}}}
        """.utf8)
        try source.write(to: memoURL)
        let store = MemoStore(fileURL: memoURL)
        XCTAssertTrue(store.isProtectingUnreadableFile)
        XCTAssertEqual(store.lastError, .loadFailed)
        store.update(year: 2020, text: "変更", owner: .myself)
        store.flushPendingSave()
        XCTAssertEqual(try Data(contentsOf: memoURL), source)
    }

    /// 大文字・小文字違いで同じ持ち主を二重指定した場合も上書きを防ぐ
    func testDuplicateMemoOwnerIsRejected() throws {
        let key = "AAAAAAAA-0000-0000-0000-000000000000"
        let id = try XCTUnwrap(UUID(uuidString: key))
        let person = Person(id: id, name: "家族", birthDate: try birthDate())
        let backup = MemoBackup(myself: [:], people: [key: [:], key.lowercased(): [:]])
        let document = BackupDocument(memos: backup, people: [person])
        XCTAssertThrowsError(try BackupValidator.validate(document))
        XCTAssertThrowsError(try MemoStore.decodedMemos(backup))
    }

    /// メモを読めなかったあとに入力・削除しても、元のファイルを上書きしない
    func testMemoEditsDoNotOverwriteUnreadableMemoFile() throws {
        try broken.write(to: memoURL)
        let store = MemoStore(fileURL: memoURL)
        XCTAssertTrue(store.isProtectingUnreadableFile)

        store.update(year: 2026, text: "新しいメモ", owner: .myself)
        store.flushPendingSave()
        XCTAssertNil(store.text(for: 2026, owner: .myself))
        // 画面上は空なので消す対象は無く、書かずに終わる
        store.removeAll(for: .myself)
        XCTAssertThrowsError(try store.replaceAll(with: MemoBackup(myself: [:], people: [:])))
        XCTAssertEqual(store.lastError, .loadFailed)
        XCTAssertEqual(try Data(contentsOf: memoURL), broken)
    }

    /// メモを読めないあいだは人を削除しない。メモファイル全体の上書きになるため
    func testPersonDeletionStopsWhileMemosAreProtected() throws {
        let personStore = PersonStore(fileURL: personURL)
        XCTAssertTrue(personStore.add(name: "残す人", birthDate: try birthDate()))
        let id = try XCTUnwrap(personStore.people.first?.id)
        try broken.write(to: memoURL)
        let memoStore = MemoStore(fileURL: memoURL)

        XCTAssertThrowsError(
            try PersonDeletionCoordinator.delete(id: id, memoStore: memoStore, personStore: personStore)
        ) { error in
            XCTAssertEqual(error as? PersonDeletionError, .memosProtected)
        }
        XCTAssertEqual(personStore.people.map(\.id), [id])
        XCTAssertEqual(try Data(contentsOf: memoURL), broken)
    }

    /// 書き出したファイルから復元すると、読めなかったファイルを別名で残してから置き換え、保護を解く
    func testRestoreSetsAsideUnreadableFilesAndUnlocks() async throws {
        try broken.write(to: memoURL)
        try broken.write(to: personURL)
        let memoStore = MemoStore(fileURL: memoURL)
        let personStore = PersonStore(fileURL: personURL)

        let document = BackupDocument(
            memos: MemoBackup(myself: [2026: YearMemo(text: "復元したメモ", updatedAt: .now)], people: [:]),
            people: [Person(name: "復元した人", birthDate: try birthDate())]
        )
        try await BackupRestorer.apply(document, memoStore: memoStore, personStore: personStore)

        XCTAssertFalse(memoStore.isProtectingUnreadableFile)
        XCTAssertFalse(personStore.isProtectingUnreadableFile)
        XCTAssertEqual(memoStore.text(for: 2026, owner: .myself), "復元したメモ")
        XCTAssertEqual(personStore.people.map(\.name), ["復元した人"])

        let memoAside = try setAsideFiles(prefix: "memos")
        let personAside = try setAsideFiles(prefix: "people")
        XCTAssertEqual(memoAside.count, 1)
        XCTAssertEqual(personAside.count, 1)
        XCTAssertEqual(try Data(contentsOf: memoAside[0]), broken)
        XCTAssertEqual(try Data(contentsOf: personAside[0]), broken)

        // 保護が解けたので、以後は通常どおり保存できる
        XCTAssertTrue(personStore.add(name: "追加した人", birthDate: try birthDate()))
        XCTAssertEqual(PersonStore(fileURL: personURL).people.count, 2)
    }

    /// 同じ秒に二度退避しても、前に退避したファイルを消さない
    func testSetAsideKeepsEarlierCopy() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try Data("1".utf8).write(to: personURL)
        try UnreadableStoreFile.setAside(personURL, now: now)
        try Data("2".utf8).write(to: personURL)
        try UnreadableStoreFile.setAside(personURL, now: now)

        let aside = try setAsideFiles(prefix: "people")
        XCTAssertEqual(aside.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: personURL.path))
        XCTAssertEqual(Set(try aside.map { try Data(contentsOf: $0) }), [Data("1".utf8), Data("2".utf8)])
    }
}
