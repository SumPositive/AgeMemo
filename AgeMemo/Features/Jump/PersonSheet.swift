// 名簿から人を選んで現在年へ移動し、登録・変更・削除を行う

import SwiftUI

struct PersonSheet: View {
    @Environment(PersonStore.self) private var personStore
    @Environment(MemoStore.self) private var memoStore
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var editorTarget: PersonEditorTarget?
    @State private var pendingDeletion: Person?
    @State private var deletionError: PersonDeletionError?

    // 日付を全行で共有し、日付が変わったら残り日数も更新する
    @State private var today = CalendarDay.today()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // 比較表は主画面の和暦データを共有し、一覧の選択状態を変えない
    @State private var showsComparison = false
    let rows: [YearRow]
    let selectedID: UUID?
    let select: (Person) -> Void

    /// Listは常に画面いっぱいに広がるため、行数から必要最小限の高さを見積もる
    @ScaledMetric(relativeTo: .body) private var estimatedRowHeight: CGFloat = 86
    @ScaledMetric(relativeTo: .body) private var estimatedChromeHeight: CGFloat = 140
    @ScaledMetric(relativeTo: .caption) private var sectionHeight: CGFloat = 44

    /// 登録が増えても伸ばし続けず、この高さで止めてスクロールさせる
    @ScaledMetric(relativeTo: .body) private var maximumFittedHeight: CGFloat = 620

    /// 未確認の日付は比較に使わず、名簿で確定してから対象にする
    private var comparisonMembers: [FamilyMember] {
        FamilyMember.members(
            ownBirthday: settings.birthDateNeedsConfirmation ? nil : settings.birthDate,
            people: personStore.people,
            selectedID: selectedID
        )
    }

    private var fittedHeight: CGFloat {
        let rowCount = max(personStore.people.count, 1)
        // 空の種類には見出しを出さない
        let groupCount = Set(personStore.people.map(\.kind)).count
        let natural = estimatedChromeHeight + sectionHeight * CGFloat(groupCount) + estimatedRowHeight * CGFloat(rowCount)
        return min(natural + 68, maximumFittedHeight)
    }

    private var personSheetHelp: LocalizedStringKey {
        """
        家族・親戚・友人など、年齢を調べたい方を登録しておく名簿です。登録すると、その方の生年月日を基準に各年に何歳になるかを確認できます。

        結婚記念日や開店日など、年ごとの区切りを数えたい日も「記念日」として登録できます。記念日を選ぶと、一覧の年齢の代わりに、その年で何周年にあたるかを表示します。

        【選ぶ】
        名前の行をタップすると、その方の年表に切り替わります。チェックマークは表示中の年表を示します。

        【次の誕生日・記念日】
        今日からの日数を表示します。2月29日の場合、平年はカレンダーに合わせて2月28日までの日数を表示します。満年齢は3月1日に変わります。

        【追加】
        右上の＋を押し、「誕生日」か「記念日」を選んでから、名前（記念日は名称）と日付を入力して保存します。

        【変更】
        行の右端にある変更ボタンを押すと、内容を編集できます。行を左へスワイプして「変更」を選ぶこともできます。

        【削除】
        行を左へスワイプして「削除」を選びます。確認の後に削除され、取り消しはできません。

        【並べ替え】
        行を長押ししたまま上下へドラッグすると、人物・記念日それぞれの中で並べ替えられます。並び順は保存されます。

        【周年の数え方】
        周年は月日を見ず、その年のうちは同じ数のままです。登録した年が0周年で、翌年から1周年になります。
        """
    }

    private var sheetColorScheme: ColorScheme? {
        settings.appearanceMode.colorScheme ?? colorScheme
    }

