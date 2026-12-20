// compose.swift
// fastlane snapshot の画面写真に、言葉と背景を付けて App Store 用の画像を作る
//
// 使い方（リポジトリ直下で）:
//   xcrun swift Scripts/StoreScreenshots/compose.swift [--only ja] [--out フォルダ] [--src フォルダ]
// 入力: fastlane/screenshots/<言語>/<機種>-<カット>.png
// 出力: fastlane/screenshots_store/<言語>/<機種>-<番号><名前>.png
//
// 文字組みは HTML(WebKit) に任せ、書き出しは App Store の指定サイズ・透過なしにそろえる
// 体調メモ・クレメモ・割勘の同名スクリプトが元。見た目は「年輪と和紙」:
// アイコンと同じ斜めグラデの地に金の年輪、和紙の繊維、朱の落款に漢数字（壱〜肆）、明朝の見出し
// 言葉は azukid.com の取扱説明（docs/*/sumpo/Nenrin/nenrin.html の前段）と同じにする

import AppKit
import WebKit

// MARK: - 内容

/// 1枚分の言葉
struct Copy { let tab, title, text: String }

/// 場面（並び順がそのまま App Store の並び順になる）
enum Scene: Int, CaseIterable {
    case birthYear, myself, yearDetail, roster

    var fileName: String { ["01BirthYear", "02Myself", "03YearDetail", "04Roster"][rawValue] }
    /// 地の色（取扱説明の前段と同じ）。小豆・藍・松葉・江戸紫
    var tone: String { ["#9c4842", "#2f4f74", "#3f5f3a", "#5b4476"][rawValue] }
    /// 落款の漢数字
    var seal: String { ["壱", "弐", "参", "肆"][rawValue] }
    /// 端末に映す元画像
    var screen: String { ["01YearList", "02Personal", "03YearDetail", "04Roster"][rawValue] }
    /// 画面の下半分に出るシートを切り抜き、端末の手前に拡大して重ねるか。
    /// 端末は下を切り落とすので、そのままでは名簿シートが見えない
    var liftsSheet: Bool { self == .roster }
}

/// 折り返してよい位置は <wbr> で示す
// BEGIN copies（azukid.com の tools/nenrin_front.py --swift で書き出す。手で直さない）
let copies: [String: [Copy]] = [
    "ja": [
        Copy(tab: "生まれ年", title: "年齢から<wbr>生まれ年が<wbr>すぐ分かる", text: "西暦・和暦・年齢を1行に。<wbr>「昭和47年生まれは<wbr>今何歳？」も<wbr>「48歳は<wbr>何年生まれ？」も<wbr>同じ一覧で引けます"),
        Copy(tab: "自分", title: "干支も厄年も<wbr>長寿祝いも", text: "生年月日を入れると、<wbr>その年の自分の年齢に<wbr>干支・九星・厄年・還暦などの<wbr>節目を添えます"),
        Copy(tab: "年の詳細", title: "その年の<wbr>六曜と月齢", text: "行をタップすると<wbr>その年のカレンダー。<wbr>大安や満月が<wbr>ひと目で分かり、<wbr>年ごとに<wbr>メモも残せます"),
        Copy(tab: "名簿", title: "家族の誕生日と<wbr>記念日も", text: "名簿から選ぶと、<wbr>その人の年齢や<wbr>結婚記念日の<wbr>何周年かを<wbr>一覧に表示します"),
    ],
    "en-US": [
        Copy(tab: "Birth year", title: "From age to birth year", text: "Western year, Japanese era and age on one line. “How old is someone born in 昭和47?” and “When was a 48-year-old born?” come from the same list."),
        Copy(tab: "Myself", title: "Zodiac and milestone years", text: "Enter your birth date to see your age in every year, with the zodiac, nine star, 厄年 unlucky years and 還暦-style longevity celebrations."),
        Copy(tab: "Year detail", title: "Rokuyo and moon, year by year", text: "Tap a row to open that year’s calendar. Lucky 大安 days and full moons stand out, and you can keep a note for each year."),
        Copy(tab: "Roster", title: "Family birthdays and anniversaries", text: "Pick someone from the roster to see their age each year — or, for a wedding anniversary, which year it marks."),
    ],
]
// END copies

