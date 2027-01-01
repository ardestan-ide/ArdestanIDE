# Ardestan UDO 開発チュートリアル

ユーザー定義オブジェクト（User-Defined Object）を C++ で作る

2026-12-31 版（Flutter 版を主とし、Java 版との差異は第10章にまとめます）

## 1. UDO とは何か

UDO（User-Defined Object、ユーザー定義オブジェクト）は、C++ で書いた
自作オブジェクトを、組み込みオブジェクト（`metro`、`toggle`、`dout`
など45種）と同じようにパッチのボックスとして使えるようにする仕組みです。

- パッチ側では、クラス名のボックス（例: `mycounter 10`）を置いて
  コードでつなぐだけです。
- 実装側は、初期化関数（init）と、入力を受けたときに呼ばれる
  トリガ関数（trigger）の2つの C++ 関数です。オブジェクトごとの
  状態は構造体（fields）に持ちます。
- ビルド時、UDO のヘッダと実装は生成スケッチのフォルダへコピーされ
  （実装 `.cpp` は `.ino` にリネームされます）、組み込みオブジェクトと
  一緒に arduino-cli でコンパイルされます。

サブパッチとの使い分け: パッチの組み合わせで書けるものはサブパッチ、
タイミング制御・ハードウェア直接操作・高速処理など C++ が必要なものは
UDO が向いています。

前提: プロジェクトが開いていること。UDO はプロジェクト単位で登録され、
プロジェクトフォルダの中に置かれます。プロジェクトが無い状態で
ウィザードを開くと「No project is open」と表示されます。

## 2. ウィザードで雛形を作る

1. **File > New User-Defined Object** を選びます。
2. 「User-defined Object Wizard」ダイアログで各項目を入力します
   （項目の意味は第3章）。
3. OK を押すと、プロジェクトフォルダ内に次の構成で雛形が生成され、
   すぐにパッチで使えるよう登録されます。

```text
<Project>/
  mycounter/
    mycounter.aud          定義ファイル（JSON）
    arobj_mycounter.hpp    ヘッダ（状態構造体と関数宣言）
    arobj_mycounter.cpp    実装（init / trigger の雛形）
    mycounter.arh          ヘルプパッチの雛形
```

注意:

- クラス名が既存の組み込みオブジェクトや、同じプロジェクト内の
  サブパッチ／UDO と重複していると作成できません。
  同名のディレクトリが既にある場合もエラーになります。
- 生成は一時ディレクトリ経由で行われるため、途中で失敗しても
  中途半端なディレクトリは残りません。
- UDO ディレクトリ内のファイルは、プロジェクトツリーから個別に
  リネーム・複製・削除できません。定義の変更は、ツリーで `.aud`
  ファイルを開いてウィザード（更新モード）から行います。
  クラス名を変更すると、確認のうえディレクトリと `.aud` / `.arh`
  がリネームされます（開いているパッチ側の旧名ボックスは未知の
  クラス表示になるので、手で書き換えてください）。
- `.hpp` / `.cpp` はテキストタブで編集できます（2MB まで）。
  外部エディタで編集しても、watchdog（約1.5秒周期）が変更を拾って
  再登録します。

## 3. ウィザードの各項目

### 3.1 Object Info

| 項目 | 意味 |
|---|---|
| class name | パッチに書くクラス名。小文字で始まり、小文字・数字・アンダースコアのみ。`arobj` を含められません |
| header filename | 既定 `arobj_<クラス名>.hpp`（`.h` も可）。空白や `" < > \| ? *`、パス区切りは不可 |
| cpp filename | 既定 `arobj_<クラス名>.cpp`。ヘッダと同名は不可 |
| init func name | 既定 `init_func_<クラス名>`。C 識別子で、C/C++ キーワードは不可 |
| trigger func name | 既定 `trigger_func_<クラス名>`。init と同名は不可 |
| struct name | 既定 `ARObj` + クラス名の CamelCase（`my_obj` → `ARObjMyObj`） |
| behavior type | 下記参照 |
| always include in build | チェックすると、未接続でもビルドに含まれます（`serial` と同じ扱い） |
| only the inlet #0 triggers | チェック時（既定）、トリガが起きるのはインレット0への入力のみ。他のインレットは値の保持だけです。外すと全インレットでトリガします |
| inlet(s) | 0–5 の固定数、または引数依存のルール（下記） |
| outlet(s) | 0–8 の固定数、または引数依存のルール |
| min / max arg num | ボックス引数の個数の範囲（各0–8、min ≤ max） |

