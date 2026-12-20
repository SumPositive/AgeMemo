// 持ち主ごとに、年ごとのメモをJSONへ自動保存する

import CryptoKit
import Foundation
import Observation

struct YearMemo: Codable, Equatable, Sendable {
    var text: String
    var updatedAt: Date
}

/// version 1。メモは自分のぶんしか無く、年をそのままキーにしていた
private struct LegacyMemoDocument: Codable {
    let version: Int
    var memos: [Int: YearMemo]
}

/// version 2。自分と名簿の各人を分けて持つ。人はUUIDの文字列で引く
private struct MemoDocument: Codable {
    let version: Int
    var myself: [Int: YearMemo]
    var people: [String: [Int: YearMemo]]
}

@MainActor
@Observable
final class MemoStore {
    private(set) var lastError: MemoStoreError?

    /// メモファイルを読めなかったときの理由。nil でないあいだは保護中で、
    /// 入力・削除・自動保存ではファイルへ書かない。
    /// 画面上は空のメモになるため、そのまま保存すると元のデータを
    /// 新しい内容だけで上書きしてしまう。解除は復元が完了したときだけ
    private var unreadableFileError: MemoStoreError?

    /// 読めなかったメモファイルを守るため、変更を止めているか
    var isProtectingUnreadableFile: Bool { unreadableFileError != nil }

    /// 持ち主ごとのメモ。空になった持ち主はキーごと捨てる
    private(set) var memos: [MemoOwner: [Int: YearMemo]] = [:]

