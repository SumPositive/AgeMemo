// 指定年のカレンダーを1か月ずつ表示し、前後の月へ切り替える

import SwiftUI

/// 週開始曜日に合わせて見出しと月初の空欄を並べる
enum MonthCalendarWeekLayout {
    static func weekdayIndices(firstWeekday: Int) -> [Int] {
        (0..<7).map { (firstWeekday - 1 + $0) % 7 }
    }

    static func leadingEmptyDays(monthStartWeekday: Int, firstWeekday: Int) -> Int {
        (monthStartWeekday - firstWeekday + 7) % 7
    }
}

/// カレンダーで目印を付ける誕生日・記念日
struct CalendarMarkedDay: Equatable {
    let month: Int
    let day: Int
    let kind: PersonKind

    /// 2月29日は閏年でない年に巡ってこないため、その年は2月28日に付ける
    init(year: Int, month: Int, day: Int, kind: PersonKind) {
        self.month = month
        self.day = CalendarDay.observedDay(year: year, month: month, day: day)
        self.kind = kind
    }
}

struct YearCalendarView: View {
    @Environment(AppSettings.self) private var settings
    let row: YearRow
    /// 自分／名簿から開いたときの誕生日・記念日
    let markedDay: CalendarMarkedDay?

    @State private var month: Int
    @State private var isMonthPickerExpanded = false

    /// AZDropdownPicker は Identifiable を要求するため、月を包む
    private struct MonthOption: Hashable, Identifiable {
        let value: Int
        var id: Int { value }
        /// ja は「9月」、en は「9月 Sep.」。月名は暦の表記なので漢数字表記を残し、
        /// 読めない利用者のために英略号を添える
        var title: String {
            CalendarTermLocale.isJapanese ? "\(value)月" : "\(value)月 \(Self.englishAbbreviations[value - 1])"
        }

        private static let englishAbbreviations = [
            "Jan.", "Feb.", "Mar.", "Apr.", "May", "Jun.",
            "Jul.", "Aug.", "Sep.", "Oct.", "Nov.", "Dec."
        ]
    }

    private static let monthOptions = (1...12).map { MonthOption(value: $0) }

    private var selectedMonthOption: Binding<MonthOption> {
        Binding(
            get: { MonthOption(value: month) },
            set: { newValue in
                withAnimation(.easeInOut(duration: 0.15)) { month = newValue.value }
            }
        )
    }

    init(
        row: YearRow,
        markedDay: CalendarMarkedDay? = nil,
        initialMonth: Int = AppConfig.gregorianCalendar.component(.month, from: .now)
    ) {
        self.row = row
        self.markedDay = markedDay
        _month = State(initialValue: min(max(initialMonth, 1), 12))
    }

