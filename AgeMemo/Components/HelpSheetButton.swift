// 見出しの右に疑問符アイコンを置き、詳しい説明はシートで見せる

import SwiftUI

struct HelpSheetButton: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dynamicTypeSize) private var systemDynamicTypeSize

    // 呼び出し元の項目名をシートのタイトルに使う
    let title: Text
    let message: LocalizedStringResource
    let supplement: LocalizedStringResource?
    @State private var showsHelpSheet = false
    @State private var sheetContentHeight: CGFloat = 220

    init(_ message: LocalizedStringResource, title: Text, supplement: LocalizedStringResource? = nil) {
        self.supplement = supplement
        self.title = title
        self.message = message
    }

    var body: some View {
        helpButton
            .sheet(isPresented: $showsHelpSheet) {
                helpSheet
                    // シートは親の文字サイズ環境を引き継がないため明示する
                    .dynamicTypeSize(helpDynamicTypeSize)
                    // 本文に合わせた高さを基本にし、長文は大きいシートへ逃がす
                    .presentationDetents([.height(helpSheetHeight), .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Color(.systemBackground))
            }
    }

    private var helpButton: some View {
        Button {
            showsHelpSheet = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .opacity(0.72)
                // アイコンは小さくても押しやすいよう、余白でタップ領域を確保する
                .padding(6)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("ヘルプ"))
    }

    /// カード全体の実測値にナビゲーションバーとハンドルの高さを足す
    private var helpSheetHeight: CGFloat {
        min(max(sheetContentHeight + 68, 180), 620)
    }

    private var helpDynamicTypeSize: DynamicTypeSize {
        let baseSize = settings.fontScale.followsSystem
            ? systemDynamicTypeSize
            : settings.fontScale.dynamicTypeSize
        // ヘルプは読みやすさと崩れにくさを両立するため上限を設ける
        return min(baseSize, .xxxLarge)
    }

    private var helpSheet: some View {
        // ほかのシートとそろえて左上に閉じるボタンを置く
        NavigationStack {
            helpContent
                .washiSheet()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton { showsHelpSheet = false }
                    }
                }
        }
    }

    private var helpContent: some View {
        ScrollView {
            HelpCards(message: message, supplement: supplement)
                // 文字サイズや横幅が変わったときもカード全体を測り直す
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .preference(key: HelpContentHeightKey.self, value: proxy.size.height)
                    }
                }
                .onPreferenceChange(HelpContentHeightKey.self) { height in
                    sheetContentHeight = height
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }
}

/// 和紙の上に項目ごとの説明を置き、短い案内は一枚にまとめる
private struct HelpCards: View {
    @Environment(\.locale) private var locale
    let message: LocalizedStringResource
    let supplement: LocalizedStringResource?

    private struct Item {
        let heading: String?
        var lines: [String] = []
    }

    private var items: [Item] {
        var resource = message
        resource.locale = locale
        var result: [Item] = []
        // 翻訳後の独立した見出し行だけを分け、本文中の改行は残す
        for line in String(localized: resource).components(separatedBy: "\n") {
            let isHeading = (line.hasPrefix("【") && line.hasSuffix("】"))
                || (line.hasPrefix("[") && line.hasSuffix("]"))
            if isHeading && 2 < line.count {
                result.append(Item(heading: String(line.dropFirst().dropLast())))
            } else {
                if result.isEmpty { result.append(Item(heading: nil)) }
                result[result.count - 1].lines.append(line)
            }
        }
        // 一覧に共通する操作説明は、各年表の説明と分けて表示する
        if var supplement {
            supplement.locale = locale
            result.append(Item(heading: nil, lines: [String(localized: supplement)]))
        }
        return result
    }

    var body: some View {
        let sections = items
        VStack(alignment: .leading, spacing: 12) {
            ForEach(sections.indices, id: \.self) { index in
                let item = sections[index]
                VStack(alignment: .leading, spacing: 8) {
                    if let heading = item.heading {
                        Text(verbatim: heading)
                            .font(.headline)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Text(verbatim: item.lines.joined(separator: "\n").trimmingCharacters(in: .newlines))
                        .font(.body)
                        .foregroundStyle(Color.nenrinInk)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                }
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.nenrinPage, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct HelpContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