    // 復元中は通常の書き込みを止め、両方のファイルが揃ってから画面に反映する
    private(set) var isRestoring = false
    private let fileURL: URL
    private var pendingSaveTask: Task<Void, Never>?
    private var hasUnsavedChanges = false

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        load()
    }

    func text(for year: Int, owner: MemoOwner) -> String? {
        memos[owner]?[year]?.text
    }

    /// 自動保存を待つ間も、空白だけのメモや年表の範囲外の年は件数に含めない
    func yearsWithMemos(for owner: MemoOwner) -> Set<Int> {
        guard let entries = memos[owner] else { return [] }
        return Set(entries.compactMap { year, memo in
            guard AppConfig.yearRange.contains(year),
                  !memo.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return year
        })
    }

    /// その持ち主がメモを1件でも持っているか。人を消すときの確認に使う
    func hasMemos(for owner: MemoOwner) -> Bool {
        !(memos[owner]?.isEmpty ?? true)
    }

    /// 旧版の長いメモは400文字まで編集でき、それを超える既存の本文も保持する
    static func editingLimit(for text: String) -> Int {
        let count = text.count
        return AppConfig.maximumMemoLength < count ? max(400, count) : AppConfig.maximumMemoLength
    }

    func update(year: Int, text: String, owner: MemoOwner, editingLimit: Int? = nil) {
        guard !isRestoring else { return }
        // 保護中は画面上にも反映しない。保存されないメモが残っているように見せないため
        if let unreadableFileError {
            lastError = unreadableFileError
            return
        }
        var ownerMemos = memos[owner] ?? [:]
        // 自動保存で一時的に短くなっても、編集開始時の上限を優先する
        let limit = editingLimit ?? Self.editingLimit(for: ownerMemos[year]?.text ?? "")
        // 画面以外からの更新でも上限超過時は本文と更新日時を変えない
        guard text.count <= limit else { return }
        if text.isEmpty {
            ownerMemos.removeValue(forKey: year)
        } else {
            ownerMemos[year] = YearMemo(text: text, updatedAt: .now)
        }
        setMemos(ownerMemos, for: owner)
        hasUnsavedChanges = true
        scheduleSave()
    }

    /// 名簿から人を消したときに、その人のメモも道連れにする
    @discardableResult
    func removeAll(for owner: MemoOwner) -> Bool {
        guard memos[owner] != nil else { return true }
        var replacement = memos
        replacement.removeValue(forKey: owner)
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        do {
            // 削除は保存成功後に画面へ反映し、失敗時の内容を失わない
            try write(replacement)
            memos = replacement
            hasUnsavedChanges = false
            lastError = nil
            return true
        } catch {
            lastError = unreadableFileError ?? .saveFailed
            if hasUnsavedChanges {
                scheduleSave()
            }
            return false
        }
    }

    /// 書き出し用に、保存しているものと同じ形を渡す。
    ///
    /// ここも正規化を通すので `replaceAll(with: snapshot())` は
    /// 元の状態へ戻す操作になる。名簿の削除時にも同じ形式を使う
    func snapshot() -> MemoBackup {
        Self.snapshot(of: memos)
    }

    nonisolated static func snapshot(of memos: [MemoOwner: [Int: YearMemo]]) -> MemoBackup {
        let source = Self.normalized(memos)
        var people: [String: [Int: YearMemo]] = [:]
        for (owner, ownerMemos) in source {
            guard case .person(let id) = owner else { continue }
            people[id.uuidString] = ownerMemos
        }
        return MemoBackup(myself: source[.myself] ?? [:], people: people)
    }

    /// 名簿にない持ち主のメモは端末に別途残し、書き出すコピーだけから除く
    func backupSnapshot(for people: [Person]) throws -> MemoBackup {
        try Self.archiveOrphans(in: snapshot(), for: people, fileURL: fileURL)
    }

    // 復元時にも同じ退避処理をバックグラウンドで使う
    nonisolated static func archiveOrphans(in backup: MemoBackup, for people: [Person], fileURL: URL) throws -> MemoBackup {
        var copy = backup
        let ids = Set(people.map { $0.id.uuidString })
        let orphans = copy.people.filter { !ids.contains($0.key) }
        guard !orphans.isEmpty else { return copy }

        // 持ち主のID・年・本文・更新日時を保ち、同じ内容の退避ファイルを増やさない
        let archive = MemoDocument(version: 2, myself: [:], people: orphans)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(archive)
        let name = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let folder = fileURL.deletingLastPathComponent().appendingPathComponent("OrphanedMemos", isDirectory: true)
        let destination = folder.appendingPathComponent(name + ".json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if (try? Data(contentsOf: destination)) != data {
            try data.write(to: destination, options: .atomic)
        }
        for id in orphans.keys { copy.people.removeValue(forKey: id) }
        return copy
    }

    /// 退避対象があるときは設定画面で書き出し範囲を知らせる
    func hasOrphanedMemos(for people: [Person]) -> Bool {
        let ids = Set(people.map(\.id))
        return memos.keys.contains { owner in
            guard case .person(let id) = owner else { return false }
            return !ids.contains(id)
        }
    }

    /// 不正なIDや表記違いの重複を見つけた場合は、一部だけ読み込まず原本を守る
    nonisolated static func decodedMemos(_ backup: MemoBackup) throws -> [MemoOwner: [Int: YearMemo]] {
        var result: [MemoOwner: [Int: YearMemo]] = [.myself: backup.myself]
        for (identifier, entries) in backup.people {
            guard let id = UUID(uuidString: identifier), result[.person(id)] == nil else {
                throw BackupError.decodeFailed
            }
            result[.person(id)] = entries
        }
        return result
    }

    /// 保存待ちのメモは復元失敗時だけ再度保存する
    func beginRestore() -> URL {
        isRestoring = true
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        return fileURL
    }

    func finishRestore(_ replacement: [MemoOwner: [Int: YearMemo]]?) {
        isRestoring = false
        guard let replacement else {
            if hasUnsavedChanges { scheduleSave() }
            return
        }
        memos = replacement
        hasUnsavedChanges = false
        unreadableFileError = nil
        lastError = nil
    }

    /// 通常の置き換えでは読み込み保護を解除しない
    func replaceAll(with backup: MemoBackup) throws {
        guard !isRestoring else { throw MemoStoreError.saveFailed }
        let replacement = Self.normalized(try Self.decodedMemos(backup))

        // 保存できたときだけ差し替えるので、待機中の保存は先に止める
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        do {
            try write(replacement)
            memos = replacement
            hasUnsavedChanges = false
            lastError = nil
        } catch {
            lastError = unreadableFileError ?? .saveFailed
            // メモリ上の内容は差し替えていないが、待機中だった保存を
            // 止めたままにすると未保存の変更が二度と書き出されない。
            // 書き出しが必要なら改めて予約しておく
            if hasUnsavedChanges {
                scheduleSave()
            }
            throw MemoStoreError.saveFailed
        }
    }

    func flushPendingSave() {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        saveIfNeeded()
    }

    /// 空になった持ち主を残すと、書き出すたびに空の辞書が増えていく
    private func setMemos(_ ownerMemos: [Int: YearMemo], for owner: MemoOwner) {
        if ownerMemos.isEmpty {
            memos.removeValue(forKey: owner)
        } else {
            memos[owner] = ownerMemos
        }
    }

    /// 各メモの前後の空白と改行を取り除き、空になったものは削除する
    private func trimAll() {
        let normalized = Self.normalized(memos)
        guard normalized != memos else { return }
        memos = normalized
        hasUnsavedChanges = true
    }

    /// 保存する形へそろえる。前後の空白を落とし、空になったメモと
    /// 空になった持ち主を取り除く。
    ///
    /// 保存前の整形（trimAll）と読み込み（replaceAll）の両方がこれを通る。
    /// 片方だけ通すと、読み込んだメモに空白が残って `hasMemos(for:)` の
    /// 判定や一覧の表示が保存経路と食い違う。
    /// `snapshot()` が返す形もこの形なので、`replaceAll(snapshot())` は
    /// 元に戻す操作として使える
    nonisolated static func normalized(
        _ source: [MemoOwner: [Int: YearMemo]]
    ) -> [MemoOwner: [Int: YearMemo]] {
        var result: [MemoOwner: [Int: YearMemo]] = [:]
        for (owner, ownerMemos) in source {
            var trimmedMemos: [Int: YearMemo] = [:]
            for (year, memo) in ownerMemos {
                // 文字数制限は入力時だけ適用し、移行・復元・書き出しで本文を切らない
                let normalizedText = memo.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !normalizedText.isEmpty else { continue }
                trimmedMemos[year] = normalizedText == memo.text
                    ? memo
                    : YearMemo(text: normalizedText, updatedAt: memo.updatedAt)
            }
            guard !trimmedMemos.isEmpty else { continue }
            result[owner] = trimmedMemos
        }
        return result
    }

    private func scheduleSave() {
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: AppConfig.memoSaveDelayNanoseconds)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.pendingSaveTask = nil
            self?.saveIfNeeded()
        }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601

            // version を先に読み、各形式を現在の持ち主別データへ変換する
            let version = try decoder.decode(DocumentVersion.self, from: data).version
            var loaded: [MemoOwner: [Int: YearMemo]] = [:]
            var needsRewrite = false
            switch version {
            case 1:
                let legacy = try decoder.decode(LegacyMemoDocument.self, from: data)
                loaded[.myself] = legacy.memos
                needsRewrite = true
            case 2:
                let document = try decoder.decode(MemoDocument.self, from: data)
                // 変換できない持ち主があれば読み込み保護に移り、元ファイルは書き直さない
                loaded = try Self.decodedMemos(MemoBackup(myself: document.myself, people: document.people))
            default:
                // 新しい版のアプリで保存したメモなど。上書きしないよう保護する
                lastError = .unsupportedFormat
                unreadableFileError = .unsupportedFormat
                return
            }

            let normalized = Self.normalized(loaded)
            memos = normalized
            // 全件を読み込めた場合に限り旧形式や前後の空白を整える
            if needsRewrite || normalized != loaded {
                do {
                    try write(normalized)
                } catch {
                    lastError = .saveFailed
                }
            }
        } catch {
            // 壊れたファイルや読めないファイル。上書きしないよう保護する
            lastError = .loadFailed
            unreadableFileError = .loadFailed
        }
    }

    private func saveIfNeeded() {
        guard !isRestoring, hasUnsavedChanges else { return }
        // 入力中のtrimは打鍵の邪魔になるため、書き出す直前に整形する
        trimAll()
        do {
            try write(memos)
            hasUnsavedChanges = false
            lastError = nil
        } catch {
            lastError = unreadableFileError ?? .saveFailed
        }
    }

    /// 指定された内容を端末へ原子的に保存する。
    /// 通常の保存と復元の書き込みが重ならないようにする
    private func write(_ source: [MemoOwner: [Int: YearMemo]]) throws {
        guard !isRestoring else { throw MemoStoreError.saveFailed }
        if let unreadableFileError { throw unreadableFileError }
        try Self.persist(source, to: fileURL)
    }

    nonisolated static func persist(_ source: [MemoOwner: [Int: YearMemo]], to fileURL: URL) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(document(from: source))
        try data.write(to: fileURL, options: .atomic)
    }

    /// 保存用の持ち主別辞書をJSON形式へ組み立てる
    nonisolated private static func document(from source: [MemoOwner: [Int: YearMemo]]) -> MemoDocument {
        var people: [String: [Int: YearMemo]] = [:]
        for (owner, ownerMemos) in source {
            guard case .person(let id) = owner else { continue }
            people[id.uuidString] = ownerMemos
        }
        return MemoDocument(version: 2, myself: source[.myself] ?? [:], people: people)
    }

    private static func defaultFileURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("AgeMemo", isDirectory: true)
            .appendingPathComponent("memos.json", isDirectory: false)
    }
}

/// 形が変わっても version だけは読めるようにする
private struct DocumentVersion: Codable {
    let version: Int
}
