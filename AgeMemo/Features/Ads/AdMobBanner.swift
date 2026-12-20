// Google Mobile Ads導入前後で同じバナー表示口を提供する

import SwiftUI

#if canImport(GoogleMobileAds)
@preconcurrency import GoogleMobileAds

enum AdMobConfig {
    #if DEBUG
    static let bannerUnitID = "ca-app-pub-3940256099942544/2435281174"
    #else
    static let bannerUnitID = Bundle.main.object(forInfoDictionaryKey: "NenrinBannerUnitID") as? String ?? ""
    #endif
}

@MainActor
private func nonPersonalizedAdRequest() -> Request {
    let request = Request()
    let extras = Extras()
    extras.additionalParameters = ["npa": "1"]
    request.register(extras)
    return request
}

/// MobileAds.start() の完了を SwiftUI へ伝える共有フラグ。
/// 完了前にバナーを作ると、起動直後に WebView の起動が重なって画面が出るのが遅れる
@MainActor
@Observable
final class AdReadyState {
    static let shared = AdReadyState()
    private(set) var isReady = false
    func markReady() { isReady = true }
    private init() {}
}

struct HeaderBannerView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var adReady = AdReadyState.shared

    var body: some View {
        if !hidesBannerForSnapshot, !AdMobConfig.bannerUnitID.isEmpty {
            ViewThatFits(in: .horizontal) {
                // 分割表示などで広告が収まらない場合は帯ごと省く
                banner
                Color.clear.frame(height: 0)
            }
        }
    }

    private var banner: some View {
        Group {
            // 読み込み前から枠を確保し、一覧の位置を保つ
            if adReady.isReady {
                AdMobBannerRepresentable(adUnitID: AdMobConfig.bannerUnitID)
            } else {
                Color.clear
            }
        }
        .frame(width: 320, height: 50)
        .frame(maxWidth: .infinity)
        // 下のナビゲーションボタンとの間に誤タップ防止の余白を残す
        .padding(.bottom, 16)
        .background {
            // 広告本体は安全領域内に置き、和紙だけをステータスバーの背後まで延ばす
            WashiBackground(colorScheme: colorScheme, recess: 1)
                .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) {
            Divider().accessibilityHidden(true)
        }
    }

    private var hidesBannerForSnapshot: Bool {
        #if DEBUG
        SnapshotSetup.isActive
        #else
        false
        #endif
    }
}

private struct AdMobBannerRepresentable: UIViewControllerRepresentable {
    let adUnitID: String

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        let banner = BannerView(adSize: AdSizeBanner)
        banner.adUnitID = adUnitID
        banner.rootViewController = controller
        banner.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(banner)
        NSLayoutConstraint.activate([
            banner.centerXAnchor.constraint(equalTo: controller.view.centerXAnchor),
            banner.centerYAnchor.constraint(equalTo: controller.view.centerYAnchor),
        ])
        banner.load(nonPersonalizedAdRequest())
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        // 表示中のバナーは更新不要
    }
}

#else
struct HeaderBannerView: View {
    // 広告 SDK がない構成では帯の高さを取らない
    var body: some View { EmptyView() }
}
#endif
