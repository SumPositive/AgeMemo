// 名簿から人を選んで現在年へ移動し、登録・変更・削除を行う

import SwiftUI

struct PersonSheet: View {
    @Environment(PersonStore.self) private var personStore
    @Environment(UsagePlanStore.self) private var plans
    @Environment(MemoStore.self) private var memoStore
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var showsPlans = false
    @State private var editorTarget: PersonEditorTarget?
    @State private var pendingDeletion: Person?
    @State private var deletionError: PersonDeletionError?

    // 日付を全行で共有し、日付が変わったら残り日数も更新する
    @State private var today = CalendarDay.today()
    @Environment(\.scenePhase) private var scenePhase
    // 表示中の年表を優先し、未選択なら人物から開く
    @State private var chosenKind: PersonKind?

    private var activeKind: PersonKind {
        chosenKind ?? personStore.people.first { $0.id == selectedID }?.kind ?? .birthday
    }

    // 比較表は主画面の和暦データを共有し、一覧の選択状態を変えない
    @State private var showsComparison = false
    let rows: [YearRow]
    let selectedID: UUID?
    let select: (Person) -> Void

    /// Listは常に画面いっぱいに広がるため、行数から必要最小限の高さを見積もる
    @ScaledMetric(relativeTo: .body) private var estimatedRowHeight: CGFloat = 98
    @ScaledMetric(relativeTo: .body) private var estimatedChromeHeight: CGFloat = 140
    // タブの見積もりもラベルと同じ文字スタイルに合わせる
    @ScaledMetric(relativeTo: .subheadline) private var tabHeight: CGFloat = 54
    // 比較操作の間隔を詰め、文字が大きいときはパネルも広げる
    @ScaledMetric(relativeTo: .footnote) private var comparisonPanelWidth: CGFloat = 220

    /// 登録が増えても伸ばし続けず、この高さで止めてスクロールさせる
    @ScaledMetric(relativeTo: .body) private var maximumFittedHeight: CGFloat = 620

    /// 未確認の日付は比較に使わず、名簿で確定してから対象にする
    private var comparisonMembers: [FamilyMember] {
        FamilyMember.members(
            ownBirthday: settings.birthDateNeedsConfirmation ? nil : settings.birthDate,
            people: personStore.people,
            selectedID: selectedID
        ).filter { settings.compares($0.id) }
    }

    private var fittedHeight: CGFloat {
        // タブを切り替えてもシートが跳ねないよう、多い側の件数で高さを決める
        let people = personStore.people.filter { $0.kind == .birthday }.count
        let anniversaries = personStore.people.count - people
        let content = max(CGFloat(max(people, 1)) * estimatedRowHeight + 68,
                          CGFloat(anniversaries) * estimatedRowHeight)
        return min(estimatedChromeHeight + tabHeight + content, maximumFittedHeight)
    }

