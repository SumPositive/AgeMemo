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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(UsagePlan.allCases, id: \.self) { option in
                        if option == .plus || plans.plan == .plus {
                            planRow(option)
                        } else {
                            Button {
                                plans.choose(option, rosterCount: count)
                                message = nil
                            } label: {
                                planRow(option)
                            }
                            .buttonStyle(.plain)
                            .disabled(plans.isBusy || plans.isChecking || !option.allowsFreeSelection(count: count))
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

                Section {
                    if plans.isBusy || plans.isChecking {
                        ProgressView()
                    } else if plans.plan == .plus {
                        Label("購入済み", systemImage: "checkmark.seal.fill")
                    } else {
                        if plans.needsVerification {
                            Text("購入を確認できませんでした").foregroundStyle(.secondary)
                        } else if let product = plans.product {
                            Button("プレミアムを購入（\(product.displayPrice)・買い切り）") {
                                Task { message = await plans.purchase() }
                            }
                        } else if plans.productLoadFailed {
                            Text("価格を取得できませんでした").foregroundStyle(.secondary)
                            Button("価格を再取得") { plans.loadProduct() }
                        } else {
                            ProgressView()
                        }
                        Button("購入を復元") {
                            Task { message = await plans.restore() }
                        }
                    }
                    if let message {
                        Text(verbatim: message).font(.footnote)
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

    // 選択マーク、プラン名、名簿上限を同じ位置にそろえる
    private func planRow(_ option: UsagePlan) -> some View {
        let selected = plans.plan == option
        return HStack(spacing: 12) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(option.title).font(.headline).foregroundStyle(Color.nenrinInk)
                if option == .plus {
                    Text("広告なし・iCloud自動バックアップ")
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
            Group {
                if let limit = option.limit {
                    Text("名簿\(String(limit))件")
                } else {
                    Text("名簿無制限")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .layoutPriority(1)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