/// 機種ごとの大きさと配置（数値は書き出し画像のピクセル）
struct Device {
    let name: String
    let width, height: Int
    let pad, seal, tab, title, body: Int  // 余白と文字の大きさ
    let textHeight: Int                   // 文字部分の最低の高さ（全場面で端末の位置をそろえる）
    let screenWidth, bezel, radius: Int   // 端末の幅・縁の太さ・角丸
    /// この機種の画面写真がまだ無いときに代わりに使う機種
    var fallback: String? = nil
}

let devices = [
    Device(name: "iPhone 17 Pro Max", width: 1320, height: 2868,
           pad: 96, seal: 104, tab: 54, title: 112, body: 52, textHeight: 900,
           screenWidth: 1080, bezel: 24, radius: 150),
    Device(name: "iPad Pro 13-inch (M5)", width: 2064, height: 2752,
           pad: 150, seal: 126, tab: 64, title: 146, body: 64, textHeight: 1000,
           screenWidth: 1600, bezel: 36, radius: 90),
    // 縦が短いので文字を小さめにし、端末の下は切り落とす
    Device(name: "iPhone Duo", width: 1398, height: 2034,
           pad: 90, seal: 84, tab: 44, title: 92, body: 42, textHeight: 690,
           screenWidth: 1060, bezel: 24, radius: 110,
           fallback: "iPhone 17 Pro Max"),
]

// MARK: - 引数

func option(_ name: String) -> String? {
    guard let i = CommandLine.arguments.firstIndex(of: name),
          i + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[i + 1]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let source = option("--src").map { URL(fileURLWithPath: $0) }
    ?? root.appendingPathComponent("fastlane/screenshots")
let output = option("--out").map { URL(fileURLWithPath: $0) }
    ?? root.appendingPathComponent("fastlane/screenshots_store")
let locales = option("--only").map { [$0] } ?? ["ja", "en-US"]
let work = FileManager.default.temporaryDirectory
    .appendingPathComponent("store-screenshots-\(ProcessInfo.processInfo.processIdentifier)")
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

// MARK: - 画像

func loadImage(_ url: URL) -> CGImage {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        fail("画像がありません: \(url.path)\n先に fastlane screenshots を実行してください")
    }
    return image
}

func writePNG(_ image: CGImage, _ url: URL) {
    guard let dst = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fail("書き出せません: \(url.path)")
    }
    CGImageDestinationAddImage(dst, image, nil)
    guard CGImageDestinationFinalize(dst) else { fail("書き出せません: \(url.path)") }
}