    private var personSheetHelp: LocalizedStringResource {
        """
        家族・親戚・友人など、年齢を調べたい方を登録しておく名簿です。登録すると、その方の生年月日を基準に各年に何歳になるかを確認できます。

        結婚記念日や開店日など、年ごとの区切りを数えたい日も「記念日」として登録できます。記念日を選ぶと、一覧の年齢の代わりに、その年で何周年にあたるかを表示します。

        【選ぶ】
        名前の行をタップすると、その方の年表に切り替わります。チェックマークは表示中の年表を示します。チェックの付いた方をもう一度タップすると、年表の今年へ戻ります。

        【比較一覧】
        変更ボタンの下の丸を押して、比較する人にチェックを付けます。パネル右側の「自分」も選べます。2人以上を選んだら、左側の「比較一覧」を押してください。

        【次の誕生日・記念日】
        今日からの日数を表示します。2月29日の場合、平年はカレンダーに合わせて2月28日までの日数を表示します。満年齢は3月1日に変わります。

        【追加】
        「人物」か「記念日」を選んで右上の＋を押し、名前（記念日は名称）と日付を入力して保存します。

        【変更】
        名前の右にある変更ボタンから、内容や種類を変更できます。行を左へスワイプして「変更」を選ぶこともできます。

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
            // 表示対象はタブごとに一度だけ抽出する
            let kind = activeKind
            let visiblePeople = personStore.people.filter { $0.kind == kind }
            let showsComparisonControls = kind == .birthday && !personStore.isProtectingUnreadableFile
            List {
                // 空のタブだけ追加方法を案内し、読み込み失敗時はエラーを優先する
                if !visiblePeople.isEmpty {
                    rosterSection(visiblePeople, kind: kind)
                } else if !personStore.isProtectingUnreadableFile {
                    Section {
                        Group {
                            if activeKind == .birthday {
                                Text("人物が未登録です。右上の＋から追加してください。")
                            } else {
                                Text("記念日が未登録です。右上の＋から追加してください。")
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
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
            // 比較ボタンの下にリスト標準の余白を重ねない
            .contentMargins(.top, showsComparisonControls ? 0 : nil, for: .scrollContent)
            .id(activeKind)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 4) {
                    PersonKindTabs(selection: Binding(
                        get: { activeKind },
                        set: { chosenKind = $0 }
                    ), people: personStore.people)
                    // 長い名簿の末尾からでも比較を開ける位置に固定する
                    if showsComparisonControls {
                        comparisonControls
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, showsComparisonControls ? 2 : 8)
                // シートの地と同じ無地にする
                .background(WashiBackground.paperColor(colorScheme))
            }
            .navigationTitle("名簿")
            .washiSheet()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    // 説明はタイトルの右に添える
                    HStack(alignment: .center, spacing: 4) {
                        NenrinHeading(title: Text("名簿"))
                        // ヘルプを開いても対象が分かるように見出しを引き継ぐ
                        HelpSheetButton(personSheetHelp, title: Text("名簿"))
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        // 上限に達したときは名簿から直接プランを確認できる
                        if plans.allowsAdding(count: personStore.people.count) {
                            editorTarget = .add(activeKind)
                        } else {
                            showsPlans = true
                        }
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
            // 上限を引き上げたら、もう一度＋を押さずに追加できるようにする
            .sheet(isPresented: $showsPlans, onDismiss: {
                if !personStore.isProtectingUnreadableFile, plans.allowsAdding(count: personStore.people.count) {
                    editorTarget = .add(activeKind)
                }
            }) {
                UsagePlanSheet().appAppearance(colorScheme: sheetColorScheme)
            }
            .sheet(isPresented: $showsComparison) {
                FamilyComparisonView(rows: rows, members: comparisonMembers)
                    .appAppearance(colorScheme: sheetColorScheme)
            }
            .sheet(item: $editorTarget) { target in
                // 保存に成功したときだけ、保存先のタブへ移る
                PersonEditorSheet(target: target) { chosenKind = $0 }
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
        .onAppear {
            // 選択中の項目を削除しても、開いているタブは維持する
            if chosenKind == nil { chosenKind = activeKind }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = .today()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { today = .today() }
        }
    }

    /// 比較対象の切り替えは年表の選択や並べ替えと独立させる
    private func comparisonBinding(_ owner: MemoOwner) -> Binding<Bool> {
        Binding(get: { settings.compares(owner) },
                set: { settings.setComparison($0, for: owner) })
    }

    /// 自分と名簿の人物で同じ丸いチェックを使う
    private func comparisonIcon(_ owner: MemoOwner) -> some View {
        let included = settings.compares(owner)
        return Image(systemName: included ? "checkmark.circle.fill" : "circle")
            .font(.body)
            .foregroundStyle(included ? Color.accentColor : Color.secondary)
    }

    /// パネルのうち「自分」だけを独立した操作にし、残りの全幅で比較一覧を開く
    private var comparisonControls: some View {
        let count = comparisonMembers.count
        let showsSelf = settings.birthDate != nil && !settings.birthDateNeedsConfirmation
        // 両側の操作を同じ高さにそろえ、必要な場合は文字に合わせて伸ばす
        let minimumHeight: CGFloat = 36
        let panel = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button { showsComparison = true } label: {
                    Text("比較一覧（\(String(count))人）")
                        .monospacedDigit()
                        .foregroundStyle(count < 2 ? Color.secondary : Color.accentColor)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: showsSelf ? .leading : .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(count < 2)
                .accessibilityIdentifier("roster.compare")

                if showsSelf {
                    Toggle(isOn: comparisonBinding(.myself)) {
                        HStack(spacing: 6) {
                            Text("自分")
                                .foregroundStyle(settings.compares(.myself) ? Color.nenrinInk : Color.secondary)
                            comparisonIcon(.myself)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: minimumHeight)
                        .contentShape(Rectangle())
                        .overlay(alignment: .leading) {
                            Divider().frame(height: 16).allowsHitTesting(false)
                        }
                    }
                    .toggleStyle(.button)
                    .buttonStyle(.plain)
                    .accessibilityLabel("自分を比較に含める")
                    .accessibilityIdentifier("roster.compare.myself")
                }
            }
            .font(.footnote.weight(.regular))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if count < 2 {
                // 比較に必要な人数をパネル中央に短く示す
                Text("2人以上チェックしてください")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
        }
        // 背景とタップ領域をパネル幅にそろえ、タブの中央に置く
        .frame(maxWidth: comparisonPanelWidth)
        .background(Color.accentColor.opacity(0.06), in: panel)
        .background(Color.nenrinPage, in: panel)
        .overlay { panel.strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 1).allowsHitTesting(false) }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var deletionBinding: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )
    }

    /// 表示を種類別に分けても、保存済みの順序はグループ内で引き継ぐ
    private func rosterSection(_ people: [Person], kind: PersonKind) -> some View {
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

    /// 日付と年齢・周年を一つの文字列として同じ割合で縮める
    private func dateAndAge(for person: Person) -> Text {
        let date = person.birthDate
        let label = Text("\(String(date.year))年\(String(date.month))月\(String(date.day))日")
        guard let age = ageLabel(for: person) else { return label }
        return Text("\(label)  \(age.foregroundStyle(Color.accentColor))")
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

    private func row(for person: Person) -> some View {
        let owner = MemoOwner.person(person.id)
        return HStack(alignment: .top, spacing: 4) {
            // 左側は年表を開く領域、右側は編集と比較の独立した操作領域
            Button {
                select(person)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(verbatim: person.name)
                            .font(.headline)
                            .foregroundStyle(Color.nenrinInk)
                        if selectedID == person.id {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 32)
                    dateAndAge(for: person)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    reminder(for: person)
                        .font(.caption.monospacedDigit())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selectedID == person.id ? [.isSelected] : [])
            VStack(spacing: 0) {
                Button { editorTarget = .edit(person) } label: {
                    Image(systemName: "square.and.pencil")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(person.name)を変更"))
                // 年齢を確定できる人物だけに比較ボタンを表示する
                if person.kind == .birthday && !person.needsBirthDateConfirmation {
                    Toggle(isOn: comparisonBinding(owner)) {
                        comparisonIcon(owner)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .toggleStyle(.button)
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(person.name)を比較に含める"))
                    .accessibilityIdentifier("roster.compare.\(person.id.uuidString)")
                }
            }
        }
    }
}

/// 名簿と入力画面で同じ種類を同じ位置に置き、名簿だけ件数を添える
private struct PersonKindTabs: View {
    @Binding var selection: PersonKind
    var people: [Person]? = nil

    var body: some View {
        // 文字サイズに合わせて高さが伸びる等幅のタブを名簿と入力画面で共有する
        let birthdays = people?.filter { $0.kind == .birthday }.count ?? 0
        HStack(spacing: 2) {
            ForEach(PersonKind.allCases) { kind in
                let selected = selection == kind
                Button {
                    selection = kind
                } label: {
                    Group {
                        if let people {
                            if kind == .birthday {
                                Text("人物（\(String(birthdays))）")
                            } else {
                                Text("記念日（\(String(people.count - birthdays))）")
                            }
                        } else {
                            Text(kind.title)
                        }
                    }
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(selected ? Color.white : Color.nenrinInk)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(selected ? Color.nenrinIndigo : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("種類")
    }
}

enum PersonEditorTarget: Identifiable {
    // 追加時は選択中のタブを初期値にする
    case add(PersonKind)
    case edit(Person)

    var id: String {
        switch self {
        case .add(let kind): "add-\(kind.rawValue)"
        case .edit(let person): person.id.uuidString
        }
    }
}

private struct PersonEditorSheet: View {
    @Environment(PersonStore.self) private var personStore
    @Environment(UsagePlanStore.self) private var plans

    @State private var name: String
    @State private var gender: Gender
    @State private var kind: PersonKind
    // 性別の候補を開いている間は名前のキーボードを閉じる
    @State private var showsGenderOptions = false
    /// 追加のときは名前が未入力なので、開いた直後に入力を始められるようにする
    @FocusState private var isNameFocused: Bool

    let target: PersonEditorTarget

    let didSave: (PersonKind) -> Void

    init(target: PersonEditorTarget, didSave: @escaping (PersonKind) -> Void) {
        self.didSave = didSave
        self.target = target
        switch target {
        case .add(let kind):
            _name = State(initialValue: "")
            _gender = State(initialValue: .unspecified)
            _kind = State(initialValue: kind)
        case .edit(let person):
            _name = State(initialValue: person.name)
            _gender = State(initialValue: person.gender)
            _kind = State(initialValue: person.kind)
        }
    }

    private var personKindHelp: LocalizedStringResource {
        """
        「人物」では生年月日を登録し、年表に各年の年齢を表示します。

        「記念日」は結婚記念日など、年ごとに区切りを数えたい日を登録します。一覧には年齢の代わりに、その年で何回目（何周年）にあたるかを表示します。月日は経過に関係なく、その年のうちは同じ周年数のままです。
        """
    }

    private var personGenderHelp: LocalizedStringResource {
        """
        厄年を表示するために使います。「未指定」を選ぶと、この方の厄年は表示されません。

        【厄年の数え方】
        厄年は、人生の中で災いに遭いやすいとされる年齢です。数え年で見るのが基本で、本厄の前後1年をそれぞれ前厄・後厄と呼びます。

        男性は25歳・42歳・61歳、女性は19歳・33歳・37歳・61歳が本厄にあたります（いずれも数え年）。男性の42歳と女性の33歳はとくに「大厄」と呼ばれます。

        年齢や数え方は神社や地域によって異なる場合があります。目安としてご覧ください。
        """
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var title: String {
        switch target {
        case .add:
            kind == .birthday ? String(localized: "人物を追加") : String(localized: "記念日を追加")
        case .edit:
            kind == .birthday ? String(localized: "人物を変更") : String(localized: "記念日を変更")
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
            // 種類の切り替えだけでは入力を破棄せず、記念日の保存時に性別を除く
            let savedGender: Gender = kind.showsGenderPicker ? gender : .unspecified
            let saved: Bool
            switch target {
            case .add:
                // 別ウインドウでの追加や購入状態の変更も保存時に再確認する
                // 確認中はまだ上限が決まらないため、終わるまで保存を待ってもらう
                guard !plans.isChecking, plans.plan.allowsAdding(count: personStore.people.count) else { return false }
                saved = personStore.add(name: trimmedName, birthDate: birthDate, gender: savedGender, kind: kind)
            case .edit(let person):
                saved = personStore.update(id: person.id, name: trimmedName, birthDate: birthDate, gender: savedGender, kind: kind)
            }
            if saved { didSave(kind) }
            return saved
        } header: {
            VStack(alignment: .leading, spacing: 8) {
                if let error = personStore.lastError {
                    // 保存できなかった場合は入力を残したまま理由を示す
                    Text(error.message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                if case .add = target, plans.isChecking {
                    Text("購入状態を確認しています。少し待ってから保存してください")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if case .add = target, !plans.plan.allowsAdding(count: personStore.people.count) {
                    Text("名簿の上限に達しました。設定の「利用プラン」をご確認ください。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                // 選択した種類に合わせて名前・性別・日付の入力欄を切り替える
                HStack(spacing: 4) {
                    PersonKindTabs(selection: $kind)
                    HelpSheetButton(personKindHelp, title: Text("種類"))
                }
                .onChange(of: kind) { _, _ in
                    showsGenderOptions = false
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
                        if AppConfig.maximumPersonNameLength < newValue.count {
                            name = String(newValue.prefix(AppConfig.maximumPersonNameLength))
                        }
                    }

                if kind.showsGenderPicker {
                    // 厄年の判定に使う。生年月日の前に置く
                    AZAdaptiveControlRow {
                        HStack(alignment: .center, spacing: 4) {
                            Text("性別")
                            HelpSheetButton(personGenderHelp, title: Text("性別"))
                        }
                    } control: {
                        AZDropdownPicker(
                            options: Gender.allCases,
                            selection: $gender,
                            isExpanded: $showsGenderOptions,
                            minWidth: 130
                        ) { option in
                            Text(option.title)
                        }
                        .onChange(of: showsGenderOptions) { _, expanded in
                            if expanded { isNameFocused = false }
                        }
                    }
                }
            }
        }
    }
}