header filename 以下5項目は、クラス名から自動で決まります。
手で書き換えた項目は、その後クラス名を変えても上書きされません。

behavior type は、フレームワークがそのオブジェクトをどう駆動するかを
決めます。

| 値 | 意味 |
|---|---|
| normal | 入力を受けたときだけトリガします（通常はこれ） |
| require loadBang | 起動時（setup の最後）にインレット0へシンボル `loadbang` が送られ、トリガします |
| require polling | `loop()` の毎周期、インレット0へシンボル `poll` が送られます。センサの常時監視用。重い処理は避けてください |
| require scheduling | タイマコールバック（`scheduleTimerCallback`）を使うオブジェクト用。コールバック時刻になるとインレット0へシンボル `timer_callback` が送られます |

インレット／アウトレット数のルール指定:

| 指定 | 個数 |
|---|---|
| `first_arg` | 第1引数の整数値（インレット最大5、アウトレット最大8で頭打ち） |
| `num_args` | 引数の個数 |
| `first_arg_plus_one` | 第1引数の整数値 + 1 |
| `num_args_plus_one` | 引数の個数 + 1 |

### 3.2 Argument Types

引数ごとに受け付ける型を、カンマ区切りで書きます。1つの引数に
複数型を許す場合は `|` でつなぎます。型名は `int`、`float`、
`symbol`、`string`（1文字表記 `i`、`f`、`s`、`S` も可）。

例: `int|float, symbol` は「第1引数は整数か浮動小数、第2引数は
シンボル」。項目数は max arg num と一致させてください
（max arg num が 0 なら空欄）。

型に合わない引数のボックスは無効（赤表示）になり、ビルド対象から
外れます。整数は int32、浮動小数は float の範囲外だと無効です。

### 3.3 Symbols

実装コードの中で使うシンボル名を、カンマ区切りで書きます
（小文字・数字・アンダースコア、先頭は文字かアンダースコア）。

ここに書いたシンボルは、ビルド時に生成される `ArdestanIDs.h` に
`ID_<大文字化した名前>` として登録されます。例えば `reset` と
書けば、コードで `ID_RESET` が使えます。書いていないシンボルの
`ID_...` は存在しないため、コンパイルエラーになります。

`bang`、`loadbang`、`poll`、`timer_callback` はフレームワークが
常に登録します。ただし `loadbang` / `poll` / `timer_callback` は
内部用で、パッチの引数としてユーザーが書くことは禁止されています
（ビルドエラー）。シンボルは大文字小文字を区別しません
（`Reset` と `reset` は同じシンボルで、両方書くとビルドエラー）。

## 4. 定義ファイル `.aud`

`.aud` はクラス定義の JSON です。ウィザードが書き、通常は手で
編集しませんが、中身を知っておくとトラブル時に役立ちます。

```json
{
	"className": "mycounter",
	"headerFilename": "arobj_mycounter.hpp",
	"cppFilename": "arobj_mycounter.cpp",
	"funcNameInit": "init_func_mycounter",
	"funcNameTrigger": "trigger_func_mycounter",
	"structName": "ARObjMycounter",
	"numOfInlets": 2,
	"numOfOutlets": 1,
	"behaviorType": "normal",
	"alwaysIncludeInBuild": false,
	"minArgNum": 0,
	"maxArgNum": 1,
	"onlyLeftmostInletIsHot": false,
	"argTypes": [
		"i"
	],
	"requiredSymbolIDs": [
		"bang",
		"reset"
	]
}
```

