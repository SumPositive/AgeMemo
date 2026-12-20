// 一覧の基準（生まれ年・自分・名簿）を選ぶ3種類のタブを等幅で配置する

import SwiftUI

enum MainToolbarAction: CaseIterable, Identifiable {
    case age
    case personal
    case person

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .age: "生まれ年"
        case .personal: "自分"
        case .person: "名簿"
        }
    }

    /// UITest から指定するための識別子
    var identifier: String {
        switch self {
        case .age: "age"
        case .personal: "personal"
        case .person: "person"
        }
    }

    var symbol: String {
        switch self {
        case .age: "calendar"
        case .personal: "person"
        case .person: "person.2"
        }
    }
}

struct BottomToolbar: View {
    let selection: MainToolbarAction
    let action: (MainToolbarAction) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(MainToolbarAction.allCases) { item in
                Button {
                    action(item)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol)
                            .font(.body)
                        // 達人モードや横向きでも一覧の種類を明示する
                        Text(item.title)
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity, minHeight: 42)
                    // 選択中は文字の太さと薄い藍の面でも知らせる
                    .fontWeight(selection == item ? .semibold : .regular)
                    .background {
                        if selection == item {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.accentColor.opacity(0.11))
                                .padding(.horizontal, 4)
                        }
                    }
                    .foregroundStyle(selection == item ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                // fastlane snapshot から確実に叩けるようにする
                .accessibilityIdentifier("tab.\(item.identifier)")
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selection == item ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        // 上部の見出しと同じ和紙にして、一覧を紙で挟んだ体裁にそろえる
        .background {
            WashiBackground(colorScheme: colorScheme)
                // safeAreaInset の中身は下の安全領域まで広がらないため、
                // 紙だけをホームインジケータの裏まで伸ばす
                .ignoresSafeArea(edges: .bottom)
        }
    }
}
