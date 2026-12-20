// プラン別の追加上限と自動バックアップの保存範囲を確認する

import XCTest
@testable import AgeMemo

@MainActor
final class UsagePlanTests: XCTestCase {
    // 上限直前の追加だけを許可し、上限超過でも既存の件数は変更しない
    func testRosterLimits() {
        for (plan, limit) in [(UsagePlan.free, 3), (.advertising, 12)] {
            XCTAssertTrue(plan.allowsAdding(count: limit - 1))
            XCTAssertFalse(plan.allowsAdding(count: limit))
            XCTAssertFalse(plan.allowsAdding(count: limit + 1))
        }
        // 旧上限を超えても新規登録できる
        XCTAssertNil(UsagePlan.plus.limit)
        XCTAssertTrue(UsagePlan.plus.allowsAdding(count: 60))
        XCTAssertTrue(UsagePlan.plus.allowsAdding(count: 1000))
    }

    // 4件以上で広告なしに戻せず、3件ちょうどなら戻せる
    func testSwitchAtRosterLimit() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let plans = UsagePlanStore(defaults: defaults)
        plans.choose(.advertising, rosterCount: 12)
        XCTAssertEqual(plans.plan, .advertising)
        for count in [12, 4] {
            plans.choose(.free, rosterCount: count)
            XCTAssertEqual(plans.plan, .advertising)
            XCTAssertEqual(UsagePlanStore(defaults: defaults).plan, .advertising)
        }
        plans.choose(.free, rosterCount: 3)
        XCTAssertEqual(plans.plan, .free)
        plans.choose(.advertising, rosterCount: 13)
        XCTAssertEqual(plans.plan, .free)
    }

    // 保存できるのは無料の選択だけで、購入確認中は広告を出さない
    func testFreeChoiceAndPurchaseCheck() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let plans = UsagePlanStore(defaults: defaults)
        XCTAssertEqual(plans.plan, .free)
        plans.choose(.advertising, rosterCount: 3)
        plans.choose(.plus, rosterCount: 3)
        let reopened = UsagePlanStore(defaults: defaults)
        XCTAssertEqual(reopened.plan, .advertising)
        XCTAssertFalse(reopened.showsAds)
        XCTAssertFalse(AutomaticBackup(defaults: defaults).enabled)
    }

    /// 同名の最新ファイルが壊れている場合と、読めても本文が違う場合に再作成する
    func testRecreateDamagedAutomaticBackup() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let directory = folder.appendingPathComponent(AutomaticBackupFiles.directoryName)
        let owner = UUID()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let note = YearMemo(text: "保存する本文", updatedAt: date)
        let memos = MemoBackup(myself: [2026: note], people: [:])
        let original = BackupDocument(memos: memos, people: [], exportedAt: date)
        let digest = try XCTUnwrap(AutomaticBackupFiles.save(original, in: folder, owner: owner,
                                                             previousDigest: nil, previousDate: nil))
        let empty = BackupDocument(memos: MemoBackup(myself: [:], people: [:]), people: [], exportedAt: date)
        var previous = date
        for damaged in [Data("{".utf8), try BackupCoder.encode(empty)] {
            let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let latest = try XCTUnwrap(files.max { $0.lastPathComponent < $1.lastPathComponent })
            try damaged.write(to: latest, options: .atomic)
            let next = BackupDocument(memos: memos, people: [], exportedAt: previous.addingTimeInterval(86400))
            XCTAssertEqual(try AutomaticBackupFiles.save(next, in: folder, owner: owner,
                                                          previousDigest: digest, previousDate: previous), digest)
            let after = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let recreated = try XCTUnwrap(after.max { $0.lastPathComponent < $1.lastPathComponent })
            XCTAssertEqual(try BackupCoder.decode(Data(contentsOf: recreated)), next)
            XCTAssertNil(try AutomaticBackupFiles.save(next, in: folder, owner: owner,
                                                       previousDigest: digest, previousDate: next.exportedAt))
            previous = next.exportedAt
        }
    }

    // 手動ファイルと別端末の世代を残し、自端末の最新5件だけを保持する
    func testBackupRetentionAndManualRestore() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let directory = folder.appendingPathComponent(AutomaticBackupFiles.directoryName)
        let owner = UUID()
        let date = try XCTUnwrap(CalendarDay(year: 1990, month: 1, day: 1))
        let person = Person(name: "記念日", birthDate: date, kind: .anniversary)
        var document = BackupDocument(memos: MemoBackup(myself: [:], people: [:]), people: [person])
        _ = try AutomaticBackupFiles.save(document, in: folder, owner: UUID(), previousDigest: nil, previousDate: nil)
        let manual = directory.appendingPathComponent("手動.json")
        try BackupCoder.encode(document).write(to: manual)
        var digest: Data?
        var previousDate: Date?
        for index in 1...6 {
            let time = Date(timeIntervalSince1970: Double(index * 86400))
            let memo = YearMemo(text: String(index), updatedAt: time)
            document = BackupDocument(memos: MemoBackup(myself: [2026: memo], people: [:]),
                                      people: [person], exportedAt: time)
            digest = try AutomaticBackupFiles.save(document, in: folder, owner: owner, previousDigest: digest, previousDate: previousDate)
            XCTAssertNotNil(digest)
            previousDate = time
        }
        // 書き出し日時が変わっても、本文が同じなら追加しない
        let same = BackupDocument(memos: document.memos, people: document.people)
        XCTAssertNil(try AutomaticBackupFiles.save(same, in: folder, owner: owner, previousDigest: digest, previousDate: previousDate))
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 7)
        XCTAssertTrue(manager.fileExists(atPath: manual.path))
        let own = files.filter { $0.lastPathComponent.contains(owner.uuidString) }
        XCTAssertEqual(own.count, 5)
        let latest = try XCTUnwrap(own.max { $0.lastPathComponent < $1.lastPathComponent })
        let restored = try BackupCoder.decode(Data(contentsOf: latest))
        try BackupValidator.validate(restored)
        XCTAssertEqual(restored, document)

        // 時計を戻して書いた世代も最新として扱い、確認だけの回では重複させない
        let earlier = BackupDocument(memos: MemoBackup(myself: [:], people: [:]), people: [person],
                                     exportedAt: Date(timeIntervalSince1970: 0))
        let earlierDigest = try XCTUnwrap(AutomaticBackupFiles.save(earlier, in: folder, owner: owner,
                                                                    previousDigest: digest, previousDate: previousDate))
        XCTAssertNil(try AutomaticBackupFiles.save(earlier, in: folder, owner: owner,
                                                    previousDigest: earlierDigest, previousDate: earlier.exportedAt))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: directory.path).count, 7)

        // 最新分だけを消したときも、全世代を消したときも同じ内容を再保存する
        try manager.removeItem(at: latest)
        XCTAssertNotNil(try AutomaticBackupFiles.save(same, in: folder, owner: owner,
                                                      previousDigest: digest, previousDate: previousDate))
        let recreated = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains(owner.uuidString) }
        XCTAssertEqual(recreated.count, 5)
        let newest = try XCTUnwrap(recreated.max { $0.lastPathComponent < $1.lastPathComponent })
        let recovered = try BackupCoder.decode(Data(contentsOf: newest))
        XCTAssertEqual(recovered.memos, document.memos)
        XCTAssertEqual(recovered.people, document.people)
        for file in recreated { try manager.removeItem(at: file) }
        XCTAssertNotNil(try AutomaticBackupFiles.save(same, in: folder, owner: owner,
                                                      previousDigest: digest, previousDate: same.exportedAt))
        XCTAssertTrue(manager.fileExists(atPath: manual.path))
    }
}