/// 透過なしの決まった大きさへ描き直す
func flatten(_ image: CGImage, width: Int, height: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

/// 元の画面写真。この機種の分が無ければ代わりの機種の分を使う（一度だけ知らせる）
var warned = Set<String>()
func shot(_ name: String, _ d: Device, _ locale: String) -> URL {
    let own = source.appendingPathComponent("\(locale)/\(d.name)-\(name).png")
    guard let other = d.fallback, !FileManager.default.fileExists(atPath: own.path) else { return own }
    if warned.insert("\(locale) \(d.name)").inserted {
        print("注意: \(locale) の \(d.name) の画面写真が無いので \(other) の分で代用します")
    }
    return source.appendingPathComponent("\(locale)/\(other)-\(name).png")
}

/// 名簿シートを切り抜く。シートの地（和紙の地色に上端だけ藍を重ねたもの）が
/// 横の3か所のうち2か所に現れる所を上端とし、下端は最後の紙色の行（名簿の枠）の少し下。
/// 各行でシートの区間だけを残し、外側（暗くなった後ろの一覧・角丸の外）は透明にする。
/// 戻り値は書き出した大きさ
func writeSheet(_ url: URL, to dst: URL) -> (width: Int, height: Int) {
    let image = loadImage(url)
    let w = image.width, h = image.height
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let px = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
    // ビットマップのメモリは上の行から並ぶ
    func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
        let i = (y * w + x) * 4
        return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]))
    }
    // シートの地。和紙の地色（250,245,235）に、上端だけ藍（32,85,121）を半透明で重ねている
    // （WashiBackground.paperColor と sheetTopGradient）。藍の混ざり具合を赤から逆算し、
    // 緑と青がその混ざり具合の色に合うかで見分ける。暗くなった後ろの一覧は合わない
    func isSheet(_ c: (Int, Int, Int)) -> Bool {
        let t = Double(250 - c.0) / 218
        guard -0.03 <= t, t <= 0.5 else { return false }
        return abs(Double(c.1) - (245 - 160 * t)) < 6 && abs(Double(c.2) - (235 - 114 * t)) < 6
    }
    // 名簿の枠（一覧と同じ紙の色 255,254,250、または白）
    func white(_ c: (Int, Int, Int)) -> Bool { c.0 > 252 && c.1 > 251 && c.2 > 246 }
    func bright(_ c: (Int, Int, Int)) -> Bool { min(c.0, c.1, c.2) > 225 || isSheet(c) }
    let cx = w / 2
    // 中央の列は見出しの文字にかかるので、横の3か所のうち2か所で見る。
    // iPhone Duo ではシートが画面の上端から始まるので、上端から探す
    let probes = [w * 3 / 10, cx, w * 7 / 10]
    guard let top = (0 ..< h).first(where: { y in probes.filter { isSheet(rgb($0, y)) }.count >= 2 }),
          let lastWhite = (top ..< h).reversed().first(where: { white(rgb(cx, $0)) })
    else { fail("名簿シートが見つかりません: \(url.path)") }
    // 横の端は、上端から名簿の枠の下までの各行で、中央から外へ明るい区間をたどった一番広い所。
    // 角丸の行だけで測ると狭くなる
    var left = cx, right = cx
    for y in stride(from: top, to: lastWhite, by: 4) where bright(rgb(cx, y)) {
        let l = (0 ..< cx).reversed().first(where: { !bright(rgb($0, y)) }).map { $0 + 1 } ?? 0
        let r = (cx ..< w).first(where: { !bright(rgb($0, y)) }) ?? w
        left = min(left, l); right = max(right, r)
    }
    let bottom = min(h, lastWhite + (right - left) / 25)
    let cw = right - left, ch = bottom - top
    guard 0 < cw, 0 < ch else { fail("名簿シートを切り抜けません: \(url.path)") }
    let out = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let op = out.data!.bindMemory(to: UInt8.self, capacity: cw * ch * 4)
    for y in 0 ..< ch {
        let sy = top + y
        // この行でシートが占める区間（角丸の行では狭くなる）
        let l = (left ..< right).first(where: { bright(rgb($0, sy)) }) ?? right
        let r = (left ..< right).reversed().first(where: { bright(rgb($0, sy)) }) ?? left
        guard l <= r else { continue }
        for x in l ... r {
            let (cr, cg, cb) = rgb(x, sy)
            let o = (y * cw + (x - left)) * 4
            op[o] = UInt8(cr); op[o + 1] = UInt8(cg); op[o + 2] = UInt8(cb); op[o + 3] = 255
        }
    }
    writePNG(out.makeImage()!, dst)
    return (cw, ch)
}

/// 和紙の繊維。横に寝た細い筋をノイズで作り、白く薄く重ねる
let washi = """
<svg xmlns='http://www.w3.org/2000/svg' width='900' height='900'>\
<filter id='f'><feTurbulence type='fractalNoise' baseFrequency='.035 .22' numOctaves='2' seed='9' stitchTiles='stitch'/>\
<feColorMatrix values='0 0 0 0 1  0 0 0 0 .96  0 0 0 0 .88  0 0 0 3.2 -2.05'/></filter>\
<rect width='100%' height='100%' filter='url(%23f)'/></svg>
"""

/// アイコンと同じ3本の金の年輪。内側ほど薄い
func rings(_ d: Device) -> String {
    let w = d.width, h = d.height
    let cx = w / 2, cy = d.textHeight + (h - d.textHeight) / 3
    let base = Double(w) * 0.62
    let lines = [(0.0, 0.16), (0.17, 0.26), (0.34, 0.38)].map { step, opacity in
        let r = Int(base * (1 + step))
        let stroke = max(8, w / 120)
        return "<circle cx='\(cx)' cy='\(cy)' r='\(r)' stroke-width='\(stroke)' opacity='\(opacity)'/>"
    }.joined()
    return """
    <svg class="rings" width="\(w)" height="\(h)" viewBox="0 0 \(w) \(h)">
      <defs><linearGradient id="ring" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" stop-color="#e0c58a"/><stop offset=".55" stop-color="#cfae68"/>
        <stop offset="1" stop-color="#b8934c"/></linearGradient></defs>
      <g fill="none" stroke="url(#ring)">\(lines)</g>
    </svg>
    """
}

