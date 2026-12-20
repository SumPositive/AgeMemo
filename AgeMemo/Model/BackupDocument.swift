// メモと名簿を1つのJSONへまとめて書き出し、読み込む

import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// メモの持ち主別の中身。保存ファイルと同じ形にしておき、
/// 取り込み後にそのまま MemoStore へ渡せるようにする
struct MemoBackup: Codable, Equatable, Sendable {
    var myself: [Int: YearMemo]
    var people: [String: [Int: YearMemo]]
}

/// 書き出すファイルの中身
struct BackupDocument: Codable, Equatable, Sendable {
    /// このファイル自体の形式。将来の変更に備えて持つ
    let version: Int
    /// 書き出した日時。取り込み前の確認に見せる
    let exportedAt: Date
    /// 書き出したアプリのバージョン。問い合わせの手掛かりにする
    let appVersion: String
    var memos: MemoBackup
    var people: [Person]

    /// 2 から名簿の生年月日を "2000-01-01" の年月日で持つ（1 は日時だった。読み込みは両方できる）
    static let currentVersion = 2

    init(
        memos: MemoBackup,
        people: [Person],
        exportedAt: Date = .now,
        version: Int = Self.currentVersion
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.appVersion = Bundle.main
            .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        self.memos = memos
        self.people = people
    }

    /// 取り込んだ内容の規模。上書き前の確認に見せる
    var summary: (memoCount: Int, personCount: Int) {
        let memoCount = memos.myself.count + memos.people.values.reduce(0) { $0 + $1.count }
        return (memoCount, people.count)
    }
}

/// 読み込み前にバックアップ全体の対応形式と参照関係を確かめる
enum BackupValidator {
    static func validate(_ document: BackupDocument) throws {
        guard (1...BackupDocument.currentVersion).contains(document.version) else {
            throw BackupError.unsupportedVersion
        }

        let personIDs = document.people.map(\.id)
        guard Set(personIDs).count == personIDs.count else { throw BackupError.decodeFailed }
        guard document.people.allSatisfy({ person in
            let name = person.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return !name.isEmpty && AppConfig.yearRange.contains(person.birthYear)
        }) else {
            throw BackupError.decodeFailed
        }

        let validPersonIDs = Set(personIDs)
        // 大文字・小文字だけが違う同じUUIDを別の持ち主として取り込まない
        var owners = Set<UUID>()
        for (identifier, memos) in document.memos.people {
            guard let id = UUID(uuidString: identifier), validPersonIDs.contains(id), owners.insert(id).inserted else {
                throw BackupError.decodeFailed
            }
            guard memos.keys.allSatisfy(AppConfig.yearRange.contains) else {
                throw BackupError.decodeFailed
            }
        }
        guard document.memos.myself.keys.allSatisfy(AppConfig.yearRange.contains) else {
            throw BackupError.decodeFailed
        }
    }
}

/// 書き出し・取り込みで起きた問題
enum BackupError: Error, Sendable, Hashable {
    // 退避後に書き出せる内容が残らなかった場合
    case noExportableData
    // 書き出し候補に不整合が残っている場合は保存を止める
    case inconsistentData
    case encodeFailed
    case exportFailed
    case importFailed
    case decodeFailed
    case unsupportedVersion
    case restoreFailed
    /// 復元に失敗したうえ、元の内容へも戻せなかった。
    /// 端末には取り込み途中の内容が残っている
    case rollbackFailed
    /// メモか名簿を読めずに保護している。書き出すと空の内容になるので止める
    case unreadableData

    /// 利用者に見せる説明
    var message: LocalizedStringKey {
        switch self {
        // 復元の案内は設定画面のボタン名に合わせる
        case .noExportableData: "メモを端末内に退避しました。バックアップに含められるメモと名簿はありません"
        case .inconsistentData: "メモと名簿の整合性を確認できないため、バックアップを作成できません。端末のデータは変更されていません"
        case .encodeFailed: "書き出せませんでした"
        case .exportFailed: "ファイルへ書き出せませんでした"
        case .importFailed: "ファイルを選択できませんでした"
        case .decodeFailed: "このファイルは読み込めませんでした。書き出したファイルを選んでください"
        case .unsupportedVersion: "このバックアップ形式には対応していません"
        case .restoreFailed: "メモと名簿を復元できませんでした。データを確認してください"
        case .unreadableData: "読み込めなかったデータがあるため書き出せません。設定の「バックアップを読み込む」で復元してください"
        case .rollbackFailed: "復元に失敗し、元の内容へも戻せませんでした。端末の空き容量を確かめて、書き出したファイルから読み込み直してください"
        }
    }
}

