# LCME 技術詳細

[English version →](TECHNICAL-EN.md)

このドキュメントは実装の仕組みを説明する開発者向け資料です。導入・使い方は
[README.md](../README.md) を参照してください。

## ソース構成

| ファイル | 役割 |
|---|---|
| `Sources/MEMachVM.h` | iOS SDKでは`#error`によりブロックされている`mach_vm_*`系関数のプロトタイプを手動宣言 |
| `Sources/MemScanner.*` | メモリ領域の列挙・スキャン・絞り込み・読み書きのコア |
| `Sources/FreezeManager.*` | 書き込みループ方式によるfreeze実装 |
| `Sources/MEOverlayPresenter.*` | 対象アプリの既存ウィンドウにオーバーレイを子ViewControllerとして載せる役割 |
| `Sources/MEOverlayViewController.*` | トグルボタン・パネルUI本体 |
| `Sources/MEResultCell.*` | 検索結果一覧の1行(アドレス・値編集・freezeトグル) |
| `Sources/MEConstructor.m` | `__attribute__((constructor))`によるdylibロード時の自動起動、複数の表示トリガー |
| `Sources/MEDefs.*` | 対応する値の型と定数(許容誤差など)の定義 |
| `Sources/MEDebugLog.*` | アプリ互換性調査用の簡易ログ(対象アプリのDocuments/lcme-debug.logへ出力) |

## なぜ非脱獄(no-jailbreak)で動くのか

このtweakは`task_for_pid`や`ptrace`のような**他プロセスを操作する特権API**を一切使いません。
LiveContainerのTweakLoaderによってdylibが**対象アプリと同一プロセス内**にロードされるため、
`mach_task_self()`(=自分自身のタスクポート)に対して`mach_vm_read` / `mach_vm_write` /
`mach_vm_region_recurse`を呼ぶだけでメモリの読み書き・列挙ができます。自プロセスの操作は
サンドボックスの範囲内で誰でも行える通常の操作であり、脱獄や特別なentitlementを必要としません。

iOS SDKのヘッダ(`<mach/mach_vm.h>`)はこれらの関数を`#error`でブロックしていますが、
実行時のlibSystemには実体のシンボルが存在するため、`Sources/MEMachVM.h`でプロトタイプだけを
手動で宣言することでコンパイル・リンクの両方を通しています。

## スキャンの仕組み

1. `mach_vm_region_recurse`で対象タスクの全メモリ領域を列挙する(submapは深さを増やしながら再帰的に辿る)
2. 書き込み可能(`VM_PROT_WRITE`)な領域のみを対象にする
3. デフォルトでは`share_mode == SM_PRIVATE`かつ外部ページャを持たない**匿名(malloc系)領域**のみに絞る(ヒープ中心・高速)。全領域スキャンをONにするとこの絞り込みを外す
4. 各領域を4MB単位で`mach_vm_read`しながら、型のバイトサイズ単位(整数・浮動小数点)またはバイト単位(文字列)でスキャンする。チャンクの境界をまたぐ値を取りこぼさないよう、末尾に`型サイズ-1`バイトの重なりを持たせて読み込む

比較方法は型によって異なります。

- 整数・文字列: 完全一致(`memcmp`)
- float/double: 許容誤差付きの近似一致(`MEFloatTolerance` = 0.01, `MEDoubleTolerance` = 0.0001)。GameGuardianの緩め判定に近い挙動
- 範囲検索(min〜max): 対象バイト列を`double`に変換して範囲判定。Int64/UInt64は2^53超で丸め誤差が出うるが、ゲーム内の一般的な数値では実用上問題にならない

### 不明値検索(Unknown value search)

値を指定せず、対象領域の全候補をそのまま`MEMatch`としてキャプチャする(`captureAllValuesOfType:fullScan:`)。
このとき読み取った値を`MEMatch.snapshotValue`(`double`)として保持しておく。値を問わず全件が
対象になるため候補数が爆発的に増えうる(ヒープが数十MBあれば数百万件になりうる)ので、
`MEMaxUnknownScanCandidates`(200,000件)で打ち切る安全弁を設けている。

絞り込みは`narrowMatchesByChange:condition:deltaString:`が担当する。各候補のアドレスを
再読み込みし、`snapshotValue`(前回値)と現在値を条件に応じて比較する:

| 条件 | 判定 |
|---|---|
| 増加した | `現在値 > 前回値 + 許容誤差` |
| 減少した | `現在値 < 前回値 - 許容誤差` |
| 変化した | `\|現在値 - 前回値\| > 許容誤差` |
| 変化していない | `\|現在値 - 前回値\| <= 許容誤差` |
| 指定量ずつ増加した | `\|(現在値 - 前回値) - 増減量\| <= 許容誤差` |
| 指定量ずつ減少した | `\|(前回値 - 現在値) - 増減量\| <= 許容誤差` |