    var body: some View {
        VStack(spacing: 6) {
            calendarHeader
            monthSwitcher

            MonthCalendarView(
                year: row.gregorian,
                month: month,
                markedDay: markedDay?.month == month ? markedDay?.day : nil,
                markedKind: markedDay?.kind ?? .birthday,
                showsRokuyo: settings.showsRokuyo,
                showsMoonPhase: settings.showsMoonPhase
            )
                // 月をまたぐたびに切り替わりが分かるようにする
                .id(month)
                .transition(.opacity)
        }
        // 左右スワイプでも月を移動できる
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard abs(value.translation.height) < abs(value.translation.width) else { return }
                    move(by: value.translation.width < 0 ? 1 : -1)
                }
        )
    }

    /// 月を変えずに六曜と月の満ち欠けを個別に切り替える
    private var calendarHeader: some View {
        @Bindable var settings = settings
        return HStack(spacing: 4) {
            Text("カレンダー")
                .font(.headline)
                .foregroundStyle(Color.nenrinInk)
                .accessibilityAddTraits(.isHeader)
            // ヘルプを開いても対象が分かるように見出しを引き継ぐ
            BeginnerHelpBanner(calendarHelp, title: Text("カレンダー"))
            Spacer(minLength: 0)
            Menu {
                Toggle("六曜", isOn: $settings.showsRokuyo)
                Toggle("月の満ち欠け", isOn: $settings.showsMoonPhase)
            } label: {
                Label("表示", systemImage: "slider.horizontal.3")
                    .font(.subheadline)
                    .frame(minHeight: 44)
            }
            .menuActionDismissBehavior(.disabled)
            .accessibilityIdentifier("calendar.display")
        }
    }

    private var calendarHelp: LocalizedStringResource {
        """
        「表示」で六曜と月の満ち欠けを個別に選べます。選んだ内容は次に開く年にも引き継がれます。

        【六曜】
        先勝・友引・先負・仏滅・大安・赤口の6日周期で、旧暦の月日から求めます。日取りを選ぶときに探すことの多い大安は赤色で示します。

        旧暦は現在の方式で計算しています。1843年以前は当時の暦（宣明暦・貞享暦など）と方式が違うため、その頃の六曜は参考値です。

        【月の満ち欠け】
        パーセントは輝面率といい、月の光っている部分の面積の割合です。新月が0％、満月が100％になります。

        この値は、天文計算で求めたその日の正午（日本時間）のものです。夜に見上げる月は、満ちていく時期ならこれより少し多く、欠けていく時期なら少し少なくなります。

        満月（100％）は満月の瞬間がある日に黄色で示し、一般的なカレンダーの満月の日と一致します。

        【改元】
        改元があった年は、元号が変わる日に区切り線と新しい元号を表示します。

        【今日・誕生日・記念日】
        今日の日付は色付きの丸で示します。「自分」と名簿から開いたときは、誕生日や記念日の枠を桃色で示します。
        """
    }

    private var monthSwitcher: some View {
        HStack {
            Button {
                move(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 34)
                    .contentShape(Rectangle())
            }
            .disabled(month == 1)

            Spacer(minLength: 0)

            // 月を直接選べるようにして12か月へ一度に移動できる。
            // 標準の Picker はラベルが折り返し、文字サイズ設定にも追従しないため
            // アプリ共通の AZDropdownPicker を使う
            AZDropdownPicker(
                options: Self.monthOptions,
                selection: selectedMonthOption,
                isExpanded: $isMonthPickerExpanded,
                minWidth: 0
            ) { option in
                Text(option.title)
            }
            // 英語の月名を併記した場合も月の表示幅を優先する
            .layoutPriority(1)

            Spacer(minLength: 0)

            Button {
                move(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 34)
                    .contentShape(Rectangle())
            }
            .disabled(month == 12)
        }
    }

    private func move(by delta: Int) {
        let next = month + delta
        guard (1...12).contains(next) else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            month = next
        }
    }
}

private struct MonthCalendarView: View {
    let year: Int
    let month: Int
    /// 誕生日・記念日にあたる日。この月に無ければ nil
    let markedDay: Int?
    let markedKind: PersonKind
    let showsRokuyo: Bool
    let showsMoonPhase: Bool

    @ScaledMetric(relativeTo: .caption2) private var scaledEraFontSize: CGFloat = 9
    @ScaledMetric(relativeTo: .caption2) private var scaledRokuyoFontSize: CGFloat = 9
    @ScaledMetric(relativeTo: .caption2) private var scaledMoonFontSize: CGFloat = 8
    @ScaledMetric(relativeTo: .caption2) private var scaledWeekdayEnglishFontSize: CGFloat = 9
    /// 漢字語をタップしたときに開く解説
    @State private var selectedTerm: CalendarTerm?

