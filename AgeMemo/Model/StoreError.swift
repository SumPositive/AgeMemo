// 保存・読み込みの失敗を表す。文言は表示側で組み立てる

import SwiftUI

/// メモの保存・読み込みで起きた問題
enum MemoStoreError: Error, Sendable, Hashable {
    case unsupportedFormat
    case loadFailed
    case saveFailed

    /// 利用者に見せる説明。操作の案内にあたるため訳す
    var message: LocalizedStringKey {
        switch self {
        // 復元の案内は設定画面のボタン名に合わせる
        case .unsupportedFormat: "未対応のメモ形式です。元のデータを守るため、メモは変更できません。設定の「バックアップを読み込む」で復元できます"
        case .loadFailed: "メモを読み込めませんでした。元のデータを守るため、メモは変更できません。設定の「バックアップを読み込む」で復元できます"
        case .saveFailed: "メモを保存できませんでした"
        }
    }
}

/// 名簿の保存・読み込みで起きた問題
enum PersonStoreError: Error, Sendable, Hashable {
    case unsupportedFormat
    case loadFailed
    case saveFailed

    var message: LocalizedStringKey {
        switch self {
        case .unsupportedFormat: "未対応の名簿データ形式です。元のデータを守るため、名簿は変更できません。設定の「バックアップを読み込む」で復元できます"
        case .loadFailed: "名簿を読み込めませんでした。元のデータを守るため、名簿は変更できません。設定の「バックアップを読み込む」で復元できます"
        case .saveFailed: "名簿を保存できませんでした"
        }
    }
}

/// 名簿とその人のメモをまとめて削除するときの問題
enum PersonDeletionError: Error, Sendable, Hashable {
    case deleteFailed
    case rollbackFailed
    /// メモファイルを読めずに保護しているため、その人のメモを消せない
    case memosProtected

    var message: LocalizedStringKey {
        switch self {
        case .deleteFailed: "削除できませんでした。端末の空き容量を確認してください"
        case .memosProtected: "メモを読み込めなかったため、元のデータを守るために削除を止めています。設定の「バックアップを読み込む」で復元できます"
        case .rollbackFailed: "削除に失敗し、元の内容へも戻せませんでした。書き出したファイルから読み込み直してください"
        }
    }
}

/// 読めなかった保存ファイルを、復元で上書きする前に別名で残す
enum UnreadableStoreFile {
    /// `people.json` → `people.unreadable-20261203-111500.json` のように同じフォルダへ移す。
    /// ファイルが無ければ何もしない
    static func setAside(_ url: URL, now: Date = .now, keepOriginal: Bool = false) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let directory = url.deletingLastPathComponent()
        var destination = directory.appendingPathComponent("\(base).unreadable-\(formatter.string(from: now)).\(ext)")
        // 同じ秒に二度退避しても前のものを消さない
        var suffix = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent("\(base).unreadable-\(formatter.string(from: now))-\(suffix).\(ext)")
            suffix += 1
        }
        // 復元では書き込みが成功するまで元の場所にも残す
        if keepOriginal {
            try FileManager.default.copyItem(at: url, to: destination)
        } else {
            try FileManager.default.moveItem(at: url, to: destination)
        }
    }
}
