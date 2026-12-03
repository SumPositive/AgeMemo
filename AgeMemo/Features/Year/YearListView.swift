// 年一覧と各操作を提供する主画面

import SwiftUI

private enum PresentedSheet: Identifiable {
    case detail(Int)
    case person
    case era
    case settings(requestsBirthDateRegistration: Bool)

    var id: String {
        switch self {
        case .detail(let year): "detail-\(year)"
        case .person: "person"
        case .era: "era"
        case .settings(let requestsBirthDateRegistration):
            requestsBirthDateRegistration ? "settings-birth-date" : "settings"
        }
    }
}

private struct YearScrollRequest: Equatable {
    let id = UUID()
    let year: Int
}

struct YearListView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(MemoStore.self) private var memoStore
    @Environment(PersonStore.self) private var personStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var rows = JapaneseEra.makeRows()
    @State private var scrollRequest: YearScrollRequest?
    @State private var presentedSheet: PresentedSheet?
    @State private var didSetInitialPosition = false
    @State private var selectedToolbarAction = MainToolbarAction.age
    /// シート内の選択が確定するまで、下部タブの表示を切り替えない
    @State private var pendingToolbarAction: MainToolbarAction?
    @State private var ageDisplayMode = AgeDisplayMode.age
    /// 選択人物は値コピーではなくIDで保持し、名簿の編集へ追随させる
    @State private var selectedPersonID: UUID?
    /// シートから移動した年。その行を移動先として明示する
    @State private var selectedDestinationYear: Int?
    /// selectedDestinationYear が年齢指定ジャンプによるものか。
    /// 元号指定ジャンプや名簿選択でも同じ状態を使うため、区別しないと
    /// それらの移動先にも「誕生日前なら」カプセルが出てしまう
    @State private var isAgeJumpDestination = false
    /// 一覧でタップした年。次の一覧切り替えまたは移動まで明示する
    @State private var tappedYear: Int?

    /// 復帰時に年越しを反映できるよう状態値として保持する
    @State private var currentYear = AppConfig.gregorianCalendar.component(.year, from: .now)

    /// 列構成を決めるときの基準サイズ。行の本文と同じ基準にそろえる
    @ScaledMetric(relativeTo: .body) private var rowFontSize: CGFloat = 17
    /// 今見ている一覧の並び順。「生まれ年」と「自分／名簿」で別々に覚える
    private var sortOrder: YearSortOrder {
        settings.yearSortOrder(for: ageDisplayMode)
    }

    /// 一覧に並べる順。rows は西暦の小さい順で作られているので、
    /// 降順のときだけ反転する。元データは作り直さない
    private var orderedRows: [YearRow] {
        sortOrder == .ascending ? rows : rows.reversed()
    }

    /// 「生まれ年」一覧の年齢は西暦と逆向きに増える（今年 - その年）。
    /// 見出しの年齢列の矢印だけを反対に向けるために使う
    private var invertsAgeDirection: Bool {
        ageDisplayMode == .age
    }

    private var selectedPerson: Person? {
        guard let selectedPersonID else { return nil }
        return personStore.people.first { $0.id == selectedPersonID }
    }

    /// 名簿で選んだ方が記念日（結婚記念日など）か。年齢一覧・自分では常に false
    private var isShowingAnniversary: Bool {
        ageDisplayMode == .person && selectedPerson?.kind == .anniversary
    }

    private var birthYear: Int? {
        AgeCalculator.birthYear(from: settings.birthDate)
    }

    /// 設定がONのあいだは「自分」のときだけメモを表示する
    /// メモの持ち主。「生まれ年」タブと名簿未選択のときは特定の人を指さない
    private var memoOwner: MemoOwner? {
        switch ageDisplayMode {
        case .personal: .myself
        case .person: selectedPersonID.map { .person($0) }
        case .age: nil
        }
    }

    private var showsMemo: Bool {
        settings.showsMemo && memoOwner != nil
    }

    /// 一覧で強調する生年。自分／名簿の各モードで基準となる年を示す
    private var highlightedBirthYear: Int? {
        switch ageDisplayMode {
        case .age: nil
        case .personal: birthYear
        case .person: selectedPerson?.birthYear
        }
    }

    /// 年齢列の下に添える、もう一方の年齢の可能性。
    /// 年齢一覧はジャンプ先の行に、自分／名簿一覧は当年の1つ前の行（＝当年行の直前）に付ける
    /// 「1つ前の年」の行に付けるヒント。カプセルはその行の下＝次の年（選択行／当年行）の
    /// 直前に表示され、上向き矢印でその行を指す
    private func alternateAgeHint(for year: Int) -> AlternateAgeHint? {
        switch ageDisplayMode {
        case .age:
            // 生年月日が分からないため、指定した年齢の人は「選択行の年に生まれた」
            // 可能性と「その1年前に生まれ、まだ誕生日前」の可能性の両方がある。
            // カプセルは説明対象である選択行そのものに付ける
            guard isAgeJumpDestination,
                  let selectedDestinationYear,
                  year == selectedDestinationYear,
                  AppConfig.yearRange.contains(selectedDestinationYear - 1),
                  let selectedAge = displayedAge(for: selectedDestinationYear) else { return nil }
            return AlternateAgeHint(
                kind: .ageJump(selectedAge: selectedAge),
                value: selectedDestinationYear - 1
            )
        case .personal, .person:
            // カプセルは説明対象である当年の行そのものに付ける
            guard year == currentYear, let baseDate = effectiveBirthDate else { return nil }

            // 記念日は月日を見ないため、その年のうちは常に同じ周年数を示す
            if isShowingAnniversary {
                let count = AgeCalculator.anniversaryCount(for: currentYear, startDate: baseDate)
                // 始まる前の年には出さない
                guard 0 < count else { return nil }
                return AlternateAgeHint(kind: .anniversaryThisYear, value: count)
            }

            guard let currentAge = displayedAge(for: currentYear) else { return nil }
            if AgeCalculator.isBeforeBirthday(birthDate: baseDate) {
                // 今年生まれた人（満年齢0歳）は「誕生日前」が生まれる前を
                // 意味してしまうため、その手前の値は出さない
                let alternateAge = currentAge - 1
                guard 0 <= alternateAge else { return nil }
                return AlternateAgeHint(
                    kind: .beforeBirthdayToday,
                    value: alternateAge,
                    showsTraditionalAge: settings.showsTraditionalAge
                )
            } else {
                // すでに今年の誕生日を迎えている
                guard 0 <= currentAge else { return nil }
                return AlternateAgeHint(
                    kind: .afterBirthdayToday,
                    value: currentAge,
                    showsTraditionalAge: settings.showsTraditionalAge
                )
            }
        }
    }

    /// 1行分の表示。body 側に直接書くと式が大きくなりすぎて型チェックが
    /// 破綻するため、独立した関数として切り出す
    @ViewBuilder
    private func rowView(for row: YearRow, layout: YearColumnMetrics.Layout) -> some View {
        // 記念日を選んでいる間は年齢列に周年数を出す。displayedAge は
        // 記念日選択時に nil を返すため、両者は互いに排他的
        let rowAge: Int? = displayedAge(for: row.gregorian) ?? anniversaryCount(for: row.gregorian)
        let rowMemo: String? = memoOwner.flatMap { owner in
            showsMemo ? memoStore.text(for: row.gregorian, owner: owner) : nil
        }
        let rowIsCurrentYear: Bool = row.gregorian == currentYear
        let rowIsBirthYear: Bool = row.gregorian == highlightedBirthYear
        let rowIsSelected: Bool = row.gregorian == selectedDestinationYear
        let rowIsTapped: Bool = row.gregorian == tappedYear
        let rowLongevity: Longevity? = longevity(for: row.gregorian)
        let rowUnluckyYear: UnluckyYear? = unluckyYear(for: row.gregorian)
        let rowSchoolMilestone: SchoolMilestone? = schoolMilestone(for: row.gregorian)
        let rowNineStar: NineStar? = nineStar(for: row.gregorian)
        let rowCompact: Bool = effectiveDisplayMode == .expert
        let rowAlternateAgeHint: AlternateAgeHint? = alternateAgeHint(for: row.gregorian)
        let rowAccessibilityID = "row.\(row.gregorian)"
        let rowShowsAnniversaryUnit: Bool = isShowingAnniversary

        VStack(spacing: 0) {
            YearRowView(
                row: row,
                age: rowAge,
                memo: rowMemo,
                isCurrentYear: rowIsCurrentYear,
                isBirthYear: rowIsBirthYear,
                isSelected: rowIsSelected,
                isTapped: rowIsTapped,
                longevity: rowLongevity,
                unluckyYear: rowUnluckyYear,
                schoolMilestone: rowSchoolMilestone,
                nineStar: rowNineStar,
                alternateAgeHint: rowAlternateAgeHint,
                showsAnniversaryUnit: rowShowsAnniversaryUnit,
                compact: rowCompact,
                layout: layout
            )
            .onTapGesture {
                // 詳細を閉じた後も、どの行を開いたか分かるようにする
                tappedYear = row.gregorian
                presentedSheet = .detail(row.gregorian)
            }
            // 行の中身は個別の Text に分かれていて、そのままでは
            // コンテナに付けた識別子が公開されない。1要素にまとめる
            .accessibilityElement(children: .combine)
            // fastlane snapshot から特定の年を開くため
            .accessibilityIdentifier(rowAccessibilityID)

            Divider()
                .padding(.leading, 12)
        }
    }

    var body: some View {
        NavigationStack {
            // iPad の分割表示のように、向きが変わらなくても幅だけ変わる場面がある。
            // 幅は状態に持たずここで直に配る。@State を経由すると反映が
            // 1フレーム遅れ、狭めた直後は古い（広い）幅で組まれて端が切れる。
            //
            // safeAreaInset より内側で測ると、見出しと行で基準の幅がずれる。
            // ここで一度だけ測り、同じ値から作った layout を両方へ渡す
            GeometryReader { listGeometry in
                // 一覧は iPhone の最大幅までで頭打ちにする。iPad の広い幅で
                // 列を伸ばすと列間が離れすぎて対応が読み取れなくなるうえ、
                // 分割表示の細かい刻みすべてで破綻しないか確かめる必要が出る。
                // ここで絞れば、対応すべき見え方は iPhone の範囲だけで済む
                let contentWidth = min(listGeometry.size.width, YearColumnMetrics.maximumListWidth)
                let layout = columnLayout(listWidth: contentWidth)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(orderedRows) { row in
                                rowView(for: row, layout: layout)
                                    .id(row.id)
                            }
                        }
                        // 列は絞った幅の中に置き、余った左右は空けておく
                        .frame(width: contentWidth)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                    .task {
                        guard !didSetInitialPosition else { return }
                        didSetInitialPosition = true
                        var initialYear = currentYear
    #if DEBUG
                        if SnapshotSetup.isActive {
                            // 撮影時の1枚目は2026年を移動先として明示する
                            initialYear = SnapshotSetup.initialListYear
                            selectedDestinationYear = initialYear
                        }
    #endif
                        // 初回レイアウト後に撮影用の年または当年へ移動する
                        await Task.yield()
                        proxy.scrollTo(initialYear, anchor: .center)
                    }
                    .onChange(of: scrollRequest) { _, request in
                        guard let request else { return }
                        withAnimation(.easeInOut) {
                            proxy.scrollTo(request.year, anchor: .center)
                        }
                    }
                }
                .navigationTitle(navigationTitle)
                .navigationBarTitleDisplayMode(.inline)
                // ナビゲーションバーも紙の地色にして、下に続く和紙とつなげる。
                // ここは繊維を描けないので地色だけを合わせる
                .toolbarBackground(WashiBackground.paperColor(colorScheme), for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            presentedSheet = .settings(requestsBirthDateRegistration: false)
                        } label: {
                            // ToolbarItem の外側に付けた識別子は公開されないことがあるため、
                            // ラベル側にも同じ識別子を持たせる
                            Label("設定", systemImage: "gearshape")
                                .accessibilityIdentifier("nav.settings")
                        }
                        .accessibilityIdentifier("nav.settings")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            presentedSheet = .era
                        } label: {
                            Label("移動", systemImage: "arrow.up.forward")
                        }
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        if isBeginner {
                            // 「設定」「移動」はナビゲーションバーのボタンの真下に
                            // 置くため、一覧の幅ではなく画面いっぱいのまま扱う
                            beginnerCaptions
                        }
                        // 横向きは一覧に使える高さが少ないためバナーを出さない。
                        // ただし中身が空になると safeAreaInset がレイアウトを確定できず
                        // インセットが画面全体へ膨張するため、高さ0の実体を必ず置く
                        if isLandscape {
                            Color.clear.frame(height: 0)
                        } else {
                            HeaderBannerView()
                                // 広告も一覧と同じ幅に収め、紙の上での位置をそろえる
                                .frame(width: contentWidth)
                                .frame(maxWidth: .infinity)
                        }
                        // 列見出しは一覧のすぐ上に固定し、スクロールしても
                        // 各列の意味と並び順が分かるようにする。
                        // 横向きは高さが乏しいので、バナーと同じく省く
                        if !isLandscape {
                            YearListHeader(
                                sortOrder: sortOrder,
                                invertsAgeDirection: invertsAgeDirection,
                                showsAnniversaryUnit: isShowingAnniversary,
                                layout: layout,
                                compact: effectiveDisplayMode == .expert
                            ) {
                                toggleSortOrder()
                            }
                            // 見出しも行と同じ幅に収め、列の位置をそろえる
                            .frame(width: contentWidth)
                            .frame(maxWidth: .infinity)
                        }
                    }
                    // ヘルプ・広告・列見出しを1枚の紙として見せる。
                    // 個別に枠を付けるより、まとまって一覧の台紙に見える。
                    // 上端のナビゲーションバーは toolbarBackground が同じ地色を敷き、
                    // ここから続く紙としてつながる
                    .background(WashiBackground(colorScheme: colorScheme))
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    BottomToolbar(
                        displayMode: effectiveDisplayMode,
                        selection: selectedToolbarAction,
                        action: handleToolbarAction
                    )
                }
            }
        }
        // 左上はナビバーやステータスバーと重なり、機種（iPhone Duo の外側画面など）に
        // よってはタップできないため、左端の縦中央に置く
        .overlay(alignment: .leading) {
#if DEBUG
            if SnapshotSetup.isActive {
                // UIテストから1963年詳細を直接開くための撮影専用操作
                Button {
                    presentedSheet = .detail(SnapshotSetup.detailYear)
                } label: {
                    Color.clear
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("1963年詳細を開く")
                .accessibilityIdentifier("snapshot.open1963Detail")
                // 選択色だけでなく実際の一覧基準をUIテストから確認できるようにする
                .accessibilityValue(Text(verbatim: snapshotAgeDisplayModeIdentifier))
            }
#endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshCurrentYear()
            } else {
                memoStore.flushPendingSave()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            // 起動したまま日付が変わった場合も当年を更新する
            refreshCurrentYear()
        }
        .onChange(of: personStore.people) { _, people in
            // 選択中人物が削除されたら年齢一覧へ安全に戻す
            guard ageDisplayMode == .person,
                  let selectedPersonID,
                  !people.contains(where: { $0.id == selectedPersonID }) else { return }
            self.selectedPersonID = nil
            ageDisplayMode = .age
            selectedToolbarAction = .age
            selectedDestinationYear = nil
            isAgeJumpDestination = false
            tappedYear = nil
            // 名簿シートを閉じずに当年へ戻す
            scrollRequest = YearScrollRequest(year: currentYear)
        }
        .sheet(item: $presentedSheet, onDismiss: finishPendingToolbarAction) { sheet in
            sheetContent(sheet)
                .appAppearance(colorScheme: sheetColorScheme)
        }
        .onChange(of: settings.birthDate) { _, birthDate in
            // 生年月日の登録が完了したら「自分」一覧への切り替えを確定する
            guard pendingToolbarAction == .personal, birthDate != nil else { return }
            switchToPersonalList()
        }
    }

