// 表示方法と生年月日を変更する設定画面

import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    // 設定から現在のプランを確認・変更する
    @Environment(UsagePlanStore.self) private var plans
    @State private var showsPlans = false
    @State private var isEditingBirthDate: Bool
    @State private var showsBirthDateRegistrationPrompt: Bool
    /// 開いているプルダウン。同時に開くのは1つだけにする
    @State private var expandedDropdown: SettingsDropdownKind?

    init(requestsBirthDateRegistration: Bool = false) {
        // 「自分」から開いた場合は生年月日入力と案内をすぐに表示する
        _isEditingBirthDate = State(initialValue: requestsBirthDateRegistration)
        _showsBirthDateRegistrationPrompt = State(initialValue: requestsBirthDateRegistration)
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }

    private var sheetColorScheme: ColorScheme? {
        settings.appearanceMode.colorScheme ?? colorScheme
    }

    private var birthDateText: String {
        guard let birthDate = settings.birthDate else { return "未設定" }
        return String(format: "%04d/%02d/%02d", birthDate.year, birthDate.month, birthDate.day)
    }

    /// 訳文の [..](...) で作ったリンクに下線を付け、押せることを分かるようにする
    private static func underlinedLinks(_ source: AttributedString) -> AttributedString {
        var text = source
        for run in text.runs where run.link != nil {
            text[run.range].underlineStyle = .single
        }
        return text
    }

    /// 見出し＋プルダウンの1行。幅が足りなければ2段組みへ自動で切り替わる
    private func dropdownRow<Option: CaseIterable & Hashable & Identifiable, Label: View>(
        _ title: LocalizedStringKey,
        help: LocalizedStringResource,
        kind: SettingsDropdownKind,
        selection: Binding<Option>,
        @ViewBuilder label: @escaping (Option) -> Label
    ) -> some View where Option.AllCases == [Option] {
        AZAdaptiveControlRow {
            // 設定項目の説明は見出しの右に集約する
            HStack(alignment: .center, spacing: 4) {
                Text(title)
                // ヘルプを開いても対象が分かるように見出しを引き継ぐ
                BeginnerHelpBanner(help, title: Text(title))
            }
        } control: {
            // 幅は最長の候補（en の「Extra Large」「Unspecified」）に合わせて全項目でそろえる
            AZDropdownPicker(
                options: Option.allCases,
                selection: selection,
                isExpanded: dropdownBinding(kind),
                minWidth: 130
            ) { option in
                label(option)
            }
        }
    }

    private func dropdownBinding(_ kind: SettingsDropdownKind) -> Binding<Bool> {
        Binding(
            get: { expandedDropdown == kind },
            set: { isExpanded in
                if isExpanded {
                    expandedDropdown = kind
                } else if expandedDropdown == kind {
                    expandedDropdown = nil
                }
            }
        )
    }

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    Button { showsPlans = true } label: {
                        HStack {
                            Text("利用プラン").foregroundStyle(Color.nenrinInk)
                            Spacer()
                            Text(plans.plan.title)
                            Image(systemName: "chevron.forward").font(.footnote)
                        }
                    }
                }

                Section {
                    dropdownRow(
                        "表示モード",
                        help: "初心者を選ぶと、ボタンの名前や一覧の見方といった説明が画面に表示されます。操作に慣れたら達人に切り替えると、説明が消えて一覧を広く使えます。",
                        kind: .displayMode,
                        selection: $settings.displayMode
                    ) { mode in
                        Text(mode.title)
                    }

                    // 自動の場合は設定アプリ内の変更手順を示す
                    if settings.keepsFontScaleChoices {
                        VStack(alignment: .trailing, spacing: 4) {
                            dropdownRow(
                                "文字サイズ",
                                help: "「自動」は端末の文字サイズに合わせます。設定アプリの「アクセシビリティ」＞「画面表示とテキストサイズ」＞「さらに大きな文字」で調整できます。標準・大・特大を選ぶと、アプリ内の文字サイズが固定されます。",
                                kind: .fontScale,
                                selection: $settings.fontScale
                            ) { scale in
                                Text(scale.title)
                            }

                            // 自動にしても次回起動までは選択肢が残るので、次回からの変更先を伝える
                            if settings.fontScale.followsSystem {
                                Text(Self.underlinedLinks(AttributedString(localized: "次回からは[設定アプリ](app-settings:) ＞ アクセシビリティ ＞ 画面表示とテキストサイズ で変更できます")))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    } else {
                        // 設定の経路は見出しの下で折り返して表示する
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Text("文字サイズ")
                                BeginnerHelpBanner("設定アプリのトップに戻り、「アクセシビリティ」＞「画面表示とテキストサイズ」＞「さらに大きな文字」で調整できます。", title: Text("文字サイズ"))
                            }
                            // リンクは設定アプリのNenrinのページを開く
                            Text(Self.underlinedLinks(AttributedString(localized: "[設定アプリ](app-settings:) ＞ アクセシビリティ ＞ 画面表示とテキストサイズ で変更できます")))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    dropdownRow(
                        "外観モード",
                        help: "画面の明るさの見た目を決めます。自動を選ぶと、iPhone本体のライトモード・ダークモードの設定に合わせて変わります。ライトまたはダークを選ぶと、端末の設定に関わらずその見た目に固定されます。",
                        kind: .appearance,
                        selection: $settings.appearanceMode
                    ) { mode in
                        Text(mode.title)
                    }

                    Toggle(isOn: $settings.showsTraditionalAge) {
                        HStack(alignment: .center, spacing: 4) {
                            Text("数え年を表示する")
                            BeginnerHelpBanner("一覧の年齢は満年齢（誕生日ごとに1つ増える、現在ふつうに使われている数え方）で表示します。オンにすると、年の詳細などに数え年も添えます。数え年は生まれた時点で1歳とし、以後は元日ごとに1つ増える昔ながらの数え方で、年内では満年齢より1つ多くなります。還暦や喜寿などの長寿祝い、厄年は、もともと数え年で見るものです。", title: Text("数え年を表示する"))
                        }
                    }
                    .accessibilityIdentifier("toggle.traditionalAge")
                }

                Section {
                    Button {
                        isEditingBirthDate = true
                    } label: {
                        AZAdaptiveControlRow {
                            HStack(alignment: .center, spacing: 4) {
                                Text("自分の生年月日")
                                    .foregroundStyle(Color(.label))
                                BeginnerHelpBanner("ここに自分の生年月日を登録すると、「自分」の一覧で各年に自分が何歳になるかが表示されます。生まれた年には目印が付きます。", title: Text("自分の生年月日"))
                            }
                        } control: {
                            Text(birthDateText)
                                .font(.body.monospacedDigit())
                                .lineLimit(1)
                                .foregroundStyle(settings.birthDate == nil ? Color(.tertiaryLabel) : .secondary)
                        }
                    }
                    if settings.birthDateNeedsConfirmation {
                        // 以前の版の日時から年月日を言い切れなかった。保存し直すと確定する
                        Label("生年月日を確認して、保存し直してください", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }

                    dropdownRow(
                        "自分の性別",
                        help: """
                        「自分」の一覧で厄年を表示するために使います。「未指定」を選ぶと厄年は表示されません。

                        「生まれ年」の一覧は特定の方を示すものではないため、厄年は表示されません。名簿の方の厄年は、名簿でその方に性別を設定すると表示されます。

                        【厄年の数え方】
                        厄年は、人生の中で災いに遭いやすいとされる年齢です。数え年で見るのが基本で、本厄の前後1年をそれぞれ前厄・後厄と呼びます。

                        男性は25歳・42歳・61歳、女性は19歳・33歳・37歳・61歳が本厄にあたります（いずれも数え年）。男性の42歳と女性の33歳はとくに「大厄」と呼ばれます。

                        年齢や数え方は神社や地域によって異なる場合があります。目安としてご覧ください。
                        """,
                        kind: .gender,
                        selection: $settings.gender
                    ) { gender in
                        Text(gender.title)
                    }

                    Toggle(isOn: $settings.showsMemo) {
                        HStack(alignment: .center, spacing: 4) {
                            Text("メモを表示")
                            BeginnerHelpBanner("オンにすると、一覧と年の詳細にメモが表示されます。メモは「自分」と名簿の方それぞれに分かれて保存され、選んでいる方のメモだけが表示されます。オフにするとどの一覧でもメモが隠れます。", title: Text("メモを表示"))
                        }
                    }

                }

                Section("一覧に表示する") {
                    // 年の行を残したまま、負の値だけを表示対象に戻す
                    Toggle(isOn: $settings.showsNegativeAges) {
                        HStack(spacing: 4) {
                            Text("マイナスの年齢・周年")
                            BeginnerHelpBanner("生まれる前や記念日より前の年も、年齢や周年をマイナスで表示します。オフでも年の詳細やメモは開けます。", title: Text("マイナスの年齢・周年"))
                        }
                    }
                    .accessibilityIdentifier("toggle.negativeAges")

                    // 一覧に出す十二支の表記を他の表示設定と同じ操作で選ぶ
                    dropdownRow(
                        "干支",
                        help: "年表の干支は、絵文字のみ（🐴）、漢字のみ（午）、両方（🐴 午）、非表示から選べます。年の詳細ではどの設定でも干支を確認できます。",
                        kind: .zodiac,
                        selection: $settings.zodiacDisplay
                    ) { display in
                        Text(display.title)
                    }
                    .accessibilityIdentifier("picker.zodiac")

                    Toggle(isOn: $settings.showsNineStar) {
                        HStack(alignment: .center, spacing: 4) {
                            Text("九星")
                            BeginnerHelpBanner("一覧に九星気学の本命星を表示します。", title: Text("九星"))
                        }
                    }
                    .accessibilityIdentifier("toggle.nineStar")

                    Toggle(isOn: $settings.showsSchoolAge) {
                        HStack(alignment: .center, spacing: 4) {
                            Text("入学・卒業")
                            BeginnerHelpBanner("生年月日をもとに、小学1年から大学4年までの学年を一覧に表示します。", title: Text("入学・卒業"))
                        }
                    }
                    .accessibilityIdentifier("toggle.schoolAge")

                    Toggle(isOn: $settings.showsLongevity) {
                        HStack(alignment: .center, spacing: 4) {
                            Text("長寿祝い")
                            BeginnerHelpBanner("一覧に還暦、古希、喜寿などの長寿祝いを表示します。", title: Text("長寿祝い"))
                        }
                    }
                    .accessibilityIdentifier("toggle.longevity")

                    Toggle(isOn: $settings.showsUnluckyYear) {
                        HStack(alignment: .center, spacing: 4) {
                            Text("厄年")
                            BeginnerHelpBanner("一覧に前厄・本厄・後厄を表示します。性別が未指定の場合は表示されません。", title: Text("厄年"))
                        }
                    }
                    .accessibilityIdentifier("toggle.unluckyYear")

                }

                BackupSection()

                Section {
                    Button("取扱説明") {
                        // 端末の言語に合わせて取扱説明の言語を切り替える
                        let locale = Locale.current.language.languageCode?.identifier == "ja" ? "jp" : "en"
                        if let url = URL(string: "https://docs.azukid.com/\(locale)/sumpo/Nenrin/nenrin.html") {
                            openURL(url)
                        }
                    }

                    Button {
                        // requestReview は表示可否を OS が決めるため、押しても
                        // 何も起きないことがある。ボタンからは App Store を直接開く
                        if let url = AppConfig.reviewURL {
                            openURL(url)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("アプリを評価する")
                            // 要望や提案もレビューへ記入できることを案内する
                            Text("ご要望やご提案もぜひお聞かせください。今後の新機能や改善を検討する際の参考にさせていただきます。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                    }
                }

                Section {
                    HStack {
                        Spacer()
                        Text(versionText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }
                }
            }
            .washiSheet()
            .nenrinTitle(Text("設定"))
            .toolbar {
                // 閉じるボタンは全シートで左上にそろえる
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton { dismiss() }
                }
            }
            .sheet(isPresented: $showsPlans) {
                UsagePlanSheet().appAppearance(colorScheme: sheetColorScheme)
            }
            .sheet(isPresented: $isEditingBirthDate) {
                BirthDateInputSheet(title: "生年月日", birthDate: settings.birthDate) { newValue in
                    settings.birthDate = newValue
                    return true
                }
                .appAppearance(colorScheme: sheetColorScheme)
                .alert("自分の生年月日を登録してください", isPresented: $showsBirthDateRegistrationPrompt) {
                    Button("OK") {}
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

private enum SettingsDropdownKind {
    case displayMode
    case fontScale
    case appearance
    case gender
    case zodiac
}
