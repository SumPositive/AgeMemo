// プレミアムで利用者が有効にしたときだけ、手動復元と同じJSONをiCloud Driveに保存する

import CryptoKit
import Foundation
import Observation

@MainActor
@Observable
final class AutomaticBackup {
    private let defaults: UserDefaults
    private let owner: UUID
    private(set) var lastSaved: Date?
    private(set) var isSaving = false
    private(set) var failed = false
    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "cloudBackup.enabled")
            failed = false
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: "cloudBackup.enabled")
        lastSaved = defaults.object(forKey: "cloudBackup.date") as? Date
        owner = defaults.string(forKey: "cloudBackup.owner").flatMap(UUID.init(uuidString:)) ?? UUID()
        defaults.set(owner.uuidString, forKey: "cloudBackup.owner")
    }

    // 起動時と利用中に確認し、保存できなかった場合も再試行する
    func run(plans: UsagePlanStore, memos: MemoStore, people: PersonStore) async {
        while !Task.isCancelled, enabled, plans.plan == .plus {
            await saveIfNeeded(plans: plans, memos: memos, people: people)
            do { try await Task.sleep(for: .seconds(300)) } catch { return }
        }
    }

    func saveIfNeeded(plans: UsagePlanStore, memos: MemoStore, people: PersonStore) async {
        // 撮影用の架空データを利用者のiCloudに書き込まない
        #if DEBUG
        guard !SnapshotSetup.isActive else { return }
        #endif
        guard enabled, plans.plan == .plus, !isSaving else { return }
        let now = Date.now
        if let lastSaved, lastSaved <= now, now < lastSaved.addingTimeInterval(86400) { return }
        // 復元前の空データや読み込みに失敗したデータで世代を進めない
        guard !people.isProtectingUnreadableFile, !memos.isProtectingUnreadableFile else {
            failed = true
            return
        }
        let document = BackupDocument(memos: memos.snapshot(), people: people.snapshot(), exportedAt: now)
        guard !document.people.isEmpty || 0 < document.summary.memoCount else { return }
        isSaving = true
        defer { isSaving = false }
        let previous = defaults.data(forKey: "cloudBackup.digest")
        let source = owner
        do {
            let digest = try await Task.detached(priority: .utility) {
                try BackupValidator.validate(document)
                guard let folder = FileManager.default.url(forUbiquityContainerIdentifier: "iCloud.com.azukid.agememo")?
                    .appendingPathComponent("Documents", isDirectory: true) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                return try AutomaticBackupFiles.save(document, in: folder, owner: source, previousDigest: previous)
            }.value
            if let digest {
                lastSaved = now
                defaults.set(now, forKey: "cloudBackup.date")
                defaults.set(digest, forKey: "cloudBackup.digest")
            }
            failed = false
        } catch {
            failed = enabled
        }
    }
}

enum AutomaticBackupFiles {
    static let directoryName = "Nenrin_Automatic_Backups"

    // 書き出し日時を除いて比較し、変更のない日は同じ世代を使う
    static func save(_ backup: BackupDocument, in folder: URL, owner: UUID,
                     previousDigest: Data?) throws -> Data? {
        let content = BackupDocument(memos: backup.memos, people: backup.people, exportedAt: .distantPast)
        let digest = Data(SHA256.hash(data: try BackupCoder.encode(content)))
        var coordinationError: NSError?
        var fileError: Error?
        var wroteBackup = false
        let manager = FileManager.default
        NSFileCoordinator().coordinate(writingItemAt: folder, options: [], error: &coordinationError) { base in
            do {
                // 保存先の中に自動保存専用のフォルダを作る
                let directory = base.appendingPathComponent(directoryName, isDirectory: true)
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
                guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                let generations = try backups(in: directory, owner: owner, manager: manager)
                if digest != previousDigest || generations.isEmpty {
                    let filename = backupName(date: backup.exportedAt, owner: owner)
                    let url = directory.appendingPathComponent(filename)
                    try BackupCoder.encode(backup).write(to: url, options: .atomic)
                    wroteBackup = true
                }
                // 書き出しが失敗した場合は、既存の世代をそのまま残す
                try? prune(in: directory, owner: owner, keeping: 5, manager: manager)
            } catch {
                fileError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let fileError { throw fileError }
        return wroteBackup ? digest : nil
    }

    private static func nameParts(of url: URL) -> (date: String, owner: UUID)? {
        let name = url.deletingPathExtension().lastPathComponent.split(separator: "_")
        guard url.pathExtension == "json", name.count == 6, name[0] == "Nenrin", name[1] == "Auto",
              let owner = UUID(uuidString: String(name[4])), UUID(uuidString: String(name[5])) != nil else { return nil }
        return ("\(name[2])_\(name[3])", owner)
    }

    private static func backupName(date: Date, owner: UUID) -> String {
        "Nenrin_Auto_\(nameDateFormatter().string(from: date))_\(owner.uuidString)_\(UUID().uuidString).json"
    }

    private static func nameDateFormatter() -> DateFormatter {
        // 端末の言語や時差設定が変わっても、ファイル名の順で保存日時を比較する
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd_HHmmssSSS'Z'"
        return formatter
    }

    private static let itemKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .isUbiquitousItemKey, .ubiquitousItemIsUploadedKey
    ]

    private static func backups(in folder: URL, owner: UUID, manager: FileManager) throws -> [URL] {
        let keys = itemKeys
        let entries = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        return try entries.filter { url in
            // 手動ファイルや別端末のバックアップは整理の対象に含めない
            guard nameParts(of: url)?.owner == owner else { return false }
            let values = try url.resourceValues(forKeys: keys)
            return values.isRegularFile == true && values.isSymbolicLink != true
        }.sorted { $1.lastPathComponent < $0.lastPathComponent }
    }

    private static func prune(in folder: URL, owner: UUID, keeping count: Int, manager: FileManager) throws {
        let generations = try backups(in: folder, owner: owner, manager: manager)
        guard count < generations.count else { return }
        // iCloudへの送信待ちがあれば、以前の世代を残して次回に整理する
        for url in generations.prefix(count) {
            let values = try url.resourceValues(forKeys: itemKeys)
            if values.isUbiquitousItem == true, values.ubiquitousItemIsUploaded != true { return }
        }
        for url in generations.dropFirst(count) { try manager.removeItem(at: url) }
    }
}