    private let weekdaySymbols = ["日", "月", "火", "水", "木", "金", "土"]
    /// en では曜日の漢字の下に英語の略号を添える
    private let weekdayEnglishSymbols = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private let dayColumns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)

    /// 端末の週開始曜日から見出しの並びを作る
    private var orderedWeekdays: [Int] {
        MonthCalendarWeekLayout.weekdayIndices(firstWeekday: calendar.firstWeekday)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ja_JP")
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        calendar.firstWeekday = AppConfig.gregorianCalendar.firstWeekday
        return calendar
    }

    /// この月に改元した元号。改元日が翌年1月にあたる元号もあるため年の行ではなく改元日で引く
    private var eraTransitions: [Int: EraSpan] {
        JapaneseEra.transitions(year: year, month: month)
    }

    /// 今日がこの月にあればその日。端末の時刻帯で今日を決める
    private var today: Int? {
        let components = AppConfig.gregorianCalendar.dateComponents([.year, .month, .day], from: .now)
        guard components.year == year, components.month == month else { return nil }
        return components.day
    }

    private var cells: [Int?] {
        guard let firstDate = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let dayRange = calendar.range(of: .day, in: .month, for: firstDate) else {
            return []
        }
        let leadingCount = MonthCalendarWeekLayout.leadingEmptyDays(
            monthStartWeekday: calendar.component(.weekday, from: firstDate),
            firstWeekday: calendar.firstWeekday
        )
        return Array(repeating: nil, count: leadingCount) + dayRange.map(Optional.some)
    }

    var body: some View {
        VStack(spacing: 3) {
            // 月名は上部の切り替えUIに集約したのでここでは出さない
            LazyVGrid(columns: dayColumns, spacing: 1) {
                ForEach(orderedWeekdays, id: \.self) { index in
                    let symbol = weekdaySymbols[index]
                    let weekdayStyle: Color = index == 0 ? .red : (index == 6 ? .blue : .secondary)
                    VStack(spacing: 0) {
                        Text(symbol)
                            .font(.caption.bold())
                        if !CalendarTermLocale.isJapanese {
                            Text(weekdayEnglishSymbols[index])
                                .font(.system(size: scaledWeekdayEnglishFontSize))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                    }
                    .foregroundStyle(weekdayStyle)
                }

                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayCell(day)
                    } else {
                        // 月初の空欄は週の高さに影響させない
                        Color.clear.frame(height: 0)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        // 日付の細かな文字には繊維のない紙を敷く
        .background(Color.nenrinPage, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color(uiColor: .separator), lineWidth: 0.5)
        }
        .sheet(item: $selectedTerm) { term in
            CalendarTermSheet(term: term)
        }
    }

    private func dayCell(_ day: Int) -> some View {
        let era = eraTransitions[day]
        // 非表示の項目は計算と読み上げの両方から外す
        let rokuyo = showsRokuyo ? Rokuyo(year: year, month: month, day: day) : nil
        let moon = showsMoonPhase ? MoonPhase(year: year, month: month, day: day) : nil
        let isToday = day == today
        let isMarked = day == markedDay
        return VStack(spacing: 0) {
            if let era {
                Text(era.eraName)
                    .font(.system(size: scaledEraFontSize, weight: .bold))
                    .foregroundStyle(.tint)
                    .lineLimit(1)
            }
            // 今日は数字を丸で塗り、誕生日・記念日の枠（セル全体）と重なっても見分けられるようにする
            Text(String(day))
                .font(.caption.monospacedDigit().weight(isToday ? .bold : .regular))
                .foregroundStyle(isToday ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 4)
                .background {
                    if isToday {
                        Capsule()
                            .fill(Color.nenrinIndigo)
                            .frame(minWidth: 22)
                    }
                }
            if let rokuyo {
                // 大安は日取りを選ぶときに真っ先に探されるので赤系で目立たせる
                let isTaian = rokuyo == .taian
                // 漢字だけでは意味が分からないので、触れると解説を開けるようにする
                Text(rokuyo.name)
                    .font(.system(size: scaledRokuyoFontSize, weight: isTaian ? .bold : .regular))
                    .foregroundStyle(isTaian ? AnyShapeStyle(Color(uiColor: .systemRed)) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .calendarTermTappable(rokuyo.term, selection: $selectedTerm)
                    .accessibilityLabel(Text(verbatim: rokuyo.name))
            }
            if let moon {
                // 満月はライト時も読める濃さへ切り替える
                let isFullMoon = moon.isFullMoon
                let moonStyle = isFullMoon
                    ? AnyShapeStyle(fullMoonColor)
                    : AnyShapeStyle(.secondary)
                Image(systemName: moon.symbolName)
                    .font(.system(size: scaledMoonFontSize))
                    .foregroundStyle(moonStyle)
                Text("\(String(moon.illuminationPercent))%")
                    .font(.system(size: scaledMoonFontSize, weight: isFullMoon ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(moonStyle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        // 六曜・月齢・改元の表示に応じて週の高さを決める
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity)
        .background {
            if isMarked {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.pink.opacity(0.15))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.pink, lineWidth: 1.5)
                    }
            }
        }
        .overlay(alignment: .top) {
            if era != nil {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: 2)
            }
        }
        .accessibilityLabel(
            accessibilityLabel(day: day, era: era, rokuyo: rokuyo, moon: moon, isToday: isToday, isMarked: isMarked)
        )
    }

    /// 満月の色を外観ごとに読みやすくする
    private var fullMoonColor: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? .systemYellow : .systemOrange
        })
    }

    private func accessibilityLabel(
        day: Int,
        era: EraSpan?,
        rokuyo: Rokuyo?,
        moon: MoonPhase?,
        isToday: Bool,
        isMarked: Bool
    ) -> String {
        var label = "\(month)月\(day)日"
        if isToday {
            label += " " + String(localized: "今日")
        }
        if isMarked {
            label += " " + (markedKind == .anniversary ? String(localized: "記念日") : String(localized: "誕生日"))
        }
        if let rokuyo {
            label += " \(rokuyo.name)"
        }
        if let moon {
            label += " \(moon.spokenDescription)"
        }
        if let era {
            label += " \(era.eraName)改元"
        }
        return label
    }
}
