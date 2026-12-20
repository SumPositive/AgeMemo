// 自分と名簿の人物を同じ年・同じ日の満年齢で比較する

import SwiftUI

struct FamilyMember: Identifiable, Equatable {
    // 名簿の同名人物と設定の「自分」を区別する
    let id: MemoOwner
    let name: String
    let birthday: CalendarDay

    /// 自分、表示中の人物、残りの名簿順で並べる。記念日には年齢がない
    static func members(ownBirthday: CalendarDay?, people: [Person], selectedID: UUID?) -> [Self] {
        var result: [Self] = []
        if let ownBirthday {
            result.append(Self(id: .myself, name: String(localized: "自分"), birthday: ownBirthday))
        }
        let firstPerson = result.count
        for person in people where person.kind == .birthday && !person.needsBirthDateConfirmation {
            let member = Self(id: .person(person.id), name: person.name, birthday: person.birthDate)
            if person.id == selectedID {
                result.insert(member, at: firstPerson)
            } else {
                result.append(member)
            }
        }
        return result
    }

    /// 年表の年齢はその年の誕生日以降。誕生前の表示は一覧の設定に合わせる
    func age(in year: Int, showsNegativeAges: Bool) -> Int? {
        guard showsNegativeAges || birthday.year <= year else { return nil }
        return AgeCalculator.age(in: year, birthDate: birthday)
    }

    /// 同じ年の生まれでも、指定日にまだ生まれていなければ満年齢はない
    func age(on day: CalendarDay) -> Int? {
        guard birthday <= day else { return nil }
        return AgeCalculator.currentActualAge(birthDate: birthday, today: day)
    }
}

/// 年と人物の列を同時に縮め、最小幅を下回る場合だけ横に送る
struct ComparisonLayout {
    let yearWidth: CGFloat
    let memberWidth: CGFloat
    let inset: CGFloat
    let showsAgeUnit: Bool
    let contentWidth: CGFloat
    let needsScrolling: Bool

    init(width: CGFloat, count: Int, scale: CGFloat) {
        let columns = CGFloat(max(1, count))
        // 本文の太字・等幅数字で「999」と左右の余白が収まる幅にする
        let minimum = 36 * scale
        // 年齢の数字は文字サイズに追従させ、固定する年の列だけ拡大を抑える
        let yearScale = min(1.6, scale)
        // 太字の西暦4桁と並び替えの見出しが収まる幅を確保する
        let minimumYear = 46 * yearScale
        let preferredYear = 94 * yearScale
        yearWidth = min(preferredYear, max(minimumYear, width - minimum * columns))
        memberWidth = max(minimum, (width - yearWidth) / columns)
        inset = min(6, 1 + (memberWidth - minimum) / 5)
        // 符号付き3桁と「歳」が収まる幅を基準に、表全体で単位をそろえる
        showsAgeUnit = 60 * scale <= memberWidth - 2 * inset
        needsScrolling = width < minimumYear + minimum * columns
        contentWidth = needsScrolling ? minimumYear + minimum * columns : width
    }
}

struct FamilyComparisonView: View {
    let rows: [YearRow]
    let members: [FamilyMember]

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var currentYear = CalendarDay.today().year
    @State private var isCurrentYearVisible = true
    @State private var showsSearch = false
    @State private var reversed = false
    @State private var focus: Focus?
    @ScaledMetric(relativeTo: .body) private var columnScale: CGFloat = 1
    // 通常行は生まれ月日の2行、改元年は西暦と和暦の3行に合わせる
    @ScaledMetric(relativeTo: .body) private var regularRowHeight: CGFloat = 42
    @ScaledMetric(relativeTo: .body) private var eraChangeRowHeight: CGFloat = 52
    // 見出しは本文より低くし、2行の名前とタップ領域を確保する
    @ScaledMetric(relativeTo: .subheadline) private var headingHeight: CGFloat = 44

    /// 同じ年を再度指定しても、スクロール位置を戻せるよう識別子を持たせる
    private struct Focus: Equatable {
        let id = UUID()
        let year: Int
        var newborn: FamilyMember?
    }

