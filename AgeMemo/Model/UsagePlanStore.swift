// 利用プランと検証済みの買い切り購入を管理する

import Foundation
import Observation
import StoreKit

enum UsagePlan: String, CaseIterable {
    case free, advertising, plus

    // 人物と記念日は同じ枠で数え、プレミアムは上限を設けない
    var limit: Int? {
        switch self {
        case .free: 3
        case .advertising: 12
        case .plus: nil
        }
    }

    func allowsAdding(count: Int) -> Bool {
        guard let limit else { return true }
        return count < limit
    }

    // 無料プランへの切り替えは上限ちょうどまで許可する
    func allowsFreeSelection(count: Int) -> Bool {
        guard let limit else { return false }
        return count <= limit
    }
}

@MainActor
@Observable
final class UsagePlanStore {
    static let productID = "com.azukid.agememo.plus"
    private static let choiceKey = "usagePlan.freeChoice"
    private enum Entitlement { case checking, none, plus, unverified }
    private var entitlement: Entitlement = .checking
    private let defaults: UserDefaults
    private var freePlan: UsagePlan
    private var refreshGeneration = 0
    private(set) var product: StoreKit.Product?
    private(set) var productLoadFailed = false
    private(set) var isBusy = false
    private var productRequestID: UUID?
    @ObservationIgnored private var productRequest: Task<Void, Never>?
    @ObservationIgnored private var productRequestTimeout: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 購入済みかどうかは端末の設定から復元しない
        freePlan = defaults.string(forKey: Self.choiceKey) == UsagePlan.advertising.rawValue ? .advertising : .free
    }

    var plan: UsagePlan { entitlement == .plus ? .plus : freePlan }
    var showsAds: Bool { entitlement == .none && plan == .advertising }
    /// 広告付きを選んでいる人は、購入状態の確認中から帯の枠を取っておく。
    /// 確認が終わってから枠を差し込むと、起動直後に一覧が下へずれる
    var reservesAdSpace: Bool { plan == .advertising && (entitlement == .none || entitlement == .checking) }
    var isChecking: Bool { entitlement == .checking }
    var needsVerification: Bool { entitlement == .unverified }

    /// 名簿の＋で入力画面を開けるか。確認中は判定を保留し、
    /// プレミアムの人を無料プランの上限で止めない（保存時に改めて確かめる）
    func allowsAdding(count: Int) -> Bool { isChecking || plan.allowsAdding(count: count) }

    // 既存データの読み込みや復元には制限をかけず、明示的な変更時だけ確認する
    func choose(_ option: UsagePlan, rosterCount: Int) {
        guard plan != .plus, !isBusy, option.allowsFreeSelection(count: rosterCount) else { return }
        freePlan = option
        defaults.set(option.rawValue, forKey: Self.choiceKey)
    }

    func refreshEntitlement() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        // 返金やファミリー共有の解除も現在の購入権利から判定する
        var status: Entitlement = .none
        for await result in Transaction.currentEntitlements {
            switch result {
            case .verified(let transaction) where transaction.productID == Self.productID && transaction.revocationDate == nil:
                status = .plus
            case .unverified(let transaction, _) where transaction.productID == Self.productID && status != .plus:
                status = .unverified
            default:
                break
            }
            if status == .plus { break }
        }
        guard !Task.isCancelled, generation == refreshGeneration else { return }
        entitlement = status
    }

    func observePurchases() async {
        // 承認待ちの購入や他の端末での変更も受け取る
        for await result in Transaction.updates {
            guard !Task.isCancelled else { return }
            switch result {
            case .verified(let transaction) where transaction.productID == Self.productID:
                await refreshEntitlement()
                await transaction.finish()
            case .unverified(let transaction, _) where transaction.productID == Self.productID:
                await refreshEntitlement()
            default:
                continue
            }
        }
    }

    var isLoadingProduct: Bool { productRequestID != nil }

    func loadProduct() {
        guard product == nil, productRequestID == nil, !isBusy else { return }
        let requestID = UUID()
        productRequestID = requestID
        productLoadFailed = false

        // StoreKitの応答を待つ処理と表示の期限を分け、応答が止まっても再試行できるようにする
        productRequest = Task { [weak self] in
            let product = try? await StoreKit.Product.products(for: [Self.productID]).first
            self?.finishProductLoad(product, requestID: requestID)
        }
        productRequestTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.finishProductLoad(nil, requestID: requestID)
        }
    }

    private func finishProductLoad(_ product: StoreKit.Product?, requestID: UUID) {
        // 期限を過ぎた要求の応答で、新しい要求の状態を上書きしない
        guard productRequestID == requestID else { return }
        productRequestID = nil
        productRequest?.cancel()
        productRequestTimeout?.cancel()
        productRequest = nil
        productRequestTimeout = nil
        // 別種の課金商品が設定されていたら購入ボタンを出さない
        self.product = product?.type == .nonConsumable ? product : nil
        productLoadFailed = self.product == nil
    }

    func purchase() async -> String? {
        guard let product, entitlement == .none, !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)) where transaction.productID == Self.productID && transaction.revocationDate == nil:
                // 購入が確認できた時点で広告を止め、名簿の上限を引き上げる
                refreshGeneration += 1
                entitlement = .plus
                await transaction.finish()
                return nil
            case .success:
                return String(localized: "購入を確認できませんでした。設定の「購入を復元」から確認できます")
            case .pending:
                return String(localized: "購入は承認待ちです。承認されると「プレミアム」が有効になります")
            case .userCancelled:
                return nil
            @unknown default:
                return String(localized: "購入を確認できませんでした")
            }
        } catch {
            return String(localized: "購入できませんでした。時間をおいてお試しください")
        }
    }

    func restore() async -> String? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            // 認証が必要なため、設定のボタンを押された時だけ強制同期する
            try await AppStore.sync()
            await refreshEntitlement()
            if entitlement == .plus { return String(localized: "プレミアムを復元しました") }
            if entitlement == .unverified { return String(localized: "購入を確認できませんでした") }
            return String(localized: "復元できる「プレミアム」の購入が見つかりませんでした")
        } catch {
            return String(localized: "購入を復元できませんでした。時間をおいてお試しください")
        }
    }
}
