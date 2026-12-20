// 一覧の先頭に固定する列見出し。並び順の切り替えも兼ねる

import SwiftUI

/// 年表と家族の比較表で、各列の並び順を同じ印で示す
struct YearSortLabel: View {
    var title: LocalizedStringKey = "西暦"
    let order: YearSortOrder

    var body: some View {
        HStack(spacing: 2) {
            Text(title)
            // 昇順は▲、降順は▼で示す
            Image(systemName: order == .ascending ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .imageScale(.small)
                .accessibilityHidden(true)
        }
        .fontWeight(.semibold)
        .foregroundStyle(Color.accentColor)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

/// 見出し全体をタップして各列の並び順をまとめて切り替える
struct YearListHeader: View {
    let sortOrder: YearSortOrder
    /// 年齢列が西暦と逆向きに増えるか。「生まれ年」一覧では true
    let invertsAgeDirection: Bool
    /// 年齢列の見出し。記念日を選んでいるときは「周年」にする
    let showsAnniversaryUnit: Bool
    /// 列の置き方。行と同じ値を受け取ることで、見出しが必ず中身の真上に来る
    let layout: YearColumnMetrics.Layout
    let toggle: () -> Void

    /// 列幅は行と同じ基準サイズから決める。見出しの文字だけを小さくする
    @ScaledMetric(relativeTo: .body) private var rowFontSize: CGFloat = 17
    @ScaledMetric(relativeTo: .caption) private var labelFontSize: CGFloat = 12

    /// 生まれ年の早見表では、年と年齢が逆順になることも読み上げる
    private var sortDescription: Text {
        if invertsAgeDirection {
            return sortOrder == .ascending ? Text("古い年から、年齢の高い順") : Text("新しい年から、年齢の低い順")
        }
        return sortOrder == .ascending ? Text("西暦の小さい順") : Text("西暦の大きい順")
    }

    private var ageTitle: LocalizedStringKey {
        showsAnniversaryUnit ? "周年" : "年齢"
    }

    var body: some View {
        Button(action: toggle) {
            labels
                // 見出しは一覧の行より上下の余白を小さくする
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(sortDescription)
        .accessibilityHint("タップすると並び順を切り替えます")
        .accessibilityIdentifier("list.header")
    }

    private var labels: some View {
        // 幅と列間は一覧行と同じ値を使う
        let fontSize = layout.fontSize(base: rowFontSize)
        let columns = layout.columns
        let spacing = layout.columnSpacing
        // 見出しの文字も列と同じ率で縮める。列だけ縮めると、年齢列のように
        // 自然幅で場所を取る見出しが枠を押し広げてしまう
        let labelSize = labelFontSize * layout.scale

        return HStack(spacing: 0) {
            Spacer(minLength: YearColumnMetrics.edgeInset)

            YearSortLabel(order: sortOrder)
                .font(.system(size: labelSize))
                .frame(width: fontSize * YearColumnMetrics.gregorianWidthRatio, alignment: .trailing)
            columnGap(spacing)
            plainLabel("和暦", labelSize: labelSize)
                .frame(width: fontSize * YearColumnMetrics.eraWidthRatio, alignment: .leading)
            columnGap(spacing)
            Group {
                // 生まれ年の早見表だけ、年齢は西暦と逆順になる
                if invertsAgeDirection {
                    YearSortLabel(title: ageTitle, order: sortOrder.toggled)
                        .font(.system(size: labelSize))
                } else {
                    plainLabel(ageTitle, labelSize: labelSize)
                }
            }
            .frame(width: fontSize * YearColumnMetrics.ageMinWidthRatio, alignment: .trailing)

            if columns.showsZodiacColumn {
                columnGap(spacing)
                // 干支・九星は年そのものの属性で並び順を持たないため、三角印は付けない
                plainLabel(columns.showsZodiac ? "干支" : "九星", labelSize: labelSize)
                    .frame(
                        // 行と同じ幅を使い、単独表示でも見出しの位置をそろえる
                        width: columns.zodiacWidth(fontSize: fontSize),
                        alignment: .leading
                    )
            }

            if columns.reservesBadgeColumn {
                columnGap(spacing)
                plainLabel("節目", labelSize: labelSize)
                    .frame(width: YearColumnMetrics.badgeWidth(fontSize: fontSize), alignment: .leading)
            }

            Spacer(minLength: YearColumnMetrics.edgeInset)
        }
    }

    /// 列と列の間。行と同じ確定幅を置くので、見出しが中身の真上から動かない
    private func columnGap(_ width: CGFloat) -> some View {
        Color.clear.frame(width: width, height: 0)
    }

    /// 三角印のない列は控えめな文字色にそろえる
    private func plainLabel(_ title: LocalizedStringKey, labelSize labelFontSize: CGFloat) -> some View {
        Text(title)
            .font(.system(size: labelFontSize, weight: .semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}