    /// 年表の初期順を引き継ぎ、比較中の反転はこの画面だけに留める
    private var sortOrder: YearSortOrder {
        let initial = settings.personListSortOrder
        return reversed ? initial.toggled : initial
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                // 名簿で選択した人をそのまま列に使う
                let people = members
                let layout = ComparisonLayout(width: geometry.size.width, count: people.count,
                                              scale: max(1, columnScale))
                // 列見出しをナビゲーションバー直下に置き、残りの高さを年表に渡す
                let table = VStack(spacing: 0) {
                    headings(people, layout: layout)
                    Divider()
                    years(people, layout: layout)
                }
                .frame(width: layout.contentWidth, height: geometry.size.height, alignment: .topLeading)

                // 全列が収まるときは外側のスクロール領域とその自動余白を作らない
                Group {
                    if layout.needsScrolling {
                        ScrollView(.horizontal) { table }
                            .contentMargins(.vertical, 0, for: .scrollContent)
                    } else {
                        table
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .coordinateSpace(name: "family.columns")
                .background(Color.nenrinPage)
            }
            .washiSheet()
            .navigationTitle("比較一覧")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 表の高さを確保し、説明はタイトル右のヘルプから開く
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 4) {
                        NenrinHeading(title: Text("比較一覧"))
                        HelpSheetButton(comparisonHelp, title: Text("比較一覧"))
                            .layoutPriority(1)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton { dismiss() }
                }
                // 年の移動操作を右上にまとめる
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // 今年の行が完全に画面外へ出たときだけ戻る操作を出す
                    if !isCurrentYearVisible {
                        Button("今年へ") { focus = Focus(year: currentYear) }
                    }
                    Button {
                        showsSearch = true
                    } label: {
                        Label("年を探す", systemImage: "magnifyingglass")
                    }
                }
            }
            .sheet(isPresented: $showsSearch) {
                // 名前を押した人、または先頭の人を年齢検索の基準にする
                if let reference = focus?.newborn ?? members.first {
                    EraJumpSheet(
                        rows: rows, ageDisplayMode: .personal, birthDate: reference.birthday,
                        ageReferenceName: reference.name, initialSelectionID: "gregorian",
                        initialInput: focus?.year ?? currentYear
                    ) { year in
                        focus = Focus(year: year)
                    }
                    .appAppearance(colorScheme: settings.appearanceMode.colorScheme ?? colorScheme)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            currentYear = CalendarDay.today().year
        }
    }

    /// 生まれ月日の位置と、選択した生年だけ年齢の基準日が変わることを案内する
    private var comparisonHelp: LocalizedStringResource {
        if let newborn = focus?.newborn {
            return "藍色で選択中の「\(newborn.name)」の生まれた年だけ、誕生当日の満年齢を表示しています。本人の列には生まれ月日が、当日まだ生まれていない人の列には「—」が表示されます。\n\n同じ名前をもう一度タップすると、各年の誕生日に迎える満年齢に戻ります。"
        }
        return "各年の誕生日に迎える満年齢を表示します。生まれた年は、本人の列に「9月」「14日生」のように月日を表示します。\n\n名前をタップすると、その人が生まれた日の家族の年齢を確認できます。同じ名前をもう一度タップすると元に戻ります。"
    }

    private func headings(_ people: [FamilyMember], layout: ComparisonLayout) -> some View {
        let yearWidth = layout.yearWidth
        let height = max(44, headingHeight)
        return HStack(spacing: 0) {
            Button {
                reversed.toggle()
            } label: {
                // 年表と同じく、西暦の右側だけに並び順を表示する
                YearSortLabel(order: sortOrder)
                    .font(.subheadline)
                    .padding(.bottom, 4)
                    .frame(width: yearWidth, height: height)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(sortOrder == .ascending ? Text("西暦の小さい順") : Text("西暦の大きい順"))
            .accessibilityHint("タップすると並び順を切り替えます")
            .pinnedYear(width: yearWidth, background: WashiBackground.paperColor(colorScheme))

            ForEach(people) { member in
                // 同名でもIDで区別し、再タップ時はスクロールせず選択だけを解除する
                let isSelected = focus?.newborn?.id == member.id
                Button {
                    focus = isSelected ? nil : Focus(year: member.birthday.year, newborn: member)
                } label: {
                    // 列見出しは名前だけを2行まで縮小し、読み上げには日付も残す
                    Text(verbatim: member.name)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .truncationMode(.tail)
                        .padding(.horizontal, layout.inset)
                        .padding(.bottom, 4)
                        .frame(width: layout.memberWidth, height: height)
                        // 選択中の列はダークモードでも濃い藍色に白文字で示す
                        .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                        .background(isSelected ? Color.nenrinIndigo : Color.clear)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: "\(member.name)  \(member.birthday.isoString)"))
                .accessibilityHint(isSelected ? Text("通常の年齢表示に戻します") : Text("生まれた日の年齢を比較します"))
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .background(WashiBackground.paperColor(colorScheme))
    }

    private func years(_ people: [FamilyMember], layout: ComparisonLayout) -> some View {
        ScrollViewReader { proxy in
            GeometryReader { viewport in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(sortOrder == .ascending ? rows : Array(rows.reversed())) { row in
                            comparisonRow(row, people: people, layout: layout)
                                .background {
                                    if row.gregorian == currentYear {
                                        // 横送りや先読みの影響を避け、縦の表示範囲だけで判定する
                                        GeometryReader { cell in
                                            let frame = cell.frame(in: .named("comparison.years"))
                                            Color.clear.preference(
                                                key: CurrentYearVisibility.self,
                                                value: 0 < frame.maxY && frame.minY < viewport.size.height
                                            )
                                        }
                                    }
                                }
                                .id(row.gregorian)
                        }
                    }
                }
                .coordinateSpace(name: "comparison.years")
                .onPreferenceChange(CurrentYearVisibility.self) { isCurrentYearVisible = $0 }
            }
            .task {
                await Task.yield()
                proxy.scrollTo(focus?.year ?? currentYear, anchor: .center)
            }
            .onChange(of: focus) { _, target in
                guard let target else { return }
                proxy.scrollTo(target.year, anchor: .center)
            }
            .onChange(of: sortOrder) { _, _ in
                proxy.scrollTo(focus?.year ?? currentYear, anchor: .center)
            }
        }
    }

    /// 選択した生年は当日の満年齢に切り替え、通常と同じ高さの1行に収める
    private func comparisonRow(_ row: YearRow, people: [FamilyMember], layout: ComparisonLayout) -> some View {
        let yearWidth = layout.yearWidth
        let year = row.gregorian
        let isEraChange = 1 < row.eraSpans.count
        let rowHeight = isEraChange ? eraChangeRowHeight : regularRowHeight
        let selected = year == focus?.year
        let day = selected ? focus?.newborn?.birthday : nil
        return HStack(spacing: 0) {
            // 改元年は元号ごとに改行し、和暦を各行の幅に合わせて縮小する
            VStack(spacing: isEraChange ? 0 : 1) {
                Text(verbatim: String(year))
                    .font(.subheadline.bold())
                    .lineLimit(1)
                    .layoutPriority(1)
                ForEach(row.eraSpans, id: \.eraIdentifier) { era in
                    Text(verbatim: era.displayText)
                        .font(.caption2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 1)
            .frame(width: yearWidth, height: rowHeight)
            .pinnedYear(width: yearWidth, background: Color.nenrinPage)

            ForEach(people) { member in
                // 指定日より後に生まれる人は、同年生まれでも横線にする
                let age = if let day {
                    member.age(on: day)
                } else {
                    member.age(in: year, showsNegativeAges: settings.showsNegativeAges)
                }
                let dateLabel = day?.isoString ?? "\(year)年"
                Group {
                    if age == 0 && member.birthday.year == year {
                        birthCell(member.birthday, layout: layout)
                    } else {
                        ageCell(age, layout: layout)
                    }
                }
                .fontWeight(day == nil ? nil : .bold)
                .frame(width: layout.memberWidth, height: rowHeight)
                .accessibilityLabel(Text(verbatim: "\(dateLabel) \(member.name)"))
                .background(member.birthday.year == year ? Color.nenrinGold.opacity(0.16) : Color.clear)
            }
        }
        .foregroundStyle(Color.nenrinInk)
        .monospacedDigit()
        .overlay {
            // 強調色は固定列を含む行全体に重ねる
            if selected || year == currentYear {
                Color.accentColor.opacity(selected ? 0.15 : 0.07).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    /// 生まれ月日は常に2行で中央に揃え、列幅に収まらない場合だけ縮小する
    private func birthCell(_ birthday: CalendarDay, layout: ComparisonLayout) -> some View {
        let month = String(birthday.month)
        let day = String(birthday.day)
        return Text("\(month)月\n\(day)日生")
            .font(.body)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, layout.inset)
            .accessibilityValue(Text("\(month)月\(day)日生"))
    }

    /// 誕生前の横線は、読み上げでは意味が分かる言葉に置き換える
    private func ageCell(_ age: Int?, layout: ComparisonLayout) -> some View {
        let value = age.map { Text("\(String($0))歳") }
        // 狭い列では数字だけを表示し、読み上げには「歳」を残す
        let display = layout.showsAgeUnit ? value : age.map { Text(verbatim: String($0)) }
        return (display ?? Text(verbatim: "—"))
            .lineLimit(1)
            // 符号を含めて4文字になる負の年齢だけ、見切れを防ぐ
            .minimumScaleFactor((age ?? 0) <= -100 ? 0.7 : 1)
            .padding(.horizontal, layout.inset)
            .accessibilityValue(value ?? Text("誕生前"))
    }
}

/// 遅延表示で今年の行が破棄された場合も画面外として扱う
private struct CurrentYearVisibility: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        let visible = nextValue()
        value = value || visible
    }
}

private extension View {
    /// 横スクロールの移動量だけ逆にずらし、列見出しと各年を同じ位置に固定する
    func pinnedYear(width: CGFloat, background: Color) -> some View {
        frame(width: width)
            .background(background)
            .overlay(alignment: .trailing) { Divider() }
            .visualEffect { content, geometry in
                content.offset(x: max(0, -geometry.frame(in: .named("family.columns")).minX))
            }
            .zIndex(1)
    }
}
