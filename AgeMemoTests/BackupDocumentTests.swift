// メモと名簿の書き出し・取り込みを検証する

import XCTest
@testable import AgeMemo

@MainActor
final class BackupDocumentTests: XCTestCase {
    private var memoURL: URL!
    private var personURL: URL!

    override func setUp() {
        super.setUp()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        memoURL = directory.appendingPathComponent("memos.json", isDirectory: false)
        personURL = directory.appendingPathComponent("people.json", isDirectory: false)
    }

    override func tearDown() {
        if let directory = memoURL?.deletingLastPathComponent() {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    /// 退避を経ていない不正なファイルは引き続き拒否する
    func testUnfilteredOrphanMemoFailsValidation() throws {
        let id = UUID()
        let memo = YearMemo(text: "残っているメモ", updatedAt: .now)
        let memos = MemoBackup(myself: [:], people: [id.uuidString: [2026: memo]])
        let document = BackupDocument(memos: memos, people: [])
        XCTAssertThrowsError(try BackupCoder.encode(document)) { error in
            XCTAssertEqual(error as? BackupError, .inconsistentData)
        }
        let folder = memoURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertThrowsError(try AutomaticBackupFiles.save(document, in: folder, owner: UUID(),
                                                           previousDigest: nil, previousDate: nil)) { error in
            XCTAssertEqual(error as? BackupError, .inconsistentData)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    /// 孤立メモだけを端末に保管し、正常なメモを手動・自動の両方で保存できる
    func testOrphanArchiveAllowsBackups() async throws {
        let store = MemoStore(fileURL: memoURL)
        let people = PersonStore(fileURL: personURL)
        let date = try XCTUnwrap(CalendarDay(year: 1990, month: 1, day: 1))
        let person = Person(name: "家族", birthDate: date)
        try people.replaceAll(with: [person])
        let missing = UUID()
        store.update(year: 2024, text: "自分", owner: .myself)
        store.update(year: 2025, text: "家族", owner: .person(person.id))
        store.update(year: 2026, text: "退避", owner: .person(missing))
        store.flushPendingSave()
        let original = store.snapshot()
        let copy = try store.backupSnapshot(for: people.people)
        XCTAssertEqual(store.snapshot(), original)
        XCTAssertNil(copy.people[missing.uuidString])
        XCTAssertEqual(copy.people[person.id.uuidString]?[2025]?.text, "家族")
        XCTAssertEqual(copy.myself[2024]?.text, "自分")
        let document = BackupDocument(memos: copy, people: people.people)
        let restored = try BackupCoder.decode(BackupCoder.encode(document))
        try BackupValidator.validate(restored)
        let folder = memoURL.deletingLastPathComponent()
        XCTAssertNotNil(try AutomaticBackupFiles.save(document, in: folder, owner: UUID(),
                                                      previousDigest: nil, previousDate: nil))

        // 復元時にも同じ記録を重複させず、元のIDと本文を後から確認できる
        try await BackupRestorer.apply(restored, memoStore: store, personStore: people)
        let directory = folder.appendingPathComponent("OrphanedMemos")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let archived = MemoStore(fileURL: try XCTUnwrap(files.first))
        XCTAssertEqual(archived.text(for: 2026, owner: .person(missing)), "退避")
        XCTAssertNil(archived.text(for: 2024, owner: .myself))
        XCTAssertNil(archived.text(for: 2025, owner: .person(person.id)))
        XCTAssertEqual(store.snapshot(), restored.memos)
    }

    /// 退避先が使えないときは復元で元のメモを消さない
    func testArchiveFailurePreservesOrphanBeforeRestore() async throws {
        let store = MemoStore(fileURL: memoURL)
        let people = PersonStore(fileURL: personURL)
        let owner = MemoOwner.person(UUID())
        store.update(year: 2026, text: "残す", owner: owner)
        store.flushPendingSave()
        let folder = memoURL.deletingLastPathComponent()
        try Data().write(to: folder.appendingPathComponent("OrphanedMemos"))
        let empty = BackupDocument(memos: MemoBackup(myself: [:], people: [:]), people: [])
        // 退避失敗時は復元の確定前に中止する
        do {
            try await BackupRestorer.apply(empty, memoStore: store, personStore: people)
            XCTFail("退避できないまま復元されました")
        } catch {
            XCTAssertEqual(error as? BackupError, .restoreFailed)
        }
        XCTAssertEqual(MemoStore(fileURL: memoURL).text(for: 2026, owner: owner), "残す")
    }

    /// 名簿の長文を非同期で読み込み、確定後の復元と再書き出しで末尾まで保つ
    func testAsyncImportPreservesLongRosterMemo() async throws {
        let day = try XCTUnwrap(CalendarDay(year: 1990, month: 1, day: 1))
        let person = Person(name: "父", birthDate: day)
        let longText = String(repeating: "あ", count: 398) + "末尾"
        let memo = YearMemo(text: longText, updatedAt: .now)
        let backup = MemoBackup(myself: [:], people: [person.id.uuidString: [2026: memo]])
        let document = BackupDocument(memos: backup, people: [person])
        let folder = memoURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("backup.json")
        try BackupCoder.encode(document).write(to: file)
        let imported = try await BackupFileOperation.read(file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: memoURL.path))
        let memos = MemoStore(fileURL: memoURL)
        let people = PersonStore(fileURL: personURL)
        try await BackupRestorer.apply(imported, memoStore: memos, personStore: people)
        let reopened = MemoStore(fileURL: memoURL)
        XCTAssertEqual(reopened.text(for: 2026, owner: .person(person.id)), longText)
        XCTAssertEqual(reopened.snapshot(), imported.memos)
    }

    /// 不正なファイルは復元の確認に進めない
    func testAsyncImportRejectsUnsupportedBackup() async throws {
        let folder = memoURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("unsupported.json")
        let document = BackupDocument(memos: MemoBackup(myself: [:], people: [:]), people: [],
                                      version: BackupDocument.currentVersion + 1)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(document).write(to: file)
        do {
            _ = try await BackupFileOperation.read(file)
            XCTFail("未対応の形式が読み込まれました")
        } catch {
            XCTAssertEqual(error as? BackupError, .unsupportedVersion)
        }
    }

    /// 旧上限を超える名簿も最後の記念日とメモまで復元する
    func testRestoreBeyondFormerRosterLimit() async throws {
        let date = try XCTUnwrap(CalendarDay(year: 2000, month: 1, day: 1))
        var entries = (1...60).map { Person(name: "人物\($0)", birthDate: date) }
        let anniversary = Person(name: "結婚記念日", birthDate: date, kind: .anniversary)
        entries.append(anniversary)
        let note = YearMemo(text: "銀婚式", updatedAt: .now)
        let backup = MemoBackup(myself: [:], people: [anniversary.id.uuidString: [2025: note]])
        let document = BackupDocument(memos: backup, people: entries)
        let memos = MemoStore(fileURL: memoURL)
        let people = PersonStore(fileURL: personURL)
        let restored = try BackupCoder.decode(BackupCoder.encode(document))
        try BackupValidator.validate(restored)
        try await BackupRestorer.apply(restored, memoStore: memos, personStore: people)
        XCTAssertEqual(people.people, entries)
        XCTAssertEqual(memos.text(for: 2025, owner: .person(anniversary.id)), note.text)
    }

    /// 書き出したファイルを読み込むと、メモと名簿が元どおりになる
    func testExportThenImportRestoresBothStores() throws {
        let birthDate = try XCTUnwrap(
            CalendarDay(year: 1938, month: 3, day: 3)
        )
        let memoStore = MemoStore(fileURL: memoURL)
        let personStore = PersonStore(fileURL: personURL)
        personStore.add(name: "母", birthDate: birthDate, gender: .female)
        let personID = try XCTUnwrap(personStore.people.first?.id)
        memoStore.update(year: 1989, text: "平成に改元", owner: .myself)
        memoStore.update(year: 2026, text: "この人のメモ", owner: .person(personID))
        memoStore.flushPendingSave()

        let data = try BackupCoder.encode(
            BackupDocument(memos: memoStore.snapshot(), people: personStore.snapshot())
        )

        // 別の内容が入った状態から取り込んでも、ファイルの内容へ置き換わる
        let otherMemoStore = MemoStore(fileURL: memoURL)
        let otherPersonStore = PersonStore(fileURL: personURL)
        otherMemoStore.update(year: 2000, text: "消えるはずのメモ", owner: .myself)
        otherPersonStore.add(name: "消えるはずの人", birthDate: birthDate)

        let restored = try BackupCoder.decode(data)
        try otherMemoStore.replaceAll(with: restored.memos)
        try otherPersonStore.replaceAll(with: restored.people)

        XCTAssertEqual(otherMemoStore.text(for: 1989, owner: .myself), "平成に改元")
        XCTAssertEqual(otherMemoStore.text(for: 2026, owner: .person(personID)), "この人のメモ")
        XCTAssertNil(otherMemoStore.text(for: 2000, owner: .myself))
        XCTAssertEqual(otherPersonStore.people.count, 1)
        XCTAssertEqual(otherPersonStore.people.first?.name, "母")

        // 取り込んだ内容はファイルにも残り、次の起動でも読める
        XCTAssertEqual(MemoStore(fileURL: memoURL).text(for: 1989, owner: .myself), "平成に改元")
        XCTAssertEqual(PersonStore(fileURL: personURL).people.first?.name, "母")
    }

    /// 確認画面に見せる件数が、メモと名簿の実数と合う
    func testSummaryCountsMemosAndPeople() throws {
        let personID = UUID()
        let document = BackupDocument(
            memos: MemoBackup(
                myself: [1989: YearMemo(text: "自分", updatedAt: .now)],
                people: [personID.uuidString: [
                    2025: YearMemo(text: "1件目", updatedAt: .now),
                    2026: YearMemo(text: "2件目", updatedAt: .now),
                ]]
            ),
            people: []
        )
        XCTAssertEqual(document.summary.memoCount, 3)
        XCTAssertEqual(document.summary.personCount, 0)
    }

    /// 関係のないJSONを選んでも取り込まない
    func testDecodeRejectsUnrelatedJSON() {
        XCTAssertThrowsError(try BackupCoder.decode(Data(#"{"hello":1}"#.utf8)))
    }

    /// 現在と異なるバックアップ形式は新旧を問わず拒否する
    func testValidatorRejectsUnsupportedVersions() {
        for version in [0, BackupDocument.currentVersion + 1] {
            let document = BackupDocument(
                memos: MemoBackup(myself: [:], people: [:]),
                people: [],
                version: version
            )
            XCTAssertThrowsError(try BackupValidator.validate(document)) { error in
                XCTAssertEqual(error as? BackupError, .unsupportedVersion)
            }
        }
    }

    /// 空名・重複ID・名簿にない人のメモは読み込み前に拒否する
    func testValidatorRejectsInvalidRosterRelationships() throws {
        let date = try XCTUnwrap(
            CalendarDay(year: 1963, month: 9, day: 1)
        )
        let duplicateID = UUID()
        let invalidDocuments = [
            BackupDocument(
                memos: MemoBackup(myself: [:], people: [:]),
                people: [Person(name: "   ", birthDate: date)]
            ),
            BackupDocument(
                memos: MemoBackup(myself: [:], people: [:]),
                people: [
                    Person(id: duplicateID, name: "一人目", birthDate: date),
                    Person(id: duplicateID, name: "二人目", birthDate: date),
                ]
            ),
            BackupDocument(
                memos: MemoBackup(
                    myself: [:],
                    people: [UUID().uuidString: [2026: YearMemo(text: "孤立", updatedAt: .now)]]
                ),
                people: []
            ),
            BackupDocument(
                memos: MemoBackup(
                    myself: [AppConfig.yearRange.lowerBound - 1: YearMemo(text: "範囲外", updatedAt: .now)],
                    people: [:]
                ),
                people: []
            ),
        ]

        for document in invalidDocuments {
            XCTAssertThrowsError(try BackupValidator.validate(document)) { error in
                XCTAssertEqual(error as? BackupError, .decodeFailed)
            }
        }
    }

    /// ファイル名は書き出した日時から作る
    func testFileNameUsesExportDate() throws {
        let date = try XCTUnwrap(
            Calendar(identifier: .gregorian).date(
                from: DateComponents(year: 2026, month: 9, day: 5, hour: 14, minute: 30)
            )
        )
        XCTAssertEqual(BackupCoder.fileName(for: date), "Nenrin-20260905-1430.json")
    }

    /// メモの保存に失敗した場合は、画面上の内容も置き換えない
    func testMemoReplacementFailureKeepsCurrentData() throws {
        let store = MemoStore(fileURL: memoURL)
        store.update(year: 2026, text: "現在のメモ", owner: .myself)
        store.flushPendingSave()
        try FileManager.default.removeItem(at: memoURL)
        try FileManager.default.createDirectory(at: memoURL, withIntermediateDirectories: true)

        let replacement = MemoBackup(
            myself: [2027: YearMemo(text: "読み込み対象", updatedAt: .now)],
            people: [:]
        )
        XCTAssertThrowsError(try store.replaceAll(with: replacement))
        XCTAssertEqual(store.text(for: 2026, owner: .myself), "現在のメモ")
        XCTAssertNil(store.text(for: 2027, owner: .myself))
    }

    /// 名簿の保存に失敗した場合は、画面上の内容も置き換えない
    func testPersonReplacementFailureKeepsCurrentData() throws {
        let birthDate = try XCTUnwrap(
            CalendarDay(year: 1963, month: 9, day: 1)
        )
        let store = PersonStore(fileURL: personURL)
        store.add(name: "現在の人", birthDate: birthDate)
        try FileManager.default.removeItem(at: personURL)
        try FileManager.default.createDirectory(at: personURL, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try store.replaceAll(with: [Person(name: "読み込み対象", birthDate: birthDate)])
        )
        XCTAssertEqual(store.people.first?.name, "現在の人")
    }

    /// 再検証に失敗した場合も、両方のロックを解除して保存待ちのメモを残す
    func testInvalidRestoreUnlocksStores() async throws {
        let memos = MemoStore(fileURL: memoURL)
        let people = PersonStore(fileURL: personURL)
        memos.update(year: 2026, text: "保存待ち", owner: .myself)
        let invalid = MemoBackup(myself: [:], people: ["invalid": [:]])
        do {
            try await BackupRestorer.apply(BackupDocument(memos: invalid, people: []),
                                           memoStore: memos, personStore: people)
            XCTFail("不正な持ち主を取り込みました")
        } catch {
            XCTAssertEqual(error as? BackupError, .decodeFailed)
        }
        XCTAssertFalse(memos.isRestoring)
        XCTAssertFalse(people.isRestoring)
        memos.flushPendingSave()
        XCTAssertEqual(MemoStore(fileURL: memoURL).text(for: 2026, owner: .myself), "保存待ち")
    }

    /// 名簿の復元に失敗した場合は、先に置き換えたメモも元へ戻す
    func testRestoreRollsBackMemoWhenPersonSaveFails() async throws {
        let birthDate = try XCTUnwrap(
            CalendarDay(year: 1963, month: 9, day: 1)
        )
        let memoStore = MemoStore(fileURL: memoURL)
        let personStore = PersonStore(fileURL: personURL)
        memoStore.update(year: 2026, text: "以前のメモ", owner: .myself)
        memoStore.flushPendingSave()
        personStore.add(name: "以前の人", birthDate: birthDate)
        try FileManager.default.removeItem(at: personURL)
        try FileManager.default.createDirectory(at: personURL, withIntermediateDirectories: true)

        let document = BackupDocument(
            memos: MemoBackup(
                myself: [2027: YearMemo(text: "新しいメモ", updatedAt: .now)],
                people: [:]
            ),
            people: [Person(name: "新しい人", birthDate: birthDate)]
        )
        // 非同期の書き込み失敗後はロックを解除し、ファイルも元に戻す
        let original = try Data(contentsOf: memoURL)
        do {
            try await BackupRestorer.apply(document, memoStore: memoStore, personStore: personStore)
            XCTFail("名簿の保存に失敗しても復元が完了しました")
        } catch {
            XCTAssertEqual(error as? BackupError, .restoreFailed)
        }
        XCTAssertFalse(memoStore.isRestoring)
        XCTAssertFalse(personStore.isRestoring)
        XCTAssertEqual(try Data(contentsOf: memoURL), original)
        XCTAssertEqual(memoStore.text(for: 2026, owner: .myself), "以前のメモ")
        XCTAssertNil(memoStore.text(for: 2027, owner: .myself))
        XCTAssertEqual(personStore.people.first?.name, "以前の人")
    }

    /// メモ削除に失敗した場合は先に削除した名簿を元へ戻す
    func testPersonDeletionRollsBackPersonWhenMemoSaveFails() throws {
        let birthDate = try XCTUnwrap(
            CalendarDay(year: 1963, month: 9, day: 1)
        )
        let memoStore = MemoStore(fileURL: memoURL)
        let personStore = PersonStore(fileURL: personURL)
        XCTAssertTrue(personStore.add(name: "残す人", birthDate: birthDate))
        let personID = try XCTUnwrap(personStore.people.first?.id)
        memoStore.update(year: 2026, text: "残すメモ", owner: .person(personID))
        memoStore.flushPendingSave()
        try FileManager.default.removeItem(at: memoURL)
        try FileManager.default.createDirectory(at: memoURL, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try PersonDeletionCoordinator.delete(
                id: personID,
                memoStore: memoStore,
                personStore: personStore
            )
        ) { error in
            XCTAssertEqual(error as? PersonDeletionError, .deleteFailed)
        }
        XCTAssertEqual(personStore.people.first?.id, personID)
        XCTAssertEqual(memoStore.text(for: 2026, owner: .person(personID)), "残すメモ")
        XCTAssertEqual(PersonStore(fileURL: personURL).people.first?.id, personID)
    }

    /// 名簿を削除すると、その人だけのメモも同時に保存先から消える
    func testPersonDeletionRemovesPersonAndOwnedMemos() throws {
        let birthDate = try XCTUnwrap(
            CalendarDay(year: 1963, month: 9, day: 1)
        )
        let memoStore = MemoStore(fileURL: memoURL)
        let personStore = PersonStore(fileURL: personURL)
        XCTAssertTrue(personStore.add(name: "削除する人", birthDate: birthDate))
        let personID = try XCTUnwrap(personStore.people.first?.id)
        memoStore.update(year: 2026, text: "削除するメモ", owner: .person(personID))
        memoStore.update(year: 2026, text: "残すメモ", owner: .myself)
        memoStore.flushPendingSave()

        try PersonDeletionCoordinator.delete(
            id: personID,
            memoStore: memoStore,
            personStore: personStore
        )

        XCTAssertTrue(PersonStore(fileURL: personURL).people.isEmpty)
        let loadedMemos = MemoStore(fileURL: memoURL)
        XCTAssertNil(loadedMemos.text(for: 2026, owner: .person(personID)))
        XCTAssertEqual(loadedMemos.text(for: 2026, owner: .myself), "残すメモ")
    }

    /// ファイル操作では利用者のキャンセルだけを通常の失敗と区別する
    func testFileCancellationDetection() {
        let cancellation = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        let failure = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        XCTAssertTrue(BackupFileOperation.isCancellation(cancellation))
        XCTAssertFalse(BackupFileOperation.isCancellation(failure))
    }
}