    var body: some View {
        NavigationStack {
            List {
                // 人数が足りない場合も登録方法をその場で案内する
                if !personStore.isProtectingUnreadableFile {
                    Section {
                        if 2 <= comparisonMembers.count {
                            Button {
                                showsComparison = true
                            } label: {
                                Label("家族の年齢を比較", systemImage: "person.2.fill")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("roster.compare")
                        } else {
                            Text("年齢を比較するには、2人以上の生年月日を登録してください。設定の「自分」も含められます。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if personStore.people.isEmpty && !personStore.isProtectingUnreadableFile {
                    // 読み込み失敗時に新規登録を案内しない
                    Section {
                        Text("名簿が空です。右上の＋から追加してください。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    rosterSection(.birthday, title: "人物")
                    rosterSection(.anniversary, title: "記念日")
                }

                if let error = personStore.lastError {
                    Section {
                        Text(error.message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                if let deletionError {
                    Section {
                        Text(deletionError.message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("名簿")
            .washiSheet()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    // 説明はタイトルの右に添える
                    HStack(alignment: .center, spacing: 4) {
                        NenrinHeading(title: Text("名簿"))
                        BeginnerHelpBanner(personSheetHelp)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        editorTarget = .add
                    } label: {
                        Label("追加", systemImage: "plus")
                    }
                    // 名簿を読めずに保護しているあいだは追加させない（理由は一覧に出る）
                    .disabled(personStore.isProtectingUnreadableFile)
                }
                // 閉じるボタンは全シートで左上にそろえる
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton { dismiss() }
                }
            }
            .sheet(isPresented: $showsComparison) {
                FamilyComparisonView(rows: rows, members: comparisonMembers)
                    .appAppearance(colorScheme: sheetColorScheme)
            }
            .sheet(item: $editorTarget) { target in
                PersonEditorSheet(target: target)
                    .appAppearance(colorScheme: sheetColorScheme)
            }
            .alert("削除しますか？", isPresented: deletionBinding, presenting: pendingDeletion) { person in
                Button("削除", role: .destructive) {
                    do {
                        // 名簿とその人のメモは片方だけ残らないよう一体で削除する
                        try PersonDeletionCoordinator.delete(
                            id: person.id,
                            memoStore: memoStore,
                            personStore: personStore
                        )
                        deletionError = nil
                    } catch {
                        deletionError = error as? PersonDeletionError ?? .deleteFailed
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: { person in
                if memoStore.hasMemos(for: .person(person.id)) {
                    Text("「\(person.name)」を、書き留めたメモごと削除します。この操作は取り消せません。")
                } else {
                    Text("「\(person.name)」を削除します。この操作は取り消せません。")
                }
            }
        }
        // 行数に応じた高さから始め、ハンドルで最大化もできるようにする
        .presentationDetents([.height(fittedHeight), .large])
        .presentationDragIndicator(.visible)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = .today()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { today = .today() }
        }
    }

    private var deletionBinding: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )
    }

    /// 表示を種類別に分けても、保存済みの順序はグループ内で引き継ぐ
    @ViewBuilder
    private func rosterSection(_ kind: PersonKind, title: LocalizedStringKey) -> some View {
        let people = personStore.people.filter { $0.kind == kind }
        if !people.isEmpty {
            Section {
                ForEach(people) { person in
                    row(for: person)
                        // 選択中の行だけ紙に薄く藍を重ねる
                        .listRowBackground(
                            Color.nenrinPage.overlay(selectedID == person.id ? Color.accentColor.opacity(0.09) : Color.clear)
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDeletion = person
                            } label: {
                                Label("削除", systemImage: "trash")
                            }
                            Button {
                                editorTarget = .edit(person)
                            } label: {
                                Label("変更", systemImage: "pencil")
                            }
                            .tint(Color.nenrinIndigo)
                        }
                }
                .onMove { source, destination in
                    personStore.move(from: source, to: destination, within: kind)
                }
            } header: {
                HStack {
                    Text(title)
                    Text(verbatim: String(people.count)).monospacedDigit()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .textCase(nil)
            }
        }
    }

    /// 人物は今日の満年齢、記念日は年表と同じ今年の周年数を示す
    private func ageLabel(for person: Person) -> Text? {
        guard person.birthDate <= today, !person.needsBirthDateConfirmation else { return nil }
        if person.kind == .anniversary {
            let count = AgeCalculator.anniversaryCount(for: today.year, startDate: person.birthDate)
            return Text("今年で\(String(count))周年")
        }
        let actual = AgeCalculator.currentActualAge(birthDate: person.birthDate, today: today)
        if settings.showsTraditionalAge {
            return Text("満\(String(actual))歳・数え\(String(today.year - person.birthYear + 1))歳")
        }
        return Text("満\(String(actual))歳")
    }

    /// 名前と年齢が並ばない場合は、文字を縮めず上下に分ける
    private func nameAndAge(for person: Person) -> some View {
        let name = Text(verbatim: person.name).font(.headline).foregroundStyle(Color.nenrinInk)
        let age = ageLabel(for: person)?.font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                name.fixedSize()
                Spacer(minLength: 0)
                age?.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                name
                age
            }
        }
    }

    /// 次の誕生日が賀寿なら、年表と同じ数え方で祝い名を添える
    private func occasion(for person: Person, year: Int) -> String {
        if person.kind == .anniversary {
            let count = year - person.birthYear
            return count == 0 ? String(localized: "記念日") : String(localized: "\(String(count))周年の記念日")
        }
        if let celebration = Longevity.forActualAge(year - person.birthYear) {
            return String(localized: "\(celebration.name)の誕生日")
        }
        return String(localized: "誕生日")
    }

    /// 日付が未確定のときは残り日数より確認の案内を優先する
    @ViewBuilder
    private func reminder(for person: Person) -> some View {
        if person.needsBirthDateConfirmation {
            Label("日付を確認してください", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        } else if let next = person.birthDate.nextOccurrence(from: today) {
            let event = occasion(for: person, year: next.year)
            if next.days == 0 {
                Text("今日は\(event)").bold().foregroundStyle(Color.accentColor)
            } else {
                Text("\(event)まであと\(String(next.days))日")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 頭文字と暦の印を使い分け、選択中はチェックマークを優先する
    private func icon(for person: Person) -> some View {
        let tint = person.kind == .birthday ? Color.accentColor : Color.nenrinGold
        return ZStack {
            Circle().fill(tint.opacity(0.12))
            if selectedID == person.id {
                Image(systemName: "checkmark")
            } else if person.kind == .anniversary {
                Image(systemName: "calendar")
            } else {
                Text(verbatim: String(person.name.prefix(1)))
            }
        }
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
    }

    private func row(for person: Person) -> some View {
        let date = person.birthDate
        return HStack(spacing: 4) {
            // 年表の選択と編集は独立したボタンにして、タップ領域を重ねない
            Button {
                select(person)
                dismiss()
            } label: {
                HStack(spacing: 10) {
                    if !dynamicTypeSize.isAccessibilitySize || selectedID == person.id {
                        icon(for: person)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        nameAndAge(for: person)
                        Text("\(String(date.year))年\(String(date.month))月\(String(date.day))日")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        reminder(for: person)
                            .font(.caption.monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selectedID == person.id ? [.isSelected] : [])
            Button {
                editorTarget = .edit(person)
            } label: {
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(person.name)を変更"))
        }
    }
}

enum PersonEditorTarget: Identifiable {
    case add
    case edit(Person)

    var id: String {
        switch self {
        case .add: "add"
        case .edit(let person): person.id.uuidString
        }
    }
}

private struct PersonEditorSheet: View {
    @Environment(PersonStore.self) private var personStore

    @State private var name: String
    @State private var gender: Gender
    @State private var kind: PersonKind
    /// 開いているプルダウン。同時に開くのは1つだけにする
    @State private var expandedDropdown: PersonEditorDropdownKind?
    /// 追加のときは名前が未入力なので、開いた直後に入力を始められるようにする
    @FocusState private var isNameFocused: Bool

    let target: PersonEditorTarget

    init(target: PersonEditorTarget) {
        self.target = target
        switch target {
        case .add:
            _name = State(initialValue: "")
            _gender = State(initialValue: .unspecified)
            _kind = State(initialValue: .birthday)
        case .edit(let person):
            _name = State(initialValue: person.name)
            _gender = State(initialValue: person.gender)
            _kind = State(initialValue: person.kind)
        }
    }

    private var personKindHelp: LocalizedStringKey {
        """
        「誕生日」は人の生年月日を登録し、一覧にその方の年齢を表示します。

        「記念日」は結婚記念日など、年ごとに区切りを数えたい日を登録します。一覧には年齢の代わりに、その年で何回目（何周年）にあたるかを表示します。月日は経過に関係なく、その年のうちは同じ周年数のままです。
        """
    }

    private var personGenderHelp: LocalizedStringKey {
        """
        厄年を表示するために使います。「未指定」を選ぶと、この方の厄年は表示されません。

        厄年は、人生の中で災いに遭いやすいとされる年齢です。数え年で見るのが基本で、本厄の前後1年をそれぞれ前厄・後厄と呼びます。

        男性は25歳・42歳・61歳、女性は19歳・33歳・37歳・61歳が本厄にあたります（いずれも数え年）。男性の42歳と女性の33歳はとくに「大厄」と呼ばれます。

        年齢や数え方は神社や地域によって異なる場合があります。目安としてご覧ください。
        """
    }

    private func dropdownBinding(_ kind: PersonEditorDropdownKind) -> Binding<Bool> {
        Binding(
            get: { expandedDropdown == kind },
            set: { isExpanded in
                if isExpanded {
                    // 候補を選ぶあいだはキーボードを閉じておく
                    isNameFocused = false
                    expandedDropdown = kind
                } else if expandedDropdown == kind {
                    expandedDropdown = nil
                }
            }
        )
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var title: String {
        switch target {
        case .add: "名簿に追加"
        case .edit: "名簿を変更"
        }
    }

    private var existingBirthDate: CalendarDay? {
        switch target {
        case .add: nil
        case .edit(let person): person.birthDate
        }
    }

    var body: some View {
        BirthDateInputSheet(
            title: title,
            birthDate: existingBirthDate,
            canSave: !trimmedName.isEmpty,
            isBirthDate: kind == .birthday,
            onContentInteraction: { isNameFocused = false }
        ) { birthDate in
            switch target {
            case .add:
                return personStore.add(name: trimmedName, birthDate: birthDate, gender: gender, kind: kind)
            case .edit(let person):
                return personStore.update(id: person.id, name: trimmedName, birthDate: birthDate, gender: gender, kind: kind)
            }
        } header: {
            VStack(alignment: .leading, spacing: 8) {
                if let error = personStore.lastError {
                    // 保存できなかった場合は入力を残したまま理由を示す
                    Text(error.message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                // 種別で名前欄・性別欄・日付の単位が変わるため、名前より上に置く
                AZAdaptiveControlRow {
                    HStack(alignment: .center, spacing: 4) {
                        Text("種類")
                        BeginnerHelpBanner(personKindHelp)
                    }
                } control: {
                    // 幅は設定画面のプルダウンとそろえる
                    AZDropdownPicker(
                        options: PersonKind.allCases,
                        selection: $kind,
                        isExpanded: dropdownBinding(.kind),
                        minWidth: 130
                    ) { option in
                        Text(option.title)
                    }
                }
                // 記念日には厄年の概念が無いため、種類を切り替えたら未指定へ戻す
                .onChange(of: kind) { _, newValue in
                    if !newValue.showsGenderPicker { gender = .unspecified }
                }

                TextField(kind.nameFieldLabel, text: $name)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .focused($isNameFocused)
                    .onSubmit {
                        // 改行せず名前入力を完了してキーボードを閉じる
                        isNameFocused = false
                    }
                    // 変更のときは既に名前が入っているため、勝手にキーボードを出さない
                    .onAppear {
                        guard case .add = target else { return }
                        isNameFocused = true
                    }
                    .onChange(of: name) { _, newValue in
                        if newValue.count > AppConfig.maximumPersonNameLength {
                            name = String(newValue.prefix(AppConfig.maximumPersonNameLength))
                        }
                    }

                if kind.showsGenderPicker {
                    // 厄年の判定に使う。生年月日の前に置く
                    AZAdaptiveControlRow {
                        HStack(alignment: .center, spacing: 4) {
                            Text("性別")
                            BeginnerHelpBanner(personGenderHelp)
                        }
                    } control: {
                        AZDropdownPicker(
                            options: Gender.allCases,
                            selection: $gender,
                            isExpanded: dropdownBinding(.gender),
                            minWidth: 130
                        ) { option in
                            Text(option.title)
                        }
                    }
                }
            }
        }
    }
}

private enum PersonEditorDropdownKind {
    case kind
    case gender
}
