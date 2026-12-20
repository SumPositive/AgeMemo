// メモと名簿を1つのファイルへ書き出し、読み込んで元へ戻す

import SwiftUI

struct BackupSection: View {
    @Environment(MemoStore.self) private var memoStore
    @Environment(PersonStore.self) private var personStore

    @Environment(UsagePlanStore.self) private var plans
    @Environment(AutomaticBackup.self) private var backup

    @State private var exportedFile: BackupFile?
    @State private var isExporting = false
    @State private var isImporting = false
    // 読み込み中は次のファイル選択と書き出しを止める
    @State private var importURL: URL?
    /// 取り込む前に中身を確かめてから上書きする
    @State private var pendingImport: BackupDocument?
    @State private var lastError: BackupError?
    @State private var completionMessage: LocalizedStringKey?

    /// 操作名の下に説明を添え、矢印の向きでバックアップと読み込みを区別する
    private func backupAction(_ title: LocalizedStringKey, icon: String, note: LocalizedStringKey,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36, height: 36)
                    .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Color.nenrinInk)
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        @Bindable var backup = backup
        Section {
            // 手動の書き出し・復元はどのプランでも利用できる
            if plans.plan == .plus {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("iCloud Driveに自動バックアップ", isOn: $backup.enabled)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.nenrinInk)
                    Text("変更がある場合、アプリの使用中に24時間に1回まで、端末ごとに最新5世代を保存します。")
                    if backup.enabled {
                        Text("保存先はiCloud Driveの「和暦年齢メモ／Nenrin_Automatic_Backups」です。復元は「バックアップを読み込む」から行えます。")
                        if backup.isSaving {
                            ProgressView()
                        } else if backup.failed {
                            Text("自動保存できませんでした。iCloud Driveと端末のデータを確認してください。")
                                .foregroundStyle(.red)
                            Button("再試行") {
                                Task { await backup.saveIfNeeded(plans: plans, memos: memoStore, people: personStore) }
                            }
                            .buttonStyle(.borderless)
                        } else if let date = backup.lastSaved {
                            Text("前回の保存　\(date.formatted(date: .abbreviated, time: .shortened))")
                        }
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            // 名簿の読み込み失敗を孤立メモと誤認しない
            if !personStore.isProtectingUnreadableFile, memoStore.hasOrphanedMemos(for: personStore.people) {
                Text("名簿に該当する人がいないメモは、バックアップに含めず端末内に別途保管します")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            backupAction("バックアップする", icon: "square.and.arrow.up",
                         note: "すべてのメモと名簿を1つのファイルに保存します", action: export)
                .disabled(importURL != nil)
            backupAction("バックアップを読み込む", icon: "square.and.arrow.down",
                         note: "現在のメモと名簿はすべて置き換わります") {
                isImporting = true
            }
            .disabled(importURL != nil)
            if importURL != nil {
                ProgressView("バックアップを確認しています")
            }

            if let lastError {
                Text(lastError.message)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            if let completionMessage {
                Text(completionMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            // 説明は他の設定項目と同じく見出しの右に添える
            HStack(alignment: .center, spacing: 4) {
                Text("バックアップ")
                // ヘルプを開いても対象が分かるように見出しを引き継ぐ
                HelpSheetButton("""
                    【バックアップする】
                    メモと名簿を1つのファイルにまとめます。「ファイル」アプリで端末内やiCloud Driveなどの保存先を選びます。

                    【読み込む】
                    機種変更のときは、新しい端末で保存済みのファイルを選びます。件数を確認して「読み込む」を押すと、現在のメモと名簿はすべて置き換わります。今のデータも残したい場合は、読み込む前に別のファイルに書き出してください。
                    """, title: Text("バックアップ"))
            }
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportedFile,
            contentType: .json,
            defaultFilename: BackupCoder.fileName()
        ) { result in
            switch result {
            case .success:
                lastError = nil
                completionMessage = "バックアップを保存しました"
            case .failure(let error):
                // 利用者のキャンセルだけを通知対象から外す
                if !BackupFileOperation.isCancellation(error) {
                    lastError = .exportFailed
                }
            }
            exportedFile = nil
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.json]
        ) { result in
            handleImportResult(result)
        }
        // 画面を閉じたら処理を取り消し、確認後にだけ既存データを置き換える
        .task(id: importURL) {
            guard let url = importURL else { return }
            defer { if importURL == url { importURL = nil } }
            do {
                let document = try await BackupFileOperation.read(url)
                guard !Task.isCancelled else { return }
                pendingImport = document
            } catch {
                guard !Task.isCancelled else { return }
                lastError = error as? BackupError ?? .decodeFailed
            }
        }
        .alert("このバックアップを読み込みますか？", isPresented: importConfirmationBinding, presenting: pendingImport) { document in
            Button("読み込む", role: .destructive) {
                // 復元処理は画面の再描画から切り離して完了まで待つ
                Task { await apply(document) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: { document in
            let summary = document.summary
            // 型を固定し、翻訳カタログの数値書式と一致させる
            let memoCount = Int64(summary.memoCount)
            let personCount = Int64(summary.personCount)
            let format = String(localized: "メモ%lld件と名簿%lld件を読み込みます。いま入っているメモと名簿はすべて置き換わり、この操作は取り消せません。")
            Text(String.localizedStringWithFormat(format, memoCount, personCount))
        }
    }

    private var importConfirmationBinding: Binding<Bool> {
        Binding(
            get: { pendingImport != nil },
            set: { if !$0 { pendingImport = nil } }
        )
    }

    private func export() {
        completionMessage = nil
        // 読めずに保護しているデータは画面上が空なので、書き出すと
        // 空のバックアップで以前の書き出しを置き換えかねない
        guard !memoStore.isProtectingUnreadableFile, !personStore.isProtectingUnreadableFile else {
            lastError = .unreadableData
            return
        }
        // 編集直後でも取りこぼさないよう、書き出す前に保存を確定させる
        memoStore.flushPendingSave()
        do {
            let roster = personStore.snapshot()
            let document = BackupDocument(memos: try memoStore.backupSnapshot(for: roster), people: roster)
            // 孤立メモしかないときは空のファイルで既存のバックアップを置き換えない
            if roster.isEmpty, document.summary.memoCount == 0, memoStore.hasOrphanedMemos(for: roster) {
                lastError = .noExportableData
                return
            }
            exportedFile = BackupFile(data: try BackupCoder.encode(document))
            lastError = nil
            isExporting = true
        } catch {
            // 復元できないデータとファイルの作成失敗を区別する
            lastError = error as? BackupError ?? .encodeFailed
        }
    }

    private func handleImportResult(_ result: Result<URL, Error>) {
        completionMessage = nil
        guard case .success(let url) = result else {
            // 利用者のキャンセルだけを通知対象から外す
            if case .failure(let error) = result,
               !BackupFileOperation.isCancellation(error) {
                lastError = .importFailed
            }
            return
        }
        // 選択結果を画面に渡し、読み込みは画面のタスクで開始する
        lastError = nil
        importURL = url
    }

    private func apply(_ document: BackupDocument) async {
        do {
            try await BackupRestorer.apply(document, memoStore: memoStore, personStore: personStore)
            let summary = document.summary
            completionMessage = "メモ\(summary.memoCount)件と名簿\(summary.personCount)件を読み込みました"
            lastError = nil
        } catch {
            completionMessage = nil
            // 巻き戻しにも失敗した場合は伝えることが変わるので、
            // BackupRestorer が返したエラーをそのまま見せる
            lastError = error as? BackupError ?? .restoreFailed
        }
    }
}
