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
        _ = try AutomaticBackupFiles.save(document, in: folder, owner: UUID(), previousDigest: nil)
        let manual = directory.appendingPathComponent("手動.json")
        try BackupCoder.encode(document).write(to: manual)
        var digest: Data?
        for index in 1...6 {
            let time = Date(timeIntervalSince1970: Double(index * 86400))
            let memo = YearMemo(text: String(index), updatedAt: time)
            document = BackupDocument(memos: MemoBackup(myself: [2026: memo], people: [:]),
                                      people: [person], exportedAt: time)
            digest = try AutomaticBackupFiles.save(document, in: folder, owner: owner, previousDigest: digest)
            XCTAssertNotNil(digest)
        }
        // 書き出し日時が変わっても、本文が同じなら追加しない
        let same = BackupDocument(memos: document.memos, people: document.people)
        XCTAssertNil(try AutomaticBackupFiles.save(same, in: folder, owner: owner, previousDigest: digest))
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 7)
        XCTAssertTrue(manager.fileExists(atPath: manual.path))
        let own = files.filter { $0.lastPathComponent.contains(owner.uuidString) }
        XCTAssertEqual(own.count, 5)
        let latest = try XCTUnwrap(own.max { $0.lastPathComponent < $1.lastPathComponent })
        let restored = try BackupCoder.decode(Data(contentsOf: latest))
        try BackupValidator.validate(restored)
        XCTAssertEqual(restored, document)
    }
}