#if DEBUG
    /// スクリーンショットテストが実際の一覧基準を確認するための値
    private var snapshotAgeDisplayModeIdentifier: String {
        switch ageDisplayMode {
        case .age: "age"
        case .personal: "personal"
        case .person: "person"
        }
    }
#endif

    /// 横向きは縦の余白が乏しい。ヒントや広告に高さを使うと一覧が数行しか
    /// 見えなくなるため、設定が初心者でも達人として扱う
    private var isLandscape: Bool {
        verticalSizeClass == .compact
    }

    /// 画面の向きまで加味した実効の表示モード
    private var effectiveDisplayMode: DisplayMode {
        isLandscape ? .expert : settings.displayMode
    }

    private var isBeginner: Bool {
        effectiveDisplayMode == .beginner
    }

    /// 一覧の使い方。モードごとに引く向きが違うので、それぞれに合わせて説明する
    /// 一覧の使い方。モードとメモ表示の組み合わせごとに1つの訳文とする。
    /// 文を連結すると訳したときに語順が崩れるため、あえて分割しない
    private var listHelp: LocalizedStringKey {
        switch (ageDisplayMode, showsMemo) {
        // 「年齢」は特定の方を指さないためメモを持たない
        case (.age, _):
            "年齢を指定すると、その年齢の方が生まれた年へ移動します。行をタップすると、その年のカレンダーが開きます。"
        case (.personal, true):
            "自分の生年月日をもとに、各年に何歳になるかを表示します。行をタップすると、その年のカレンダーとメモが開きます。メモは自分のぶんとして保存されます。"
        case (.personal, false):
            "自分の生年月日をもとに、各年に何歳になるかを表示します。行をタップすると、その年のカレンダーが開きます。"
        case (.person, true):
            if isShowingAnniversary {
                "名簿で選んだ記念日をもとに、各年で何周年になるかを表示します。行をタップすると、その年のカレンダーとメモが開きます。メモはその記念日ごとに分かれて保存されます。"
            } else {
                "名簿で選んだ方の生年月日をもとに、各年に何歳になるかを表示します。行をタップすると、その年のカレンダーとメモが開きます。メモはその方ごとに分かれて保存されます。"
            }
        case (.person, false):
            if isShowingAnniversary {
                "名簿で選んだ記念日をもとに、各年で何周年になるかを表示します。行をタップすると、その年のカレンダーが開きます。"
            } else {
                "名簿で選んだ方の生年月日をもとに、各年に何歳になるかを表示します。行をタップすると、その年のカレンダーが開きます。"
            }
        }
    }

    /// 初心者モードで一覧の読み方を示す。誰の早見表かをここで示す。
    /// 名簿の人物名は訳す対象ではないため、名前だけ `String` として差し込む
    private var listSummary: Text {
        switch ageDisplayMode {
        case .age:
            Text("生まれ年の早見表")
        case .personal:
            Text("自分の早見表")
        case .person:
            // 名簿を開く前など、まだ誰も選んでいないときは対象を示さない
            if let name = selectedPerson?.name {
                Text("\(name)の早見表")
            } else {
                Text("早見表")
            }
        }
    }

    /// ツールバーボタンの画面端からの余白。説明の枠をボタンと同じ位置に置く
    private let toolbarHorizontalInset: CGFloat = 16
    /// ツールバーボタンの真下に置く説明の幅。ボタン（44pt）より少し広く取り、
    /// 大きな文字でも縮めずに1行で収まるようにする。
    /// 枠は中心を軸に広がるため、広げても位置はボタンの真下のままになる
    private let sideCaptionWidth: CGFloat = 56

    /// 初心者モードの説明行。ボタンのカプセルに収めると文字が欠けるため、
    /// ナビゲーションバーの下に別の行として置く
    private var beginnerCaptions: some View {
        // 左右はボタンの真下に固定幅で置き、中央はその内側に重ねる。
        // 3つを横に並べると中央が左右を押し出して画面外へ追いやるため、
        // 左右だけを HStack に置き、中央は overlay で別に重ねる
        HStack(alignment: .top, spacing: 0) {
            captionText("設定")
            Spacer(minLength: 0)
            captionText("移動")
        }
        .overlay {
            // 中央の要約に (?) を添えて、一覧の読み方とタップ操作の説明を開けるようにする
            HStack(spacing: 2) {
                listSummary
                    // 縮むのは中央だけにして、左右はボタンの真下から動かさない。
                    // 大きな文字＋狭い画面では 0.5 でも収まらず端が切れるため、
                    // (?) の分だけ残して更に縮められるようにする
                    .lineLimit(1)
                    .minimumScaleFactor(0.35)
                BeginnerHelpBanner(listHelp)
                    // (?) は縮めず、要約だけを縮めて場所を譲る
                    .layoutPriority(1)
            }
            // 左右の説明に重ならない幅までに収める
            .padding(.horizontal, sideCaptionWidth)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, toolbarHorizontalInset)
        // 一覧との間は空けて区切りを分かりやすくする。
        // 上は詰められるだけ詰める。負の余白でせり出すと親（和紙）の領域から
        // 外れて文字が欠けるため、0 より小さくはしない
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    /// ツールバーボタンの真下に置く説明。縦に積むと読みにくいため1行に保ち、
    /// 枠に収まらない大きさのときだけ縮めて欠けを防ぐ。
    /// 最大の文字サイズでも 0.75 倍あれば収まるので、読めなくなるほどは縮まない
    private func captionText(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: sideCaptionWidth)
    }

    // シートでは「自動」も現在の外観へ解決して渡す。
    // nil のままだと直前の明示値が残り、自動へ戻した時に追随しない
    private var sheetColorScheme: ColorScheme? {
        settings.appearanceMode.colorScheme ?? colorScheme
    }

    /// アプリ名は en ではラテンブランド名を出す。
    /// 名簿の人物名は訳す対象ではないため、ここは `String` のまま組み立てる
    private var navigationTitle: String {
        let appName = String(localized: "和暦年齢メモ")
        switch ageDisplayMode {
        case .age, .personal:
            return appName
        case .person:
            return selectedPerson?.name ?? appName
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: PresentedSheet) -> some View {
        switch sheet {
        case .detail(let year):
            if let row = rows.first(where: { $0.gregorian == year }) {
                YearDetailView(
                    row: row,
                    ageDisplayMode: ageDisplayMode,
                    selectedPersonID: selectedPersonID
                )
            }
        case .person:
            PersonSheet { person in
                selectedPersonID = person.id
                ageDisplayMode = .person
                selectedToolbarAction = .person
                pendingToolbarAction = nil
                scroll(to: currentYear)
            }
        case .era:
            EraJumpSheet(
                rows: rows,
                ageDisplayMode: ageDisplayMode,
                birthDate: effectiveBirthDate,
                isAnniversary: isShowingAnniversary,
                initialSelectionID: settings.lastJumpSelectionID,
                initialInput: settings.lastJumpInput
            ) { year in
                // 年号指定でも移動先の行を明示する
                selectedDestinationYear = year
                // 年齢一覧では、どの種別で移動しても「その年に生まれた方の年齢」を
                // 補足するカプセルを出す
                isAgeJumpDestination = ageDisplayMode == .age
                scroll(to: year)
            }
        case .settings(let requestsBirthDateRegistration):
            SettingsView(requestsBirthDateRegistration: requestsBirthDateRegistration)
        }
    }

    private func handleToolbarAction(_ action: MainToolbarAction) {
        // 一覧を切り替えた時点でタップ行の明示を解除する
        tappedYear = nil
        switch action {
        case .age:
            selectedToolbarAction = .age
            pendingToolbarAction = nil
            let previousSortOrder = sortOrder
            ageDisplayMode = .age
            // 一覧ごとに並び順を覚えているため、切り替えで順序が反転することがある。
            // 移動シートを閉じただけの場合に見ていた位置を失わないよう、
            // 反転したときは当年へ寄せ直しておく
            if previousSortOrder != sortOrder {
                scrollRequest = YearScrollRequest(year: currentYear)
            }
            // 年齢だけでなく西暦・元号でも移動できるよう、共通の移動シートを開く
            presentedSheet = .era
        case .personal:
            selectedDestinationYear = nil
            isAgeJumpDestination = false
            if birthYear != nil {
                selectedToolbarAction = .personal
                pendingToolbarAction = nil
                ageDisplayMode = .personal
#if DEBUG
                // 撮影時は設定画面を経由せず、自分一覧の補助表示をすべて有効にする
                SnapshotSetup.enableAuxiliaryDisplaysIfNeeded(settings: settings)
#endif
                scroll(to: currentYear)
            } else {
                // 設定画面から生年月日入力を直接開き、登録が必要な理由を案内する
                pendingToolbarAction = .personal
                presentedSheet = .settings(requestsBirthDateRegistration: true)
            }
        case .person:
            selectedDestinationYear = nil
            isAgeJumpDestination = false
            pendingToolbarAction = .person
            presentedSheet = .person
        }
    }

    /// シートを閉じたときに保留を片付ける。
    ///
    /// onChange(of: birthDate) と onDismiss はどちらが先に走るか決まっていない。
    /// onDismiss が先でも切り替えが失われないよう、ここでも登録の有無を見て
    /// 「自分」一覧へ確定させる。どちらの順序でも結果は同じになる
    private func finishPendingToolbarAction() {
        if pendingToolbarAction == .personal, settings.birthDate != nil {
            switchToPersonalList()
            return
        }
        // 選択せずに閉じた場合は、以前のタブと一覧を保つ
        pendingToolbarAction = nil
    }

    /// 「自分」一覧へ切り替えて保留を解く。二重に呼ばれても同じ結果になる
    private func switchToPersonalList() {
        selectedToolbarAction = .personal
        ageDisplayMode = .personal
        pendingToolbarAction = nil
        scroll(to: currentYear)
    }

    private func scroll(to year: Int) {
        let boundedYear = min(max(year, AppConfig.yearRange.lowerBound), AppConfig.yearRange.upperBound)
        // 移動操作では以前にタップした行の明示を解除する
        tappedYear = nil
        // 同じ年を再度選んだ場合もスクロールを実行する
        scrollRequest = YearScrollRequest(year: boundedYear)
        presentedSheet = nil
    }

    /// 年をまたいで復帰した場合は当年を更新して中央へ移動する
    private func refreshCurrentYear() {
        let refreshedYear = AppConfig.gregorianCalendar.component(.year, from: .now)
        guard currentYear != refreshedYear else { return }
        currentYear = refreshedYear
        scroll(to: refreshedYear)
    }

    /// その年に迎える賀寿。生まれる前の年には出さない
    /// 学齢・賀寿・厄年のいずれかがONなら、該当しない年でも列幅を確保する。
    /// 行ごとに列位置がずれると一覧として読みにくいため
    private var wantsBadgeColumn: Bool {
        settings.showsLongevity || settings.showsSchoolAge || settings.showsUnluckyYear
    }

    /// 実際の幅に対する列の置き方。縮小率・列間・列構成をまとめて持つ。
    /// 行と見出しがこの1つの答えだけを見るので、両者が食い違わない
    private func columnLayout(listWidth: CGFloat) -> YearColumnMetrics.Layout {
        YearColumnMetrics.layout(
            availableWidth: listWidth,
            fontSize: rowFontSize,
            wantsZodiac: settings.showsZodiac,
            wantsNineStar: settings.showsNineStar,
            wantsBadgeColumn: wantsBadgeColumn
        )
    }

    /// 並び順を反転する。西暦・和暦・年齢は同じ1つの並び順なので、
    /// どの列を押しても同じ切り替えになる。
    /// 変わるのは今見ている一覧の分だけで、もう一方の一覧は元の順のまま
    private func toggleSortOrder() {
        // 見ていた年を見失わないよう、反転後も同じ年へ戻す。
        // 直前に注目していた行があればそれを優先する
        let anchorYear = tappedYear ?? selectedDestinationYear ?? currentYear
        settings.toggleYearSortOrder(for: ageDisplayMode)
        scrollRequest = YearScrollRequest(year: anchorYear)
    }

    private func longevity(for year: Int) -> Longevity? {
        guard settings.showsLongevity,
              let age = displayedAge(for: year), 0 <= age else { return nil }
        return Longevity.forActualAge(age)
    }

    /// 九星は年そのものの性質なので、どの年の行でも出す。
    /// 本人の生まれ年だけは、立春の区切りを見て正確な星に差し替える
    private func nineStar(for year: Int) -> NineStar? {
        guard settings.showsNineStar else { return nil }
        // 記念日には生まれ年の概念が無いため、立春区切りの精密判定は行わない
        if !isShowingAnniversary,
           let birthDate = effectiveBirthDate,
           let birthYear = AgeCalculator.birthYear(from: birthDate),
           birthYear == year {
            return NineStar.forBirthDate(birthDate)
        }
        return NineStar.forStarYear(year)
    }

    /// 厄年の判定に使う性別。自分は設定、名簿は選んだ人のものを使う
    private var effectiveGender: Gender {
        switch ageDisplayMode {
        // 年齢一覧は不特定の人を並べたものなので性別が決まらない
        case .age: .unspecified
        case .personal: settings.gender
        case .person: selectedPerson?.gender ?? .unspecified
        }
    }

    /// 学齢の判定に使う生年月日。年齢一覧は特定の人ではないので対象外
    private var effectiveBirthDate: CalendarDay? {
        switch ageDisplayMode {
        case .age: nil
        case .personal: settings.birthDate
        case .person: selectedPerson?.birthDate
        }
    }

    /// その年に在籍する学年
    private func schoolMilestone(for year: Int) -> SchoolMilestone? {
        // 学齢は生年月日の人にだけ意味がある
        guard settings.showsSchoolAge, !isShowingAnniversary,
              let birthDate = effectiveBirthDate else { return nil }
        return SchoolAge.milestone(inYear: year, birthDate: birthDate)
    }

    /// その年の厄年。生まれる前の年には出さない
    private func unluckyYear(for year: Int) -> UnluckyYear? {
        guard settings.showsUnluckyYear,
              effectiveGender != .unspecified,
              let age = displayedAge(for: year), 0 <= age else { return nil }
        return UnluckyYear.forActualAge(age, gender: effectiveGender)
    }

    private func displayedAge(for year: Int) -> Int? {
        // 記念日には年齢の概念が無いため、賀寿・厄年の判定にも使う
        // この関数は記念日選択時に nil を返し、それらを自動的に非表示にする
        guard !isShowingAnniversary else { return nil }
        return AgeCalculator.displayedAge(
            for: year,
            mode: ageDisplayMode,
            birthDate: effectiveBirthDate,
            currentYear: currentYear
        )
    }

    /// 年齢列に表示する値。記念日を選んでいるときだけ周年数を返す
    private func anniversaryCount(for year: Int) -> Int? {
        guard isShowingAnniversary, let startDate = effectiveBirthDate else { return nil }
        return AgeCalculator.anniversaryCount(for: year, startDate: startDate)
    }
}