- `numOfInlets` / `numOfOutlets` は数値（固定数）か、
  `"first_arg"` 等のルール文字列です。旧 Java 版の数値文字列
  （`"2"`）も読めます。
- 欠けたフィールドは既定値で読み込まれ、ウィザードで補完できますが、
  ビルド時には完全な定義（behaviorType、init/trigger 関数名など）が
  必須で、不完全だとエラーになります。
- `headerFilename` / `cppFilename` は `.aud` と同じディレクトリ内の
  素のファイル名でなければなりません。`../` のような相対パスは
  ビルドエラーです（絶対パスは明示指定として許可されます）。

## 5. ヘッダと実装の構造

### 5.1 ヘッダ `.hpp`

状態構造体と、init / trigger の宣言を書きます。雛形の構造体は
空（コメントのみ）なので、必要なフィールドを追加してください。
構造体のメモリは、インスタンスごとに生成スケッチ側で
`sizeof(構造体)` 分だけ静的に確保されます（malloc はしません）。

### 5.2 実装 `.cpp`

雛形は次の include から始まります。この順序を保ってください。

```cpp
// ---- 標準ヘッダ ------------------------------------------------
#include <stdio.h>   // snprintf など（必要な場合のみ）
#include <stdint.h>  // int32_t などの固定幅整数型

// ---- Ardestan フレームワーク --------------------
// ArdestanIDs.h: ウィザードの symbols から生成されるシンボルID
//                （ID_BANG, ID_RESET など）の定義。
//                Ardestan.h より先に読み込むこと。
#include "ArdestanIDs.h"
// Ardestan.h:    ARObject、ARMessageType、ARValue など、
//                フレームワーク本体の定義。
#include "Ardestan.h"

// ---- 自分のヘッダ ------------------------------------------------
// 状態構造体と init / trigger の宣言。最後に読み込む。
#include "arobj_mycounter.hpp"
```

Arduino の API（`pinMode`、`digitalWrite`、`millis` など）を使う
場合は `#include <Arduino.h>` を追加してください（生成スケッチ
本体では Arduino.h が自動で入りますが、UDO の `.cpp` は `.ino`
として別ファイルになるため、明示した方が安全です）。

### 5.3 init 関数

```cpp
// init 関数: 起動時にインスタンスごとに1回だけ呼ばれる。
// 状態構造体の初期化と、ボックス引数の読み取りはここで行う。
void init_func_mycounter(
    ARObject*        self,       // このオブジェクト自身。
                                 // 右インレットの初期値設定などに使う
    void*            __fields__, // 状態構造体へのポインタ。
                                 // (ARObjMycounter*) にキャストして使う
    uint_fast8_t     argc,       // ボックス引数の個数（0〜8）
    ARMessageType*   argt,       // 引数の型の配列。argt[i] で確認する
    ARValue*         argv        // 引数の値の配列。
                                 // argv[i].i / .f / .sym_id / .str
);
```

- 起動時、インスタンスごとに1回呼ばれます。
- フィールドの初期化は必ずここで行ってください。確保された
  メモリの中身は不定です。
- 引数は `argc` と `argt[i]` を確認してから `argv[i].i`（整数）、
  `argv[i].f`（浮動小数）、`argv[i].sym_id`（シンボル）、
  `argv[i].str`（文字列）で読みます。
- 右インレットの初期値を設定したい場合は
  `self->setInletValue(インレット番号, 型, 値)` を使います
  （組み込み `metro` が周期の既定値をこうして入れています）。

### 5.4 trigger 関数

```cpp
// trigger 関数: インレットに入力が届くたびに呼ばれる。
// 入力の読み取り、状態の更新、アウトレットへの出力を行う。
void trigger_func_mycounter(
    ARObject*        self,       // このオブジェクト自身。
                                 // getInput... / output... はここから呼ぶ
    int32_t          inlet_no,   // 入力を受けたインレット番号（0始まり）
    void*            __fields__  // 状態構造体へのポインタ（init と同じ）
);
```