// MARK: - HTML

func html(_ scene: Scene, _ d: Device, _ locale: String) -> String {
    let copy = copies[locale]![scene.rawValue]
    // 別ボリュームの画像は WebKit が読めないことがあるので、作業フォルダへ写す
    let file = "\(locale)-\(d.width)-\(scene.rawValue).png"
    writePNG(loadImage(shot(scene.screen, d, locale)), work.appendingPathComponent(file))
    // ラテン文字の言語は見出しが長いので、1行に収まりやすい大きさにする
    let latin = locale != "ja"
    let title = latin ? Int(Double(d.title) * 0.8) : d.title
    let serif = latin
        ? "\"Baskerville\", \"Hiragino Mincho ProN\", serif"
        : "\"Hiragino Mincho ProN\", serif"
    let washiURL = "data:image/svg+xml;utf8," + washi.replacingOccurrences(of: "\n", with: "")
    // 名簿はシートを切り抜き、端末の手前に拡大して重ねる（下端から少し上げて置く）
    var sheetHTML = "", sheetCSS = ""
    if scene.liftsSheet {
        let sheetFile = "\(locale)-\(d.width)-sheet.png"
        let size = writeSheet(shot(scene.screen, d, locale), to: work.appendingPathComponent(sheetFile))
        let room = Double(d.height - d.textHeight - d.pad * 2)
        let width = min(Double(d.width) * 0.88, room * Double(size.width) / Double(size.height))
        sheetHTML = "<div class=\"sheet\"><img src=\"\(sheetFile)\"></div>"
        sheetCSS = """
        .sheet { position: absolute; z-index: 2; left: 50%; bottom: \(d.pad)px;
                 width: \(Int(width))px; margin-left: -\(Int(width / 2))px; transform: rotate(-2deg);
                 filter: drop-shadow(0 0 \(max(3, d.bezel / 6))px rgba(207,174,104,.9))
                         drop-shadow(0 30px 60px rgba(0,0,0,.55)); }
        .sheet img { border-radius: 0 0 \(d.radius / 2)px \(d.radius / 2)px; }
        """
    }
    return """
    <!DOCTYPE html><html lang="\(locale)"><meta charset="utf-8"><style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body { width: \(d.width)px; height: \(d.height)px; overflow: hidden; }
    /* アイコンと同じ斜めのグラデ。色は場面ごとに替え、右下ほど暗くする */
    body {
      --tone: \(scene.tone);
      --gold: linear-gradient(180deg, #fff6d8 0%, #f6dfa2 35%, #e8c87e 65%, #c9a04a 100%);
      position: relative;
      font-family: -apple-system, "Hiragino Sans", sans-serif;
      color: #fbf3e4; text-align: center;
      background:
        url("\(washiURL)") 0 0 / 900px 900px,
        linear-gradient(160deg,
          color-mix(in srgb, var(--tone) 78%, #fff 22%) 0%,
          var(--tone) 45%,
          color-mix(in srgb, var(--tone) 55%, #000 45%) 100%);
      word-break: keep-all; overflow-wrap: anywhere;
    }
    .rings { position: absolute; left: 0; top: 0; z-index: 0; }
    .text { position: relative; z-index: 1; min-height: \(d.textHeight)px;
            padding: \(Int(Double(d.pad) * 0.95))px \(d.pad)px \(Int(Double(d.pad) * 0.45))px; }
    /* 朱の落款に漢数字、その横に画面名 */
    .head { display: inline-flex; align-items: center; gap: \(d.seal / 4)px; }
    .seal {
      width: \(d.seal)px; height: \(d.seal)px; display: grid; place-items: center;
      border-radius: \(d.seal / 7)px; background: #c4382c; color: #fff4e8;
      font: 600 \(Int(Double(d.seal) * 0.62))px "Hiragino Mincho ProN", serif;
      box-shadow: inset 0 0 0 \(max(3, d.seal / 22))px #c4382c,
                  inset 0 0 0 \(max(5, d.seal / 13))px rgba(255,244,232,.85),
                  0 \(d.seal / 12)px \(d.seal / 5)px rgba(0,0,0,.35);
      transform: rotate(-4deg);
    }
    .tab { font: 600 \(d.tab)px \(serif); letter-spacing: .08em; color: #f6dfa2;
           padding-bottom: .12em; border-bottom: \(max(3, d.tab / 16))px solid rgba(232,200,126,.7); }
    h1 { margin-top: .42em; font: 600 \(title)px/1.22 \(serif); text-wrap: balance;
         background: var(--gold); -webkit-background-clip: text; background-clip: text; color: transparent;
         filter: drop-shadow(0 4px 10px rgba(0,0,0,.45)); }
    p { margin-top: .6em; font-size: \(d.body)px; font-weight: 600; line-height: 1.5; color: #f3e6d0;
        text-wrap: balance; text-shadow: 0 2px 8px rgba(0,0,0,.5); }
    main { position: relative; z-index: 1; }
    img { display: block; width: 100%; }
    /* 端末は黒い縁に金の細い輪 */
    .screen {
      width: \(d.screenWidth)px; margin: 0 auto; overflow: hidden; background: #000;
      border: \(d.bezel)px solid #1d1d1f; border-radius: \(d.radius)px;
      box-shadow: 0 0 0 \(max(4, d.bezel / 4))px #cfae68, 0 40px 90px rgba(0,0,0,.55);
    }
    \(sheetCSS)
    </style><body>
    \(rings(d))
    <div class="text">
      <div class="head"><span class="seal">\(scene.seal)</span><span class="tab">\(copy.tab)</span></div>
      <h1>\(copy.title)</h1><p>\(copy.text)</p>
    </div>
    <main><div class="screen"><img src="\(file)"></div></main>
    \(sheetHTML)
    </body></html>
    """
}