/// ファイルの読み込みと検証を画面の更新から切り離す
enum BackupFileOperation {
    // ファイルへのアクセス権は読み込みの間だけ保持する
    @concurrent
    static func read(_ url: URL) async throws -> BackupDocument {
        try Task.checkCancellation()
        let needsAccess = url.startAccessingSecurityScopedResource()
        defer { if needsAccess { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw BackupError.importFailed
        }
        try Task.checkCancellation()
        let document = try BackupCoder.decode(data)
        try Task.checkCancellation()
        try BackupValidator.validate(document)
        return document
    }

    static func isCancellation(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError
    }
}

/// 2つの保存先をまとめて置き換え、途中で失敗したら元へ戻す
@MainActor
enum BackupRestorer {
    static func apply(
        _ document: BackupDocument,
        memoStore: MemoStore,
        personStore: PersonStore
    ) async throws {
        guard !memoStore.isRestoring, !personStore.isRestoring else { throw BackupError.restoreFailed }
        // 画面の状態はメインで確保し、重い処理には変更されない値だけを渡す
        let memoURL = memoStore.beginRestore()
        let personURL = personStore.beginRestore()
        let previousMemos = memoStore.memos
        let previousPeople = personStore.people
        let protectMemos = memoStore.isProtectingUnreadableFile
        let protectPeople = personStore.isProtectingUnreadableFile
        do {
            // 確定後は画面が閉じても書き込みと巻き戻しを最後まで実行する
            let (memos, people) = try await Task.detached(priority: .userInitiated) {
                try BackupValidator.validate(document)
                let memos = MemoStore.normalized(try MemoStore.decodedMemos(document.memos))
                let people = PersonStore.normalized(document.people)
                if !protectMemos && !protectPeople {
                    _ = try MemoStore.archiveOrphans(in: MemoStore.snapshot(of: previousMemos),
                                                     for: previousPeople, fileURL: memoURL)
                }
                // 読めなかった原本は、どちらの書き込みも始める前に別名で保護する
                if protectMemos { try UnreadableStoreFile.setAside(memoURL, keepOriginal: true) }
                if protectPeople { try UnreadableStoreFile.setAside(personURL, keepOriginal: true) }
                let manager = FileManager.default
                let original = manager.fileExists(atPath: memoURL.path) ? try Data(contentsOf: memoURL) : nil
                try MemoStore.persist(memos, to: memoURL)
                do {
                    try PersonStore.persist(people, to: personURL)
                } catch {
                    // 読めなかった原本を含め、書き込む前のファイルをそのまま戻す
                    do {
                        if let original {
                            try original.write(to: memoURL, options: .atomic)
                        } else {
                            try manager.removeItem(at: memoURL)
                        }
                    } catch {
                        throw BackupError.rollbackFailed
                    }
                    throw BackupError.restoreFailed
                }
                return (memos, people)
            }.value
            memoStore.finishRestore(memos)
            personStore.finishRestore(people)
        } catch {
            memoStore.finishRestore(nil)
            personStore.finishRestore(nil)
            throw error as? BackupError ?? .restoreFailed
        }
    }
}

/// 名簿とその人のメモを一体として削除する
@MainActor
enum PersonDeletionCoordinator {
    static func delete(
        id: UUID,
        memoStore: MemoStore,
        personStore: PersonStore
    ) throws {
        // メモを読めずに保護しているときは、その人のメモを消すと
        // メモファイル全体を上書きしてしまうので止める
        guard !memoStore.isProtectingUnreadableFile else {
            throw PersonDeletionError.memosProtected
        }
        let previousMemos = memoStore.snapshot()
        let previousPeople = personStore.snapshot()
        var remainingMemos = previousMemos
        remainingMemos.people.removeValue(forKey: id.uuidString)
        let remainingPeople = previousPeople.filter { $0.id != id }

        // 先に名簿を消す。途中終了時にメモを失うより、孤立メモが残る方が安全
        do {
            try personStore.replaceAll(with: remainingPeople)
        } catch {
            throw PersonDeletionError.deleteFailed
        }

        do {
            try memoStore.replaceAll(with: remainingMemos)
        } catch {
            do {
                try personStore.replaceAll(with: previousPeople)
            } catch {
                throw PersonDeletionError.rollbackFailed
            }
            throw PersonDeletionError.deleteFailed
        }
    }
}

enum BackupCoder {
    static func encode(_ document: BackupDocument) throws -> Data {
        // 手動・自動ともに、取り込みと同じ検証を通ったデータだけを書き出す
        do {
            try BackupValidator.validate(document)
        } catch {
            throw BackupError.inconsistentData
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    static func decode(_ data: Data) throws -> BackupDocument {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BackupDocument.self, from: data)
    }

    /// 書き出すファイル名。同じ日に複数回書き出しても分かるよう時刻まで入れる
    static func fileName(for date: Date = .now) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // バックアップ名の年は端末の暦に関係なく西暦にする
        formatter.calendar = AppConfig.gregorianCalendar
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "Nenrin-\(formatter.string(from: date)).json"
    }
}

/// fileExporter へ渡すための入れ物
struct BackupFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
