# App Store スクリーンショットの自動撮影・アップロード（Nenrin / 和暦年齢メモ）

`fastlane snapshot` でシミュレータからスクショを自動撮影し、言葉と背景を付けた画像に合成してから
`deliver` でアップロードします。
撮影は **ja / en-US × iPhone 17 Pro Max / iPad Pro 13-inch (M5) / iPhone Duo** の 4 カット。

---

## 撮影カット

UITest ターゲット `NenrinUITests` の `testTakeScreenshots` が撮ります。

| | 内容 |
|---|---|
| 01YearList | 主画面（年齢）1963年へ移動 |
| 02Personal | 1963年9月1日生まれの自分一覧で当年を表示 |
| 03YearDetail | 自分一覧の1963年詳細 |
| 04Roster | 名簿シート（誕生日の3人と結婚記念日） |

iPhone Duo は閉じた状態で起動するので外側画面（1398×2034）のカットになります。
Xcode 27.2 の iOS 27.2 ランタイムが必要です。撮るまでは合成が iPhone 17 Pro Max の画面で代用し「注意:」を出します。

撮影用の状態（生年月日・名簿・文字サイズ・補助表示）は、アプリ側の
`SnapshotSetup`（`#if DEBUG`）が起動引数 `-FASTLANE_SNAPSHOT` を見て用意します。
UI 操作でテンキー入力や設定トグルを叩かせると壊れやすいためです。

---

## App Store 用の合成（年輪と和紙）

`Scripts/StoreScreenshots/compose.swift`（AppKit＋WebKit、追加ライブラリ不要）が、撮影した画面に
朱の落款（壱〜肆）・画面名・明朝の見出し・説明を付け、アイコンと同じ斜めグラデの地に金の年輪と
和紙の繊維を敷いた画像を `fastlane/screenshots_store/` に書き出します。

| 場面 | 地の色 | 元のカット |
|---|---|---|
| 01BirthYear 生まれ年 | 小豆 `#9c4842` | 01YearList |
| 02Myself 自分 | 藍 `#2f4f74` | 02Personal |
| 03YearDetail 年の詳細 | 松葉 `#3f5f3a` | 03YearDetail |
| 04Roster 名簿 | 江戸紫 `#5b4476` | 04Roster |

名簿は画面の下半分にシートが出るため、端末の下を切り落とすと見えません。シートの地色（242,242,247）を手がかりに
シートだけ切り抜き、端末の手前に拡大して重ねます（`writeSheet`）。取扱説明のカードも同じです（`roster-sheet.webp`）。

4場面 × 3機種 × 2言語 = **24枚**。App Store へ送るのはこちらです（素の画面は送りません）。

言葉は azukid.com の取扱説明の前段と同じものを使います。**言葉の表は azukid.com の
`tools/nenrin_front.py` だけ**にあり、`copies` は次で書き出します（手で直さない）。

```bash
cd /Volumes/usb256/GitWork/azukid.com
python3 tools/nenrin_front.py --swift /Volumes/usb256/GitWork/AgeMemo/Scripts/StoreScreenshots/compose.swift
```

撮り直したら取扱説明の画像も `python3 tools/nenrin_shots.py`（azukid.com）で作り直します。

---

## コマンド

```bash
cd /Volumes/usb256/GitWork/AgeMemo

fastlane screenshots            # 撮影 → 合成（fastlane/screenshots/ と screenshots_store/ へ出力）
fastlane compose_screenshots    # 合成のみ（撮影済みの画面から作り直す）
fastlane upload_screenshots     # screenshots_store の24枚を ASC へ反映（撮影しない）
fastlane screenshots_and_upload # 撮影 → 合成 → アップロード
```

実行前に `fastlane/.env` と `.p8` の配置が必要です（どちらもコミット禁止）。

---

## ハマりどころ

### 1. `xcode-select` が CommandLineTools を指していると動かない

```
Could not determine installed iOS SDK version.
```

`xcodebuild` が使えないためです。Xcode を指すよう切り替えます。

```bash
sudo xcode-select -s /Volumes/usb2G/Applications/Xcode26.6.app/Contents/Developer
xcodebuild -showsdks   # iOS SDK が並べば OK
```

### 2. 撮影中にアプリを再起動してはいけない

USB 上の Xcode + シミュレータでは、2回目の `launch()` がクローン起動になり
`RequestDenied` / `launch-failed` で**必ず**失敗します（体調メモでも同じ事象）。

```
RUN_DESTINATION_DEVICE_NAME = "Clone 2 of iPhone 17 Pro Max"
BSErrorCodeDescription = RequestDenied
```

UITest 内での `app.launch()` は 1 回だけにし、状態の切り替えはアプリ内の操作で行います。
`concurrent_simulators(false)` と `number_of_retries(3)` も同じ環境対策です。
`derived_data_path` の固定は使いません（体調メモで失敗を実証済み）。

### 3. アップロードすると画像が重複する（2026-09-01 実例）

**症状**：ASC 側で全削除してから `upload_screenshots` しても、各カットが 2 枚ずつ登録される。

**原因**：`overwrite_screenshots: true` は**実行の冒頭で既存を消すだけ**です。
その後、deliver は「アップロード → 数秒後に ASC 側へ反映されたか照合」を行いますが、
ASC の画像処理が非同期のため、照合時点でまだ API に現れないことがあります。
deliver はこれを失敗と判断し、**同一実行内でもう一度アップロード**します。
このリトライ分は冒頭の削除の対象外なので、二重に登録されます。

実際のログ:

```
[00:30:45〜49] Uploaded ...                      ← 12枚すべて成功
[00:30:56]     ... is missing on App Store Connect.   ← 12枚すべて「無い」と誤判定
[00:30:56]     Failed to upload all screenshots... Tries remaining: 4
[00:31:01〜05] Uploaded ...                      ← 11枚を再アップロード（＝重複）
```

`Previous uploaded. Skipping` が出た 1 枚だけは照合に間に合い、重複しませんでした。

**対処**：設定では防げません。

1. ASC でスクリーンショットを全削除する
2. **数分おいてから** `fastlane upload_screenshots` を実行する
3. 完了後に ASC で枚数を確認する（各言語 12 枚＝4場面×3機種）

回線や ASC の混み具合で再発しうるため、**実行後の目視確認を習慣に**してください。
`deliver` に「全削除してからアップロード」に相当するオプションはありません
（ASC の API 側にその操作がないためで、fastlane の不具合ではありません）。

### 4. 撮影前に確認すること

- Snapfile の `devices([...])` は `xcrun simctl list devices` の名前と完全一致が必要
- 初回や不調時は 1 機種・1 言語に絞ると切り分けが早い
  （`fastlane snapshot --devices "iPhone 17 Pro Max" --languages ja`）
- シミュレータが不安定なときは
  `xcrun simctl shutdown all` + `sudo killall -9 com.apple.CoreSimulator.CoreSimulatorService`