// MARK: - 書き出し

/// 1枚ずつ順に読み込んで撮る
final class Renderer: NSObject, WKNavigationDelegate {
    private var jobs: [(Scene, Device, String)] = []
    private let web = WKWebView(frame: .zero)
    private var count = 0

    override init() {
        super.init()
        web.navigationDelegate = self
        for locale in locales {
            guard copies[locale] != nil else { fail("未対応の言語です: \(locale)") }
            for d in devices { for s in Scene.allCases { jobs.append((s, d, locale)) } }
        }
    }

    func next() {
        guard let (scene, d, locale) = jobs.first else {
            try? FileManager.default.removeItem(at: work)
            print("\(count) 枚を書き出しました: \(output.path)")
            exit(0)
        }
        web.setFrameSize(NSSize(width: d.width, height: d.height))
        let page = work.appendingPathComponent("page.html")
        try! html(scene, d, locale).write(to: page, atomically: true, encoding: .utf8)
        web.loadFileURL(page, allowingReadAccessTo: work)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let (scene, d, locale) = jobs.removeFirst()
        // 文字が想定より高いと端末の位置がずれるので知らせる。画像の読み込み漏れは失敗にする
        let js = """
        [[...document.images].every(i => i.complete && 0 < i.naturalWidth),
         document.querySelector('.text').offsetHeight]
        """
        webView.evaluateJavaScript(js) { result, _ in
            let values = result as? [Any] ?? []
            guard values.first as? Bool == true else { fail("画像を読み込めません: \(locale) \(d.name) \(scene.fileName)") }
            if let height = values.last as? Int, d.textHeight < height {
                print("注意: 文字が \(height - d.textHeight)px はみ出して端末が下がります: \(locale) \(d.name) \(scene.fileName)")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                webView.takeSnapshot(with: nil) { image, error in
                    guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                        fail("撮影に失敗しました: \(String(describing: error))")
                    }
                    let dir = output.appendingPathComponent(locale)
                    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    writePNG(flatten(cg, width: d.width, height: d.height),
                             dir.appendingPathComponent("\(d.name)-\(scene.fileName).png"))
                    self.count += 1
                    self.next()
                }
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let renderer = Renderer()
renderer.next()
app.run()
