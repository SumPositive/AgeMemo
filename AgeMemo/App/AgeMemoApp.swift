// アプリの依存関係と表示設定を組み立てる

import SwiftUI

#if canImport(GoogleMobileAds)
import GoogleMobileAds
#endif

@main
struct AgeMemoApp: App {
    // 購入状態と自動保存はすべてのウインドウで共有する
    @Environment(\.scenePhase) private var phase
    @State private var plans = UsagePlanStore()
    @State private var backup = AutomaticBackup()
    @State private var settings = AppSettings.shared
    @State private var memoStore = MemoStore()
    @State private var personStore = PersonStore()

    /// 撮影用の状態づくり。DEBUG かつ -FASTLANE_SNAPSHOT のときだけ働く
    private func applySnapshotSetupIfNeeded() {
        #if DEBUG
        SnapshotSetup.applyIfNeeded(settings: settings, personStore: personStore, memoStore: memoStore)
        #endif
    }

    /// SDKを入れていないビルドでも通るようにしておく。
    /// 初期化とバナー用 WebView の起動はメインスレッドをふさぐため、
    /// init で呼ぶと最初の画面が出るまで空白が続く。一覧を描いた後に始める
    private func startAdMobIfAvailable() async {
        #if canImport(GoogleMobileAds)
        guard plans.showsAds, !AdReadyState.shared.isReady else { return }
        await MobileAds.shared.start()
        // 初期化が済んでからバナーを作らせる
        AdReadyState.shared.markReady()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            YearListView()
                // 操作色は外観に合わせた藍色を全画面で共有する
                .tint(Color.accentColor)
                // 画面内の日付表示も西暦を基準にする
                .environment(\.calendar, AppConfig.gregorianCalendar)
                .environment(settings)
                .environment(memoStore)
                .environment(personStore)
                .environment(plans)
                .environment(backup)
                .preferredColorScheme(settings.appearanceMode.colorScheme)
                // 「自動」はシステムの文字サイズをそのまま通す（App では環境値を読めないため値で渡さない）
                .dynamicTypeSize(settings.fontScale.dynamicTypeSizeRange)
                .task {
                    applySnapshotSetupIfNeeded()
                    await plans.observePurchases()
                }
                .task(id: phase) {
                    if phase == .active { await plans.refreshEntitlement() }
                }
                .task(id: plans.showsAds) {
                    // 購入確認後に広告付きの場合だけSDKを起動する
                    if plans.showsAds { await startAdMobIfAvailable() }
                }
                .task(id: phase == .active && backup.enabled && plans.plan == .plus) {
                    guard phase == .active else { return }
                    await backup.run(plans: plans, memos: memoStore, people: personStore)
                }
                .onChange(of: phase) { _, newPhase in
                    // 短時間の利用でも編集後に保存する機会を作る
                    if newPhase == .background {
                        // 保存は iCloud の準備や書き込みで時間がかかるため、
                        // 終わるまでバックグラウンドでの実行時間を確保する
                        let activity = BackgroundActivity(name: "AutomaticBackup")
                        Task {
                            await backup.saveIfNeeded(plans: plans, memos: memoStore, people: personStore)
                            activity.end()
                        }
                    }
                }
        }
    }
}

/// バックグラウンドへ移った後も、処理が終わるまで実行時間をもらう。
/// 期限が来たときと処理が終わったときの、先に来たほうで1度だけ返す
@MainActor
private final class BackgroundActivity {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // 期限切れの通知はメインスレッドで届く
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
