// プレミアムで利用者が有効にしたときだけ、手動復元と同じJSONをiCloud Driveに保存する

import CryptoKit
import Foundation
import Observation
import UIKit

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
        owner = Self.deviceOwner(defaults: defaults)
    }

    /// 世代を整理する範囲を端末ごとに分けるための識別子。
    /// UserDefaults は端末の復元や移行で新しい端末へ引き継がれ、2台が同じ持ち主として
    /// 互いの世代を消し合うため、端末ごとに変わる identifierForVendor を使う。
    /// 取得できないとき（端末の再起動直後など）だけ、保存しておいた値で代用する
    private static func deviceOwner(defaults: UserDefaults) -> UUID {
        if let vendor = UIDevice.current.identifierForVendor { return vendor }
        let stored = defaults.string(forKey: "cloudBackup.owner").flatMap(UUID.init(uuidString:)) ?? UUID()
        defaults.set(stored.uuidString, forKey: "cloudBackup.owner")
        return stored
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
        // 要約はこの端末の識別子で保存したときのものだけを信用する。
        // 端末の移行で引き継いだ要約や、識別子を替える前の要約では、
        // この端末の世代がまだ無くても書き込みを省いてしまう
        let skipsUnchanged = defaults.string(forKey: "cloudBackup.digestOwner") == source.uuidString
        do {
            let digest = try await Task.detached(priority: .utility) { () throws -> Data? in
                // 内容が前回の保存と同じなら、iCloud のフォルダには触れずに終える。
                // 最後の保存から24時間を過ぎると5分ごとに呼ばれるため、
                // 変更のない間はコンテナの解決やフォルダの一覧取得を繰り返さない
                if skipsUnchanged, try AutomaticBackupFiles.digest(of: document) == previous { return nil }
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
                defaults.set(source.uuidString, forKey: "cloudBackup.digestOwner")
            } else if previous != nil {
                // この端末の世代に前回と同じ内容があると確かめられた
                defaults.set(source.uuidString, forKey: "cloudBackup.digestOwner")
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
    /// 書き出し日時を除いた内容の要約。内容が同じかどうかの比較に使う
    static func digest(of backup: BackupDocument) throws -> Data {
        let content = BackupDocument(memos: backup.memos, people: backup.people, exportedAt: .distantPast)
        return Data(SHA256.hash(data: try BackupCoder.encode(content)))
    }

    static func save(_ backup: BackupDocument, in folder: URL, owner: UUID,
                     previousDigest: Data?) throws -> Data? {
        let digest = try Self.digest(of: backup)
        var coordinationError: NSError?
        var fileError: Error?
        var written: URL?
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
                    written = url
                }
                // 書き出しが失敗した場合は、既存の世代をそのまま残す
                try? prune(in: directory, owner: owner, keeping: 5, justWritten: written, manager: manager)
            } catch {
                fileError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let fileError { throw fileError }
        return written != nil ? digest : nil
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

    private static func prune(in folder: URL, owner: UUID, keeping count: Int, justWritten: URL?,
                              manager: FileManager) throws {
        let generations = try backups(in: folder, owner: owner, manager: manager)
        guard count < generations.count else { return }
        // iCloudへの送信待ちがあれば、以前の世代を残して次回に整理する。
        // 書いた直後の世代はまだ送信されていないのが普通なので、待つ対象から外す
        // （外さないと、毎日書き込む使い方では整理が一度も行われない）
        for url in generations.prefix(count) where url.lastPathComponent != justWritten?.lastPathComponent {
            let values = try url.resourceValues(forKeys: itemKeys)
            if values.isUbiquitousItem == true, values.ubiquitousItemIsUploaded != true { return }
        }
        for url in generations.dropFirst(count) { try manager.removeItem(at: url) }
    }
}