- 入力メッセージがインレットに格納された後で呼ばれます
  （only the inlet #0 triggers が有効ならインレット0のときだけ）。
- 入力は `self->getInputType(n)` で型を確認し、
  `getInputInt(n)` / `getInputFloat(n)` / `getInputSymbol(n)` /
  `getInputString(n)` で読みます。型が違う場合の変換規則:
  `getInputInt` は浮動小数を切り捨て、文字列には 0 を返します。
- 出力は `self->outputInt(アウトレット番号, 値)`、
  `outputFloat`、`outputSymbol`、`outputString` です。
  出力は接続先へ即座に（再帰的に）配送されます。深い再帰には
  フレームワークの呼び出し深度ガードがありますが、自己ループ
  接続のような無限再帰は避けてください。
- アウトレット番号の範囲外指定は無視されます（0–7 の外）。
  ただし自分のアウトレット数を超えた番号への出力は、接続が
  無いため単に消えます。

## 6. メッセージの型

| 型 | `ARMessageType` | 値の読み方 | 備考 |
|---|---|---|---|
| 整数 | `INT` | `getInputInt` / `argv[i].i` | int32 |
| 浮動小数 | `FLOAT` | `getInputFloat` / `argv[i].f` | float |
| シンボル | `SYM_ID` | `getInputSymbol` / `argv[i].sym_id` | `ID_BANG` 等と比較。bang はシンボル `bang` です |
| 文字列 | `STRING` | `getInputString` / `argv[i].str` | `ARStr*`、参照カウント付き（下記） |

文字列を扱う場合の注意: `ARStr` は参照カウントで管理されます。
入力文字列を保持し続けたい場合は `ARObject::retainString`、
不要になったら `ARObject::releaseString` を呼んでください。
自分で作った文字列を出力する場合は
`ARObject::createString("...", 1)` で作り、出力後に
`releaseString` します（組み込み `serial_in` の方式）。
保持しないでポインタだけ保存すると、解放済みメモリを指す
事故になります。

タイマを使う場合（behavior type: require scheduling）:

```cpp
// 指定ミリ秒後に、自分自身へシンボル timer_callback を送る予約。
// OVERWRITE: 既存の予約があれば上書きする。
// SCHEDULE_IF_CLOSER: 既存より近い時刻の場合だけ前倒しする。
self->scheduleTimerCallback(500, ARTimerCallbackScheduleMode::OVERWRITE);

// 予約を取り消す（予約が無ければ何もしない）。
self->stopScheduledTimerCallback();
```

時刻になるとインレット0へシンボル `timer_callback`
（`ID_TIMER_CALLBACK`）が送られて trigger が呼ばれます。
`OVERWRITE` は既存の予約を上書き、`SCHEDULE_IF_CLOSER` は
より近い時刻の場合だけ前倒しします。組み込み `metro` / `delay`
の実装が参考になります。

現在時刻は `now()`（ミリ秒、uint32、約49.7日で一周）で取れます。

スケジューラが 1 回の `loop()` で処理するタイマイベントは
最大 1024 件です。残りは次の `loop()` で処理されます。
「今すぐ」を予約し続ける UDO でも polling やシリアル処理は
止まりませんが、発火は最大で 1 サイクル遅れることがあります。

なお、旧 `Ardestan.h` に宣言だけあった `trigger_load_bangs()` /
`trigger_pollings()` は削除されました。loadbang / polling の
発火は生成スケッチ側のループで行われ、UDO から呼ぶ API は
ありません。behavior type（loadbang / polling / require
scheduling）で宣言してください。

## 7. 例題: カウンタ `mycounter`

bang のたびに 0, 1, 2, ... と数えて出力し、上限で 0 に戻る
カウンタを作ります。

仕様:

