// 設定と名簿で同じプランの比較・購入画面を使う

import SwiftUI
import StoreKit

extension UsagePlan {
    var title: LocalizedStringKey {
        switch self {
        case .free: "広告なし"
        case .advertising: "広告付き"
        case .plus: "プレミアム"
        }
    }
}

struct UsagePlanSheet: View {
    @Environment(UsagePlanStore.self) private var plans
    @Environment(PersonStore.self) private var personStore
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?

    // 自分は名簿の登録件数に含めない
    private var count: Int { personStore.people.count }

    /// 無料プランの操作可否とプラン名の色を同じ条件で判定する
    private func canSelectFreePlan(_ option: UsagePlan) -> Bool {
        plans.plan != .plus && !plans.isBusy && !plans.isChecking && option.allowsFreeSelection(count: count)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(UsagePlan.allCases, id: \.self) { option in
                        if option == .plus {
                            premiumRow
                        } else if plans.plan == .plus {
                            planRow(option)
                        } else {
                            Button {
                                plans.choose(option, rosterCount: count)
                                message = nil
                            } label: {
                                planRow(option)
                            }
                            .buttonStyle(.plain)
                            .disabled(!canSelectFreePlan(option))
                        }
                    }
                } header: {
                    // プレミアムと旧版からの上限超過時は実際の件数のみを示す
                    if let limit = plans.plan.limit, count <= limit {
                        Text("名簿の登録数　\(String(count))／\(String(limit))件")
                    } else {
                        Text("名簿の登録数　\(String(count))件")
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("名簿の件数は人物と記念日の合計です。")
                        if !plans.plan.allowsAdding(count: count) {
                            // 追加できるプランだけを案内し、登録済みの内容はそのまま残す
                            if UsagePlan.advertising.allowsAdding(count: count) {
                                Text("追加するには「広告付き」または「プレミアム」を選んでください。")
                            } else {
                                Text("さらに追加するには「プレミアム」が必要です。")
                            }
                            Text("登録済みの内容は引き続き閲覧・変更できます。")
                        }
                    }
                }

                // 購入済みの権利を復元する操作は、新規購入と分ける
                if plans.plan != .plus || message != nil {
                    Section {
                        if plans.plan != .plus {
                            Button("購入を復元") {
                                Task { message = await plans.restore() }
                            }
                            .disabled(plans.isBusy || plans.isChecking)
                        }
                        if let message {
                            Text(verbatim: message).font(.footnote)
                        }
                    }
                }
            }
            .washiSheet()
            .nenrinTitle(Text("利用プラン"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton { dismiss() }
                }
            }
            .task(id: plans.plan == .plus) {
                if plans.plan != .plus { plans.loadProduct() }
            }
        }
        .presentationDragIndicator(.visible)
    }

    /// 価格が確定したときだけ、プレミアムの行全体から購入できる
    @ViewBuilder
    private var premiumRow: some View {
        if plans.plan == .plus || plans.isBusy || plans.isChecking || plans.needsVerification {
            planRow(.plus)
        } else if let product = plans.product {
            Button {
                Task { message = await plans.purchase() }
            } label: {
                planRow(.plus, price: product.displayPrice)
            }
            .buttonStyle(.plain)
        } else if plans.productLoadFailed {
            // 再取得では購入を開始せず、価格の確認後に改めてタップしてもらう
            Button { plans.loadProduct() } label: {
                planRow(.plus)
            }
            .buttonStyle(.plain)
        } else {
            planRow(.plus)
        }
    }

    // 選択マーク、プラン名、名簿上限を同じ位置にそろえる
    private func planRow(_ option: UsagePlan, price: String? = nil) -> some View {
        let selected = plans.plan == option
        // 選択中はチェックで示し、切り替えられる無料プランだけ青くする
        let highlightFreePlan = !selected && canSelectFreePlan(option)
        return HStack(spacing: 12) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                // 買い切り価格と特典を同じ行にまとめ、購入後は価格を購入済みに置き換える
                if let price {
                    Text("プレミアム \(price)（買い切り）")
                        .font(.headline)
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(option.title)
                        .font(.headline)
                        .foregroundStyle(highlightFreePlan ? Color.accentColor : Color.nenrinInk)
                }
                if option == .plus {
                    // 価格の行を右端まで使えるよう、名簿の上限は右の列に出さず特典と一緒に書く
                    Text("名簿無制限・広告なし・iCloud自動バックアップ")
                    if selected {
                        Label("購入済み", systemImage: "checkmark.seal.fill")
                    } else if plans.isBusy || plans.isChecking {
                        ProgressView()
                    } else if plans.needsVerification {
                        Text("購入を確認できませんでした")
                    } else if plans.productLoadFailed {
                        Text("価格を取得できませんでした")
                        Text("価格を再取得").foregroundStyle(Color.accentColor)
                    } else if price == nil {
                        ProgressView()
                    }
                } else if !selected, plans.plan != .plus, let limit = option.limit, limit < count {
                    // 切り替えられない理由を対象の行に示す
                    Text("名簿が\(String(limit))件以下のときに切り替えられます")
                } else {
                    Text("無料")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            // 無料プランは上限を右の列にそろえる。プレミアムは補足文に含めて、
            // 狭い画面でも「プレミアム ¥500（買い切り）」を1行に収める
            if let limit = option.limit {
                Text("名簿\(String(limit))件")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .layoutPriority(1)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