条件を満たした候補は`snapshotValue`が現在値に更新されて返るため、続けて絞込を重ねることで
GameGuardianの「不明値検索→増加/減少を繰り返して絞る」というワークフローを再現している。
String型はこの一連の機能の対象外(空配列を返す)。

絞り込み(narrowing)は新規スキャンをせず、既存候補のアドレスだけを再読み込みして判定し直す
ため、候補が多くても高速です。

## Freezeの仕組み

`FreezeManager`が`dispatch_source`のリピートタイマー(100ms間隔)を持ち、登録済みアドレスへ
`mach_vm_write`で値を再書き込みし続けます。スレッド一時停止ではなく**書き込みループ方式**を
採用しているのは、in-process注入ではアプリのUIスレッドを止めるとオーバーレイ自体も操作不能に
なってしまうためです。エントリの配列はメインスレッド(UI操作)とタイマースレッドの両方から
アクセスされるため`@synchronized`で保護しています。

## オーバーレイの載せ方(独立UIWindowを使わない理由)

当初は独立した`UIWindow`(`initWithFrame:`)を最前面に重ねる方式だったが、
`UIApplicationSceneManifest`を宣言しているScene対応アプリ(Unity製アプリ等でよく見られる)
では、どのUIWindowSceneにも属さないUIWindowが描画対象として扱われず表示されないことが
実機検証(Unity製ゲームcom.noorgames.timbercraftで再現)でわかった。`connectedScenes`の
状態でScene対応/非対応を判定しようとしても、`UIApplicationDidFinishLaunchingNotification`
発火時点ではScene対応アプリでもまだシーンが1つも接続されていないことがあり、タイミングでの
判定は信頼できなかった。

そこで`MEOverlayPresenter`は独立したUIWindowを作らず、**対象アプリの既存ウィンドウに
子ViewControllerとして相乗りする**方式に変更した(`UIApplication.windows`からkeyWindowを
探し、その`rootViewController`に`addChildViewController:`する)。`UIApplication.windows`は
iOS 15で非推奨(代替は`UIWindowScene.windows`)だが、Scene対応/非対応を問わず全シーン横断で
利用できる数少ない手段であり、実際にiOS 15+でも引き続き機能する。この設計は同種の
フローティングUI系tweak([SatellaJailed](https://github.com/Paisseon/SatellaJailed)の
`WindowHook`/`UIViewController.add(_:)`)を参考にした。

独立したUIWindowの`windowLevel`が使えなくなる代わりに、`MEOverlayViewController`が
1秒間隔で自身のビューを親内の最前面へ戻し続けることで、対象アプリが後から追加する
ビューに埋もれないようにしている。

## UI実装で工夫した点

- **背後アプリへのタップ透過**: `MEPassthroughView`(`MEOverlayViewController`のルートビュー)は
  `hitTest:withEvent:`をオーバーライドし、パネル・トグルボタン以外の領域へのタップでは
  自分自身がヒットした場合に`nil`を返す。これによりUIKitが同じ親を持つ下層のビュー
  (対象アプリ本体)へタッチを回すため、パネル外は素通しになる
- **候補一覧の自動更新**: パネルを開いている間、0.5秒間隔で値の変動を追跡する。素朴に
  `UITableView reloadData`を呼ぶと、テーブルのセル再利用(dequeue)が発生し、値を編集中の
  セルであっても`firstResponder`状態が壊れてキーボードが閉じてしまう不具合があったため、
  表示中のセル(`visibleCells`)を直接書き換える方式に変更している
- **タップ検知**: トグルボタンのドラッグは`UIPanGestureRecognizer`で処理しているが、
  `UIPanGestureRecognizer`は一定距離動かないと`Began`/`Ended`へ遷移せずコールバックが
  一切呼ばれない。そのため純粋なタップの検知は`UIButton`標準の`touchUpInside`に任せている

## 意図的に実装していない機能

- ゲーム全体の一時停止/再開(in-process注入ではUI/操作も巻き込んで止まってしまうため、
  freezeによる個別値の固定で代替する設計)
- コード書き換え、ポインタ探索チェーン、メモリダンプ、Luaスクリプト等の高度な機能
  (「簡単・iOS 26・LiveContainer対応」をスコープとして優先しているため)

## ソースからのビルド

```bash
export THEOS=~/.theos
make
```

成果物は `.theos/obj/debug/LCMemEditor.dylib`。リリースビルドは `make FINALPACKAGE=1`。