- 引数（任意、整数）: 上限。省略時は 100。`mycounter 10` なら
  0–9 を繰り返します。
- インレット0: `bang` で現在値を出力して +1。シンボル `reset`
  で 0 に戻します（出力なし）。
- インレット1: 整数を受けると現在値をその値に設定します
  （出力なし）。そのため only the inlet #0 triggers は外します。
- アウトレット0: 現在値（整数）。

### 7.1 ウィザードの入力値

| 項目 | 値 |
|---|---|
| class name | `mycounter` |
| header / cpp filename | 既定のまま（`arobj_mycounter.hpp` / `.cpp`） |
| init / trigger func name | 既定のまま |
| struct name | 既定のまま（`ARObjMycounter`） |
| behavior type | normal |
| always include in build | オフ |
| only the inlet #0 triggers | **オフ**（インレット1でも trigger させる） |
| inlet(s) / outlet(s) | 2 / 1 |
| min / max arg num | 0 / 1 |
| argument types | `int` |
| symbols | `bang, reset` |

### 7.2 ヘッダ `arobj_mycounter.hpp`

雛形の構造体に `current` と `max` を追加したものです。

```cpp
// arobj_mycounter.hpp
// mycounter オブジェクトの状態構造体と、init / trigger の宣言。
// このファイルはビルド時に生成スケッチのフォルダへコピーされる。

#ifndef __arobj_mycounter_h__   // インクルードガード（二重読み込み防止）
#define __arobj_mycounter_h__

// ------------------------------------------------
// 状態構造体
// ------------------------------------------------
// オブジェクトのインスタンスごとに1つ確保され、init と trigger の
// 両方に __fields__ ポインタとして渡される。
// 同じ mycounter をパッチに複数置いても、状態は互いに独立する。
// メモリは静的確保（malloc しない）で、中身は不定なので、
// 全フィールドの初期化は init で必ず行うこと。
typedef struct {
    int32_t current;  // 現在のカウント値。次回の bang で出力される値
    int32_t max;      // 上限。current がこの値に達したら 0 に戻る。
                      // ボックス引数で指定し、省略時は 100
} ARObjMycounter;

// ------------------------------------------------
// init 関数（実装は arobj_mycounter.cpp）
// ------------------------------------------------
// 起動時にインスタンスごとに1回呼ばれる。
//   self:       このオブジェクト自身
//   __fields__: 状態構造体（ARObjMycounter）へのポインタ
//   argc:       ボックス引数の個数（mycounter では 0 か 1）
//   argt:       引数の型の配列
//   argv:       引数の値の配列
void init_func_mycounter(
    ARObject*        self,
    void*            __fields__,
    uint_fast8_t     argc,
    ARMessageType*   argt,
    ARValue*         argv
);

// ------------------------------------------------
// trigger 関数（実装は arobj_mycounter.cpp）
// ------------------------------------------------
// インレットに入力が届くたびに呼ばれる。
//   self:       このオブジェクト自身（入力読み取り・出力に使う）
//   inlet_no:   入力を受けたインレット番号（0: bang/reset、1: 値設定）
//   __fields__: 状態構造体へのポインタ（init と同じもの）
void trigger_func_mycounter(
    ARObject*        self,
    int32_t          inlet_no,
    void*            __fields__
);

#endif  // __arobj_mycounter_h__
```

### 7.3 実装 `arobj_mycounter.cpp`

