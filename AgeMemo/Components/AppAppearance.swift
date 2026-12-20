// シートへ外観と文字サイズの設定を引き継ぐ

import SwiftUI

extension Color {
    /// 明るい藍色の文字と区別し、白抜きの背景には夜間も濃い藍を使う
    static let nenrinIndigo = Color(red: 0.125, green: 0.333, blue: 0.475)

    /// 一覧の数字を追いやすい、色味を抑えた墨色
    static let nenrinInk = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.88, green: 0.87, blue: 0.84, alpha: 1)
            : UIColor(red: 0.14, green: 0.17, blue: 0.19, alpha: 1)
    })

    /// 罫線の多い一覧には繊維を入れず、紙の地色だけを薄く残す
    static let nenrinPage = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.105, green: 0.11, blue: 0.115, alpha: 1)
            : UIColor(red: 1, green: 0.995, blue: 0.98, alpha: 1)
    })

    /// 年輪と生年・記念日の目印を同じ金茶で結ぶ
    static let nenrinGold = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.87, green: 0.74, blue: 0.47, alpha: 1)
            : UIColor(red: 0.59, green: 0.41, blue: 0.16, alpha: 1)
    })
}

private struct AppAppearance: ViewModifier {
    @Environment(AppSettings.self) private var settings
    let colorScheme: ColorScheme?

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(colorScheme)
            .dynamicTypeSize(settings.fontScale.dynamicTypeSizeRange)
            // 背後の一覧は数字が密なため、既定のブラーだと透けて読みにくい。
            // .background は環境によって半透明扱いになるため不透過色を明示する
            .presentationBackground(Color(.systemBackground))
    }
}

extension View {
    /// シートは別ウインドウ層に出るため、外観と文字サイズを明示的に引き継ぐ。
    ///
    /// `colorScheme` には呼び出し元（シートを出す側）で解決した配色を渡す。
    /// 「自動」を nil のまま渡すとシートには直前の明示値が残って追随しないため、
    /// 親画面の環境値（＝すでにシステム設定へ解決済み）で埋めておく必要がある
    func appAppearance(colorScheme: ColorScheme?) -> some View {
        modifier(AppAppearance(colorScheme: colorScheme))
    }
}
