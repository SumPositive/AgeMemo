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

struct FamilyComparisonView: View {
    let rows: [YearRow]
    let members: [FamilyMember]

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var currentYear = CalendarDay.today().year
    @State private var hidden: Set<MemoOwner> = []
    @State private var showsSearch = false
    @State private var reversed = false
    @State private var focus: Focus?
    @ScaledMetric(relativeTo: .body) private var columnWidth: CGFloat = 88
    @ScaledMetric(relativeTo: .body) private var preferredYearWidth: CGFloat = 94
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 48

    /// 大きな文字でも左の固定列だけで画面を埋めない
    private var yearWidth: CGFloat { min(116, preferredYearWidth) }

    /// 同じ年を再度指定しても、スクロール位置を戻せるよう識別子を持たせる
    private struct Focus: Equatable {
        let id = UUID()
        let year: Int
        var newborn: FamilyMember?
    }

    private var visible: [FamilyMember] {
        members.filter { !hidden.contains($0.id) }
    }

    /// 年表の初期順を引き継ぎ、比較中の反転はこの画面だけに留める
    private var sortOrder: YearSortOrder {
        let initial = settings.personListSortOrder
        return reversed ? initial.toggled : initial
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                controls
                GeometryReader { geometry in
                    let people = visible
                    let available = geometry.size.width - yearWidth
                    // 小型端末でも2人を同時に追えるよう、列の希望幅を調整する
                    let minimum = min(columnWidth, max(82, available / 2))
                    let width = max(minimum, available / CGFloat(max(people.count, 1)))
                    // 名前と年齢を一緒に横へ送り、年だけは左端に残す
                    ScrollView(.horizontal) {
                        VStack(spacing: 0) {
                            headings(people, width: width)
                            Divider()
                            years(people, width: width)
                        }
                        .frame(width: yearWidth + width * CGFloat(people.count), height: geometry.size.height)
                    }
                    .coordinateSpace(name: "family.columns")
                    .background(Color.nenrinPage)
                }
            }
            .washiSheet()
            .nenrinTitle(Text("家族の年齢比較"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showsSearch = true
                    } label: {
                        Label("年を探す", systemImage: "magnifyingglass")
                    }
                }
            }
            .sheet(isPresented: $showsSearch) {
                // 名前を押した人、または先頭の人を年齢検索の基準にする
                if let reference = focus?.newborn ?? visible.first {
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

    private var controls: some View {
        VStack(spacing: 2) {
            HStack {
                memberMenu
                Spacer()
                Button("今年へ") { focus = Focus(year: currentYear) }
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .frame(minHeight: 44)
            // 年ごとの満年齢と、生まれた日そのものの満年齢を区別する
            if let newborn = focus?.newborn {
                Text("上段はその年の誕生日、下段は\(newborn.name)が生まれた日の満年齢です。")
            } else {
                Text("各年の誕生日に迎える満年齢です。名前を押すと、生まれた日の年齢も表示します。")
            }
        }
        .font(.footnote)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    /// 表示対象を絞っても、元の名簿や並び順は変えない
    private var memberMenu: some View {
        let count = members.count - hidden.count
        return Menu {
            Button("全員を表示") { hidden.removeAll() }
            Divider()
            ForEach(members) { member in
                Toggle(isOn: Binding(
                    get: { !hidden.contains(member.id) },
                    set: { show in
                        if show {
                            hidden.remove(member.id)
                        } else if 2 < visible.count {
                            hidden.insert(member.id)
                            if focus?.newborn?.id == member.id { focus?.newborn = nil }
                        }
                    }
                )) {
                    Text(verbatim: "\(member.name)  \(member.birthday.isoString)")
                }
                .disabled(count <= 2 && !hidden.contains(member.id))
            }
        } label: {
            Label("比較する人（\(String(count))人）", systemImage: "person.2")
        }
        .menuActionDismissBehavior(.disabled)
        .accessibilityIdentifier("comparison.members")
    }

    private func headings(_ people: [FamilyMember], width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Button {
                reversed.toggle()
            } label: {
                // 年表と同じく、西暦の右側だけに並び順を表示する
                YearSortLabel(order: sortOrder)
                    .font(.subheadline)
                    .frame(width: yearWidth, height: lineHeight * 1.25)
            }
            .accessibilityLabel(sortOrder == .ascending ? Text("西暦の小さい順") : Text("西暦の大きい順"))
            .accessibilityHint("タップすると並び順を切り替えます")
            .pinnedYear(width: yearWidth, background: WashiBackground.paperColor(colorScheme))

            ForEach(people) { member in
                Button {
                    focus = Focus(year: member.birthday.year, newborn: member)
                } label: {
                    VStack(spacing: 2) {
                        Text(verbatim: member.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        Text("\(String(member.birthday.year))年生まれ")
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.horizontal, 3)
                    .frame(width: width, height: lineHeight * 1.25)
                    .background(focus?.newborn?.id == member.id ? Color.nenrinGold.opacity(0.14) : Color.clear)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: "\(member.name)  \(member.birthday.isoString)"))
                .accessibilityHint("生まれた日の年齢を比較します")
                .accessibilityAddTraits(focus?.newborn?.id == member.id ? [.isSelected] : [])
            }
        }
        .background(WashiBackground.paperColor(colorScheme))
    }

    private func years(_ people: [FamilyMember], width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(sortOrder == .ascending ? rows : Array(rows.reversed())) { row in
                        comparisonRow(row, people: people, width: width)
                            .id(row.gregorian)
                    }
                }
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

    /// 生年へ移動したときだけ、その行の下に同じ月日で比べた値を添える
    private func comparisonRow(_ row: YearRow, people: [FamilyMember], width: CGFloat) -> some View {
        let year = row.gregorian
        let selected = year == focus?.year
        let day = selected ? focus?.newborn?.birthday : nil
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                VStack(spacing: 1) {
                    Text(verbatim: String(year))
                        .font(.subheadline.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text(verbatim: row.eraDisplayText)
                        .font(.caption2)
                        .lineLimit(2)
                        .minimumScaleFactor(0.65)
                }
                .frame(height: lineHeight)
                if let day {
                    Text("\(String(day.month))月\(String(day.day))日")
                        .font(.caption.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(height: lineHeight)
                }
            }
            .pinnedYear(width: yearWidth, background: Color.nenrinPage)

            ForEach(people) { member in
                VStack(spacing: 0) {
                    ageCell(member.age(in: year, showsNegativeAges: settings.showsNegativeAges),
                            label: "\(year)年 \(member.name)", width: width)
                        .background(member.birthday.year == year ? Color.nenrinGold.opacity(0.16) : Color.clear)
                    if let day {
                        ageCell(member.age(on: day), label: "\(day.isoString) \(member.name)", width: width)
                            .fontWeight(.bold)
                    }
                }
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

    /// 誕生前の横線は、読み上げでは意味が分かる言葉に置き換える
    private func ageCell(_ age: Int?, label: String, width: CGFloat) -> some View {
        let value = age.map { Text("\(String($0))歳") }
        return (value ?? Text(verbatim: "—"))
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .frame(width: width, height: lineHeight)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityValue(value ?? Text("誕生前"))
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