```cpp
// arobj_mycounter.cpp
// mycounter: bang のたびに 0, 1, 2, ... と数えて出力するカウンタ。
//
//   インレット0: bang で現在値を出力して +1。reset で 0 に戻す
//   インレット1: 整数（または浮動小数）で現在値を直接設定する
//   アウトレット0: 現在値（整数）
//   引数（任意）: 上限。mycounter 10 なら 0〜9 を繰り返す。
//                 省略時・0以下のときは上限 100

// ---- 標準ヘッダ ------------------------------------------------
#include <stdint.h>  // int32_t などの固定幅整数型

// ---- Ardestan フレームワーク --------------------
// ArdestanIDs.h: シンボルID（ID_BANG, ID_RESET）の定義。
//                ID_RESET はウィザードの symbols に reset と
//                書いたことで生成される。Ardestan.h より先に読む。
#include "ArdestanIDs.h"
// Ardestan.h:    ARObject、ARMessageType、ARValue の定義。
#include "Ardestan.h"

// ---- 自分のヘッダ ------------------------------
#include "arobj_mycounter.hpp"

// 引数を省略したときの上限。
static const int32_t DEFAULT_MAX = 100;

// ================================================
// init: 起動時にインスタンスごとに1回呼ばれる初期化
// ================================================
// 状態構造体のメモリは静的確保されるが中身は不定なので、
// ここで全フィールドを初期化する。
void init_func_mycounter(
    ARObject*        self,       // このオブジェクト自身（ここでは未使用）
    void*            __fields__, // 状態構造体へのポインタ
    uint_fast8_t     argc,       // ボックス引数の個数（0 か 1）
    ARMessageType*   argt,       // 引数の型の配列
    ARValue*         argv        // 引数の値の配列
)
{
    // void* で渡される状態構造体を、自分の型にキャストする。
    // 以後は fields->current のように読み書きできる。
    ARObjMycounter* fields = (ARObjMycounter*)__fields__;

    // まず既定値で初期化する。
    fields->current = 0;
    fields->max     = DEFAULT_MAX;

    // 引数が1個あり、それが正の整数なら、上限として採用する。
    // argc を先に確認するので、引数なしでも argv[0] を読まない。
    // 型（argt[0]）の確認も必須: 型が違えば argv[0].i は無意味。
    if (argc >= 1 &&
        argt[0] == ARMessageType::INT &&
        argv[0].i > 0) {
        fields->max = argv[0].i;
    }

    // self はこのオブジェクトでは使わない。
    // (void)self; は「未使用」警告を出さないための定型句。
    (void)self;
}

// ================================================
// trigger: インレットに入力が届くたびに呼ばれる処理
// ================================================
// 書き方の原則:
//   - 関係ない入力は冒頭のガード節で return して弾く。
//     else を重ねず、本処理を最後にまっすぐ書く。
//   - 入力は型を確認してから読む。
void trigger_func_mycounter(
    ARObject*        self,       // 入力読み取り・出力に使う
    int32_t          inlet_no,   // 入力を受けたインレット番号
    void*            __fields__  // 状態構造体へのポインタ
)
{
    ARObjMycounter* fields = (ARObjMycounter*)__fields__;

    // ------------------------------------------------
    // インレット1: 現在値の設定専用（出力はしない）
    // ------------------------------------------------
    if (inlet_no == 1) {
        // 整数と浮動小数を受け付ける。
        // getInputInt は浮動小数を切り捨てて返すので、
        // どちらの型でも同じ1行で設定できる。
        ARMessageType type = self->getInputType(1);
        if (type == ARMessageType::INT ||
            type == ARMessageType::FLOAT) {
            fields->current = self->getInputInt(1);
        }
        // シンボルや文字列が来たら何もしない。
        return;
    }

    // ------------------------------------------------
    // ここから先はインレット0の処理だけ。
    // 想定外のインレット番号なら何もしない。
    // ------------------------------------------------
    if (inlet_no != 0) {
        return;
    }

    // インレット0はシンボル（bang / reset）専用。
    // 数値や文字列が来たら無視する。
    if (self->getInputType(0) != ARMessageType::SYM_ID) {
        return;
    }

    // シンボルは ID_BANG / ID_RESET と比較する。
    // bang そのものもシンボル "bang" として届く。
    ARSymID symbol = self->getInputSymbol(0);

    // reset: 0 に戻すだけ。出力はしない。
    if (symbol == ID_RESET) {
        fields->current = 0;
        return;
    }

    // bang 以外のシンボルは無視する。
    if (symbol != ID_BANG) {
        return;
    }

    // ------------------------------------------------
    // bang の本処理: 現在値を出力し、次の値へ進める
    // ------------------------------------------------
    // 出力してから +1 するので、最初の bang では 0 が出る。
    // outputInt(アウトレット番号, 値)。出力は接続先へ即座に届く。
    self->outputInt(0, fields->current);

    fields->current += 1;

    // 上限に達したら 0 に巻き戻す（0 〜 max-1 の繰り返し）。
    if (fields->current >= fields->max) {
        fields->current = 0;
    }
}
```

