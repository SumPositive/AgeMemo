// メモと名簿を1つのファイルへ書き出し、読み込んで元へ戻す

import SwiftUI

struct BackupSection: View {
    @Environment(MemoStore.self) private var memoStore
    @Environment(PersonStore.self) private var personStore

    @State private var exportedFile: BackupFile?
    @State private var isExporting = false
    @State private var isImporting = false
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
        Section {
            backupAction("バックアップする", icon: "square.and.arrow.up",
                         note: "すべてのメモと名簿を1つのファイルに保存します", action: export)
            backupAction("バックアップを読み込む", icon: "square.and.arrow.down",
                         note: "現在のメモと名簿はすべて置き換わります") {
                isImporting = true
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
                BeginnerHelpBanner("""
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
        .alert("このバックアップを読み込みますか？", isPresented: importConfirmationBinding, presenting: pendingImport) { document in
            Button("読み込む", role: .destructive) {
                apply(document)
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
        let document = BackupDocument(
            memos: memoStore.snapshot(),
            people: personStore.snapshot()
        )
        do {
            exportedFile = BackupFile(data: try BackupCoder.encode(document))
            lastError = nil
            isExporting = true
        } catch {
            lastError = .encodeFailed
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
        // 「ファイル」アプリ側のファイルは、読む間だけ許可をもらう
        let needsAccess = url.startAccessingSecurityScopedResource()
        defer { if needsAccess { url.stopAccessingSecurityScopedResource() } }

        do {
            let document = try BackupCoder.decode(try Data(contentsOf: url))
            try BackupValidator.validate(document)
            lastError = nil
            pendingImport = document
        } catch let error as BackupError {
            lastError = error
        } catch {
            lastError = .decodeFailed
        }
    }

    private func apply(_ document: BackupDocument) {
        do {
            try BackupRestorer.apply(document, memoStore: memoStore, personStore: personStore)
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