ポイント:

- **ガード節で平坦に書く**: 関係ない入力（設定専用インレット、
  想定外のインレット、シンボル以外、bang/reset 以外）は冒頭で
  `return` して弾き、本処理（出力とインクリメント）は最後に
  else なしでまっすぐ書いています。`if` の中で `return` するのに
  `else` 節がある書き方は、読み手に「else 側にも何かある」と
  思わせるので避けてください。
- init で `current` と `max` を必ず初期化しています。引数が
  無い・0以下なら上限は既定の 100 のままです。
- trigger はまず `inlet_no` で分岐します。インレット1は
  設定専用で、出力しません。
- シンボルは `ID_BANG` / `ID_RESET` と比較します。`reset` を
  ウィザードの symbols に書いたことで `ID_RESET` が生成されます。
- 出力してからインクリメントするので、最初の bang では 0 が出ます。

### 7.4 パッチで使う

```text
loadbang -> symbol start -> metro 500 -> mycounter 10 -> serial_println
serial 9600（未接続でも always include in build で含まれます）
```

500ms ごとに 0, 1, 2, ..., 9, 0, ... とシリアルモニタに表示されます。
`symbol reset` のボックスを `mycounter` のインレット0につなげば
リセットも試せます。

## 8. ビルドとアップロード

通常のパッチと同じです。

1. Tools メニューでボードとポートを選択します。
2. **Project > Build**（Ctrl+B）でコンパイルのみ、
   **Project > Build and Upload**（Ctrl+R）で書き込みまで行います。
3. 進行状況と arduino-cli の出力は Console タブに表示されます。

ビルド時に生成されるスケッチフォルダの中身（UDO 関連）:

```text
<パッチ名>.ino          生成スケッチ本体（init 呼び出しを含む）
ArdestanIDs.h           シンボルID定義（symbols から生成）
Ardestan.h / Ardestan.ino  フレームワーク
arobj_mycounter.hpp     UDO のヘッダ（コピー）
arobj_mycounter.ino     UDO の実装（.cpp からリネームしてコピー）
```

接続されていないオブジェクトは、always include in build でない限り
ビルドから外れます。UDO を置いただけ（未接続）ではコンパイル
されないので、コードの確認は接続してから行ってください。

## 9. デバッグとよくあるエラー

### 9.1 コンパイルエラー（Console に arduino-cli の出力）

- `ID_XXX was not declared`: そのシンボルをウィザードの symbols
  に書き忘れています。`.aud` を開いて symbols に追加してください。
- `init_func_... was not declared` 等: `.aud` の関数名と
  ヘッダ／実装の関数名が一致していません。
- ヘッダが見つからない: `headerFilename` のファイルが `.aud` と
  同じディレクトリにあるか確認してください。

### 9.2 ビルド前のエラー（ダイアログ／Console）

- クラス名の重複: 組み込み・サブパッチ・他の UDO と同名です。
  別の名前にしてください。
- `Library file name collision`: 2つのオブジェクトのヘッダ／実装
  ファイル名が同じで、スケッチフォルダで上書きし合います。
  どちらかのファイル名を変えてください（大文字小文字だけの違いも
  衝突として扱われます）。
- 生成スケッチやフレームワーク（`Ardestan.h`、`ArdestanIDs.h`、
  `<パッチ名>.ino` など）と同名のファイルは、上書き防止のため
  ビルドエラーになります。
- `../` を含むファイル名: `.aud` の外を指す相対パスは禁止です。

### 9.3 動かないとき

- ボックスが赤い（無効）: 引数の個数・型が定義と合っていません。
  min/max arg num と argument types を確認してください。
- trigger が呼ばれない: only the inlet #0 triggers が有効だと、
  インレット1以降への入力では trigger しません。値だけ保持されます。
- 値が不定・暴走する: init でフィールドを初期化し忘れています。
- 出力が出ない: アウトレット番号の間違い、または未接続で
  ビルドから外れています。
- シリアルで確認したい場合は、UDO の出力先に `serial_println`
  をつなぎ、`serial 9600` を置いてシリアルモニタを見てください。
  シンボルを印字すると名前ではなく内部 ID 番号が表示されます。

### 9.4 制限事項

- インレット最大5、アウトレット最大8、引数はウィザードでは
  最大8個です。
- パッチ全体で、接続されたオブジェクト最大1024、コード最大1024本、
  1オブジェクトからのコード最大63本です（サブパッチ展開後の総数）。
  サブパッチの入れ子は深さ最大100、サブパッチ引数は最大8個です。
- タイマイベントは 1 回の `loop()` あたり最大1024件処理されます。
- UDO の `.cpp` / `.hpp` 等のテキストタブ保存、パッチ保存、
  設定保存はいずれもアトミック（一時ファイル＋置き換え）です。
  保存途中で落ちても元のファイルは壊れません。
- 組み込みオブジェクトの挙動メモ: `symbol` は受けたシンボルを
  保持して即出力、`ain` は任意のメッセージで読み取り、
  `aout` は範囲外を 0／255 にクランプします。未登録の試作
  `sleep` / `dbgprint` / `counter` / `dout2` / `init_dout` は
  ライブラリから削除済みです（実装例として読むことはできません）。
- 構造体はインスタンスごとに静的確保されます。大きな配列を
  フィールドに持つと、その分だけ RAM を消費します。
- UDO のコードは Arduino C++ としてコンパイルされます。
  標準ライブラリの多くは使えません。例外・RTTI は前提にしないで
  ください。
- 同じ UDO を複数置く場合、状態はインスタンスごとに独立です。
  ただしファイルスコープの static 変数は全インスタンスで共有
  されます。意図しない共有に注意してください。

## 10. Java 版との差異

- ファイル形式（`.aud` / `.hpp` / `.cpp` / `.arh`）と生成スケッチは
  共通で、どちらの版で作った UDO ももう一方で使えます。
- Java 版のウィザードでは、header filename・cpp filename・
  init/trigger 関数名・struct name は編集不可で、常にクラス名から
  導出されます。Flutter 版では編集できます（手で変えた項目は
  クラス名変更で上書きされません）。
- Flutter 版は検証が厳しくなっています: クラス名・ファイル名・
  関数名の形式、C/C++ キーワードや Windows 予約名の禁止、
  名前衝突やスケッチ上書きのビルド時検出など。Java 版で通っていた
  定義が Flutter 版でエラーになる場合は、その定義側の問題です。
- `.aud` の `numOfInlets` 等は、Java 版は数値文字列、Flutter 版は
  数値で書きますが、どちらも両版で読めます。

## 付録: 組み込みオブジェクトの実装を読む

UDO の書き方の最良の教材は組み込みオブジェクトの実装です。
生成スケッチフォルダにコピーされる `arobj_*.hpp` / `arobj_*.ino`
や、ソースツリーの `assets/arduino/object/` 以下で読めます。

- `toggle`: 状態1つ、bang と整数入力の処理
- `metro` / `delay`: タイマコールバック（require scheduling）
- `poll` / `loadbang`: behavior type による駆動
- `dout`: 引数でピン番号を受け、シンボル `high` / `low` も受ける
- `serial_in`: 文字列の生成と参照カウント
