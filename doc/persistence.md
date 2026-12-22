# lambda-rogue 永続化・リプレイ設計

- Status: Draft 0.89（M5 スライス 165 の階段の部屋配置検証を反映。セーブ形式は v1 のまま）
- Date: 2026-12-21
- 対象: `LambdaRogue.Persist.*`, `LambdaRogue.Core.Replay`
- 前提: `doc/design.md` Draft 1.178, `doc/core-api.md` Draft 1.136

## 1. 方針

- Core は JSON を知らない。`Game` の純粋な値を `Persist` が読み書きする。
- セーブは「ゲーム状態の完全なスナップショット」、リプレイは
  「seed + 意味的コマンド列」とする。どちらも実装済み。
- 数値の 64-bit は JSON の `Double` で正確に表せないため、16 進文字列にする。
  seed は 16 文字、RNG 状態は 32 文字、`explored` / `visible` は 448 文字。
- 列挙値は序数ではなく安定した文字列で保存する。実装の並び替えで壊れない。
- 壊れたレコードの扱いは形式ごとに異なる。
  - セーブ: 全フィールドを検証し、1 つでも不正ならファイル全体を拒否する。
  - 戦績: 壊れた行だけをスキップし、残りの履歴を失わない。
  - リプレイ: スキーマ、バージョン、seed、コマンド列を検証し、
    1 つでも不正ならファイル全体を拒否する。
- `settings.json`、`scores.jsonl`、リプレイファイルは現在 `writeFile` /
  `appendFile` で直接書き込む。セーブとオートセーブだけは一時ファイル +
  `fsync` + `rename` のアトミック更新を使う。

## 2. ファイル配置

```
$XDG_DATA_HOME/lambda-rogue/       # なければ ~/.local/share/lambda-rogue/
  save.json                        # 手動セーブ。読み込み後に削除
  save.json.bak                    # 直前の手動セーブ
  autosave.json                    # 10 ターンごとと終了時のクラッシュ復旧用
  autosave.json.bak                # 直前のオートセーブ
  session.lock                     # 実行中プロセスの PID と起動時刻
  scores.jsonl                     # 戦績（追記）
  replays/
    <seedHex>-<utcSeconds>.replay.json
  settings.json                    # UI 設定
```

- `--data-dir` によるルート上書きは未実装。
- `save.json` と `autosave.json` は同じスキーマを使い、`kind` で区別する。
- 起動時は `session.lock` を取得してから、`save.json`、なければ
  `autosave.json` の順に探す。読み込んだファイルはその場で削除し、
  二重復元を防ぐ。復旧確認のダイアログはなく、自動で再開する。
- `settings.json` はテーマ、アニメーション、言語、キーバインドを持つ。
  セーブ/リプレイの再現性には影響しない。
- 戦績とリプレイはゲーム終了時に `App.Update.persistRun` が書き込む。
  戦績は起動時に `Main` が読み込む。リプレイの一覧・選択 UI は `F5` の
  `Replay browser` で実装済み。
- 手動セーブはパレットの `Save and quit`（保存して終了）だけ。
  `Load game` はパレットから `save.json` を読み直す。起動時の自動再開とは別経路。

### 2.1 `settings.json` スキーマ `lambda-rogue.settings.v1`

```json
{
  "schema": "lambda-rogue.settings.v1",
  "theme": "classic-cga",
  "animation": true,
  "animationSpeed": "normal",
  "language": "en",
  "keys": {
    "move-north": ["k", "Up"],
    "inventory": ["i"],
    "help": ["?", "F1"],
    "quit": ["Q", "Ctrl-C"]
  }
}
```

- `schema` は必須。一致しないファイルは読み込まない。
- `theme` は `classic-cga`, `modern-dark`, `amber`, `green-phosphor`,
  `high-contrast`, `colorblind-safe`, `monochrome` の安定 ID。
  省略時は `classic-cga`。`--theme <id>` はこの値をその起動だけ上書きする。
- `animation` は Boolean。省略時は `true`。`--no-animation` と
  環境変数 `NO_MOTION` はこの値より優先して、その起動だけ無効にする。
- `animationSpeed` は `slow`, `normal`, `fast` のいずれか。省略時は
  `normal`。ティック間隔はそれぞれ 32 / 16 / 8 ms。未知の ID は
  ファイル全体の拒否につながる（既知の値の綴り間違いを黙って
  既定値にしないため）。
- 実行環境の色能力は設定ファイルに保存しない。`NO_COLOR` / `TERM=dumb`
  は `monochrome`、TrueColor 非対応端末は ANSI の
  `classic-cga` / `high-contrast` へ実行時にフォールバックする。
  `--no-color` は `NO_COLOR` と同じ扱いで、この起動だけモノクロにする。
- `language` は `en` または `ja`。省略時は `en`。未知の ID は `en` に
  フォールバックする。`--lang en|ja` はこの値をその起動だけ上書きする。
  言語は表示専用で、`Game`, `Replay`, `gameDigest` には入らない。
- `keys` はコマンド ID をキーとする object。値は 1 つのコード文字列または
  配列。空配列は「未割り当て」を意味する。
- コマンド ID は `move-north`, `move-south`, `pick-up`, `put-on-ring`,
  `quit` などの安定文字列で、配列の位置や `Show` の出力ではない。
- 未知のコマンド ID は無視する。既知の ID の値が不正、または同じコードが
  複数のコマンドに割り当てられている場合は、ファイル全体を拒否して
  既定値にフォールバックする。
- 設定は `App.Settings` の純粋な JSON 変換と、`Persist.Settings` の
  パス解決・IO に分かれる。設定は `Game`, `Replay`, `gameDigest` の
  どれにも含めない。
- パスは `$XDG_DATA_HOME/lambda-rogue/settings.json`。環境変数がなければ
  `$HOME/.local/share/lambda-rogue/settings.json`。ディレクトリがなければ
  作成する。
- 保存は現状 `writeFile` による直接書き込みで、戻り値は `IO Bool`。
  失敗してもゲームは継続する。テーマ巡回・アニメーション切替は自動保存し、
  キーマップはパレットの `Save settings` で保存、`Reload settings` で
  読み直す。

## 3. セーブスキーマ `lambda-rogue.save.v1`（実装済み）

セーブは JSON 1 ファイルで、トップレベルにメタデータ、`game` に
`Game` の完全なスナップショットを持つ。ゲーム状態の各値は
`Persist.Codec` の安定した列挙名・タイルコードで書く。

### 3.1 例

以下は模式図であり、`tiles` / `explored` / `visible` は長いため `...` で
一部を省略している。それ以外のフィールドは §3.3 以降の検証を満たす値で
書いてある。

```json
{
  "schema": "lambda-rogue.save.v1",
  "kind": "manual",
  "gameVersion": "0.1.0",
  "savedAt": "2026-11-04T12:34:56Z",
  "game": {
    "seed": "0123456789abcdef",
    "rng": "c6a145a7a1e13311c902e7a0ec0096a9",
    "turn": 1240,
    "quietTurns": 7,
    "depth": 1,
    "noFood": 1,
    "vfHits": 0,
    "flytrapHold": false,
    "previousRoom": { "x": 3, "y": 2, "w": 12, "h": 6, "dark": false },
    "player": {
      "pos": { "x": 12, "y": 7 },
      "hp": 12, "maxHp": 20,
      "strength": 16, "maxStrength": 16,
      "armor": 7, "level": 5, "exp": 123, "gold": 87, "hunger": 1200,
      "inventory": [1, 2, 4],
      "wielded": 2, "worn": 4,
      "leftRing": null, "rightRing": null,
      "weaponDice": 1, "weaponSides": 6, "weaponBonus": 0,
      "weaponHitBonus": 0,
      "ringArmor": 0, "ringDamage": 0,
      "ringAccuracy": 0, "ringStrength": 0,
      "statuses": [
        { "kind": "poisoned", "remaining": 12 }
      ]
    },
    "levels": [
      {
        "depth": 1,
        "tiles": ["################################################################################", "..."],
        "explored": "0000000000000000...",
        "rooms": [
          { "x": 3, "y": 2, "w": 12, "h": 6, "dark": false }
        ],
        "monsters": [
          {
            "id": 11, "kind": "kestrel", "pos": { "x": 20, "y": 5 },
            "hp": 4, "maxHp": 4, "state": "asleep",
            "statuses": []
          }
        ],
        "traps": [
          { "pos": { "x": 30, "y": 8 }, "kind": "arrow", "revealed": false }
        ],
        "upStairs": null,
        "downStairs": { "x": 40, "y": 18 }
      }
    ],
    "items": [
      {
        "id": 1, "kind": "food ration",
        "location": { "kind": "pack" },
        "count": 1, "enchant": 0, "cursed": false,
        "charges": 0, "protected": false, "hitBonus": 0
      },
      {
        "id": 2, "kind": "dagger",
        "location": { "kind": "pack" },
        "count": 1, "enchant": 0, "cursed": false,
        "charges": 0, "protected": false, "hitBonus": 0
      },
      {
        "id": 3, "kind": "potion of healing",
        "location": { "kind": "floor", "depth": 1, "x": 13, "y": 7 },
        "count": 1, "enchant": 0, "cursed": false,
        "charges": 0, "protected": false, "hitBonus": 0
      },
      {
        "id": 4, "kind": "ring mail",
        "location": { "kind": "pack" },
        "count": 1, "enchant": 0, "cursed": false,
        "charges": 0, "protected": false, "hitBonus": 0
      }
    ],
    "foundItems": [1, 2, 3, 4],
    "nextMonsterId": 42,
    "nextItemId": 100,
    "knownKinds": ["food ration", "potion of healing"],
    "appearances": [
      { "kind": "potion of healing", "name": "murky potion" }
    ],
    "messages": [
      {
        "turn": 1240,
        "kind": "combat",
        "key": "hit-monster",
        "args": ["kestrel", "4", "no"],
        "text": "You hit the kestrel for 4."
      }
    ],
    "over": null,
    "visible": "0000000000000000..."
  }
}
```

### 3.2 トップレベル

| フィールド | 型 | 説明 |
| --- | --- | --- |
| `schema` | string | 常に `lambda-rogue.save.v1`。一致しなければ拒否 |
| `kind` | string | `manual` または `autosave` |
| `gameVersion` | string | `LambdaRogue.Version.version` と完全一致。不一致は拒否 |
| `savedAt` | string | ISO 8601 UTC。空文字は拒否。ゲーム状態には影響しない |
| `game` | object | 3.3 以降 |

### 3.3 `game`

| フィールド | 型 | 説明 |
| --- | --- | --- |
| `seed` | string | 16 文字の小文字 hex |
| `rng` | string | 32 文字の小文字 hex（`Rng` の `s0` + `s1`） |
| `turn` | integer | `Game.turn`。0 以上 |
| `quietTurns` | integer | HP を失わずに消費した連続ターン数。0 以上 `turn` 以下。古いセーブで省略時は 0 |
| `depth` | integer | 現在の階層。1..26 |
| `noFood` | integer | 食料なしで生成した連続階数。0 以上。古いセーブで省略時は 0 |
| `vfHits` | integer | venus flytrap の共有ダメージカウンタ。0 以上。古いセーブで省略時は 0 |
| `flytrapHold` | boolean | venus flytrap に拘束されているか。古いセーブで省略時は false |
| `previousRoom` | object/null | 直前までいた部屋（`rooms[]` と同形式）。古いセーブで省略時は null |
| `player` | object | 3.4 |
| `levels` | array | 訪問済みの階層。3.6 |
| `items` | array | ラン全体のアイテム。3.7 |
| `foundItems` | array[integer] | プレイヤーの pack に入ったことのあるアイテム ID。古いセーブで省略時は空 |
| `nextMonsterId` | integer | 次のモンスター ID。既存の最大 ID より大きい |
| `nextItemId` | integer | 次のアイテム ID。既存の最大 ID より大きい |
| `knownKinds` | array[string] | 判明済みのアイテム種別（安定名） |
| `appearances` | array | `{ "kind": 安定名, "name": 表示名 }` のラン内の外見表 |
| `messages` | array | 新しい順で最大 200 件。3.8 |
| `over` | object/null | 勝利または死亡。3.8 |
| `visible` | string | 448 文字の小文字 hex（現在の視界ビットセット） |

- `depth` は `levels` に含まれなければならない。
- `quietTurns` はスキーマ v1 の任意フィールドで、省略時は 0 として復元する。
  新しく書くセーブには常に含める。
- `noFood` もスキーマ v1 の任意フィールドで、省略時は 0。負値は拒否する。
  食料優先生成のカウンタで、ゲーム内容に影響するためリプレイの
  `gameDigest` にも含める。
- `vfHits` もスキーマ v1 の任意フィールドで、省略時は 0。負値は拒否する。
  venus flytrap の追加ダメージを決めるため、`gameDigest` に含める。
- `flytrapHold` もスキーマ v1 の任意フィールドで、省略時は false。
  flytrap の拘束はターンで解けないため、`gameDigest` に含める。
- `previousRoom` もスキーマ v1 の任意フィールドで、省略時は null。
  指定する場合は現在の階の `rooms` に同じ部屋が含まれなければならない。
  追跡の中間目標と drain life の対象部屋に使うため、`gameDigest` に含める。
- `foundItems` もスキーマ v1 の任意フィールドで、省略時は空リスト。
  pack に入ったことのある ID を保持し、scare monster 巻物の再取得判定と
  `gameDigest` に使う。各 ID は `nextItemId` 未満でなければならず、
  同じ ID を重複させてはならない。
- `knownKinds` と `appearances` はランごとの知識・外見で、`settings.json`
  とは独立している。
- `knownKinds` は重複禁止。
- `appearances` はポーション 14 種・巻物 18 種・杖 14 種・指輪 14 種の
  全 60 種を過不足なく含み、カテゴリごとに正規の外見名を重複なくすべて
  使っていなければならない。
- `messages` は `gameDigest` の対象外。リプレイ検証では状態だけを比較する。

### 3.4 `player`

- `pos`: `{ "x": 0..79, "y": 0..21 }`。
- `hp`, `maxHp`, `strength`, `maxStrength`, `armor`, `level`, `exp`,
  `gold`, `hunger`: 整数。`maxHp >= 1`、`0 <= hp <= maxHp`、
  `maxStrength >= 1`、`0 <= strength <= maxStrength`、`1 <= level <= 21`、
  `exp >= expForLevel level`、`level < 21` なら `exp < expForNext level`、
  `gold >= 0`、`-850 <= hunger <= 2000`
  （`-850` は飢餓死、2000 は胃の上限）。飢餓度がちょうど `-850` なのは
  `Dead Starved` のときだけで、それ以外の結果では `-850` より大きい
  （3.8）。
- `inventory`: `ItemId` の配列。所持順で、長さは 23 以下。重複禁止。
  各 ID は `items` に存在し、`location.kind = "pack"` でなければならない。
- `wielded`, `worn`, `leftRing`, `rightRing`: `ItemId` または `null`。
  指定した ID は `inventory` に含まれ、`location.kind = "pack"` でなければならない。
  さらに `wielded` は `Weapon`、`worn` は `Armor`、左右の指輪は `Ring` の
  アイテムでなければならず、同じ指輪を左右に重複して装備できない。
- `weaponDice`, `weaponSides`, `weaponBonus`, `weaponHitBonus`: 装備武器の
  展開値。武器なしは `weaponDice = 1`, `weaponSides = 4` で両補正とも 0。
  武器ありは `weaponDice` / `weaponSides` が `weaponDamage`、
  `weaponBonus` が武器の `enchant`、`weaponHitBonus` が武器の `hitBonus` に
  一致しなければならない。古いセーブで `weaponHitBonus` を省略した場合は
  `weaponBonus` を既定値として読み込む（その後の再計算一致検証は通常どおり
  行う）。
- `armor`: 装備防具の `armorValue - enchant`。防具なしは 10。
- `ringArmor`, `ringDamage`, `ringAccuracy`, `ringStrength`: 左右の指輪の
  常時補正の合計。装備中の指輪から再計算した値に一致しなければならない。
- `statuses`: `{ "kind": StatusKind, "remaining": Int }`。
  `kind` は `show StatusKind` の安定文字列（`confused`, `poisoned`,
  `sleeping`, `fainted`, `mimicking an object` など）。
  同じ `kind` を重複させず、`remaining >= 0`。

### 3.5 タイル文字コード

セーブ内の `tiles` は表示グリフではなく、状態を一意に表す固定コードを使う。

| 文字 | `Tile` |
| --- | --- |
| `#` | `Rock` |
| `.` | `Floor` |
| `:` | `Corridor` |
| `+` | `Door Closed` |
| `'` | `Door Open` |
| `s` | `Door Secret` |
| `l` | `Door Locked` |
| `<` | `Stairs Up` |
| `>` | `Stairs Down` |

- 表示グリフは `UI/Glyph.idr` が別に決める。セーブの文字を画面に直結しない。
- 未知の文字はロードエラー。将来タイルを追加するときは `save.v2` にする。

### 3.6 `levels[]`

| フィールド | 型 | 説明 |
| --- | --- | --- |
| `depth` | integer | 1..26。重複禁止 |
| `tiles` | array[string] | 22 行 x 80 文字。3.5 の文字コード |
| `explored` | string | 448 文字の小文字 hex（28 x 64 bit） |
| `rooms` | array | `{ "x", "y", "w", "h", "dark" }` |
| `monsters` | array | 3.6.1 |
| `traps` | array | `{ "pos", "kind", "revealed" }` |
| `upStairs` | object/null | `{ "x", "y" }` |
| `downStairs` | object/null | `{ "x", "y" }` |

- `explored` のビット位置は `i = y * 80 + x`。ワードは `i div 64`、
  ビットは `i mod 64` の最下位ビットから。余った 32 bit は 0。
- `tiles` の行数・各行の長さが 22x80 でない場合はロードエラー。
- `levels` は空でなく、先頭要素が現在の階層で、その `depth` が
  `Game.depth` と一致しなければロードエラー。現在の階層は `levels` 内に
  存在する必要がある。`depth` は重複せず、`1..length levels` のちょうど
  集合でなければならない（訪問済み階層は 1 階から最深階まで連続する）。
- `rooms` の各要素は `x >= 0`, `y >= 0`, `w >= 1`, `h >= 1` で、
  `x + w <= 80`, `y + h <= 22` でなければロードエラー。部屋同士は
  重ならず（辺や角の共有は可）、重なる部屋を含む場合もロードエラー。
- モンスター、罠、`upStairs`、`downStairs` の座標は
  `0 <= x < 80` かつ `0 <= y < 22` でなければロードエラー。
- `upStairs` は必須で、その位置のタイルが `Stairs Up` でなければ
  ロードエラー。`downStairs` は深さ 26 未満では必須で位置のタイルが
  `Stairs Down`、深さ 26 では `null` でなければロードエラー。
- 同じ ID のモンスターをラン全体で重複させない。
- 同じ階の中で、モンスター同士は同じ座標を共有せず、罠同士も同じ座標を
  共有しない。重複はロードエラー。

#### 3.6.1 `monsters[]`

- `id`: ラン全体で一意。
- `kind`: モンスター名の安定文字列（例 `"kobold"`, `"venus flytrap"`）。
- `pos`: 現在の座標（`0 <= x < 80`, `0 <= y < 22`）。
- `hp`, `maxHp`: `maxHp >= 1` かつ `1 <= hp <= maxHp`。
- `state`: `"asleep"`, `"awake"`, `"chasing"`, `"fleeing"` のいずれか。
- `statuses`: `player.statuses` と同じ形式。同じ `kind` を重複させない。
- `mimicking an object` は `MimicObject` を持つ Xeroc だけが持てる。
  古いセーブにこの状態がなければ、擬態なしとして復元する。

### 3.7 `items[]`

| フィールド | 型 | 説明 |
| --- | --- | --- |
| `id` | integer | ラン全体で一意 |
| `kind` | string | アイテム種別の安定名（例 `"food ration"`, `"ring mail"`） |
| `location` | object | `floor`, `pack`, `monster` のいずれか |
| `count` | integer | Gold は 1〜260、それ以外は 1 |
| `enchant` | integer | 強化値。武器は -3 以上、防具以外は 0、能力指輪は -1 / +1 / +2、その他の指輪は 0 |
| `cursed` | boolean | 呪い。武器・防具・指輪以外は false。能力指輪の +1 / +2 と固定効果の指輪は条件付き |
| `charges` | integer | 光の杖は 0〜19、それ以外の杖は 0〜7、杖以外は 0 |
| `protected` | boolean | 劣化耐性。防具以外は false |
| `hitBonus` | integer | 武器の命中補正（-3 以上）。略時は武器なら `enchant`、非武器なら 0 |

- `hitBonus` は武器（`Weapon`）の命中補正で、生成時は `enchant` と同じ値に
  なる。武器の `enchant` と `hitBonus` はどちらも -3 以上で、それ未満なら
  ロードエラー。非武器では常に 0 で、非武器に非ゼロの `hitBonus` が
  書かれていればセーブ全体を拒否する。古いセーブで省略されていれば、
  武器は `enchant`、非武器は 0 として読み込む。
- `cursed` は武器・防具・指輪だけが持ち、それ以外の種別で true なら
  ロードエラー。`protected` は防具だけが持ち、それ以外の種別で true なら
  ロードエラー。指輪の `enchant` は保護・筋力・敏捷・ダメージ増加の
  4 種が -1 / +1 / +2、それ以外は 0。能力指輪は +1 / +2 なら
  `cursed` が false、-1 ならどちらでもよい。テレポートとアグレッシブの
  指輪は呪いの有無どちらも、それ以外の指輪は `cursed` が false。
  呪われた武器は `enchant <= -1` かつ `hitBonus == enchant`、呪われた防具は
  `enchant <= -1`。
- `charges` は杖（`Wand`）だけが持ち、光の杖は 0〜19、それ以外は
  0〜7 の範囲、杖以外に非ゼロの値があればロードエラー。`enchant` は
  武器・防具・指輪だけが持ち、それ以外に非ゼロの値があればロードエラー。
- `location` は次のいずれか。
  - `{ "kind": "pack" }`
  - `{ "kind": "floor", "depth": 1..26, "x": 0..79, "y": 0..21 }`
  - `{ "kind": "monster", "monster": MonsterId }`
- `floor` の `depth` は `levels` に存在し、座標は `0 <= x < 80` かつ
  `0 <= y < 22` でなければならない。`monster` の ID は
  `levels[].monsters[].id` に存在しなければならない。
- 識別状態はアイテムごとではなく `game.knownKinds` が持つ。
  アイテムごとの `identified` / `appearance` フィールドは v1 にはない。
- `player.inventory` は `location.kind = "pack"` のアイテムだけを参照し、
  `location.kind = "pack"` のアイテムはすべて `player.inventory` に含まれる。
  どちらかが欠けていればロードエラー。

### 3.8 `over` と `messages`

```json
{ "result": "dead", "cause": { "kind": "monster", "monster": "kobold" } }
{ "result": "dead", "cause": { "kind": "trap", "trap": "arrow" } }
{ "result": "dead", "cause": { "kind": "starved" } }
{ "result": "dead", "cause": { "kind": "drained" } }
{ "result": "dead", "cause": { "kind": "other", "text": "..." } }
{ "result": "won" }
```

- `over` が `null` 以外なら、それ以降の `step` は no-op。
- `over` が `{ "result": "dead", ... }` のときは `player.hp` が 0、
  それ以外（`null` または `won`）では `player.hp >= 1` でなければ
  ロードエラー。死因が `starved` のときは `player.hunger == -850`、
  それ以外では `player.hunger > -850` でなければロードエラー。
  `won` のときは `depth == 1` で、`items` に `kind = "amulet"` かつ
  `location.kind = "pack"` のアイテムがなければロードエラー。
- 死因がモンスターなら現在の階にその種族のモンスターが、罠なら現在の階に
  その種別の罠がなければロードエラー。
- 死亡・勝利時は `App.Update.persistRun` が `save.json` と
  `autosave.json` を削除する。死亡後の復活には使えない。

```json
{ "turn": 1240, "kind": "combat", "text": "You hit the kobold." }
```

- `turn` は 0 以上 `Game.turn` 以下の整数。負値や未来のターンはロードエラー。
- `kind`: `combat`, `item`, `system`, `warning`, `story`。
- `key` と `args` は M5 スライス 2 で追加した安定したメッセージ識別子と
  引数。`key` は `damage`, `hit-monster`, `descend-level` などの文字列で、
  `args` は同じ順序の文字列配列。英語の `text` は常に保存する。
- `key` / `args` のない旧セーブは `key = ""`, `args = []` として読み込み、
  保存済みの英語 `text` をそのまま表示する。未知の `key` も同じ経路で
  `text` にフォールバックする。
- 最大 200 件。`Game.messages` は新しいものが先頭なので、ファイル上も新しい順。
- メッセージは `gameDigest` の対象外。`text` は言語切替の影響を受けない。

## 4. リプレイスキーマ `lambda-rogue.replay.v1`

### 4.1 例

```json
{
  "schema": "lambda-rogue.replay.v1",
  "gameVersion": "0.1.0",
  "seed": "0123456789abcdef",
  "commands": [
    { "type": "Move", "dir": "N" },
    { "type": "PickUp" },
    { "type": "Quaff", "item": 3 }
  ]
}
```

ファイル上の `commands` はプレイ順である。`Core.Replay` の内部表現は
記録を O(1) にするため新しい順なので、`Persist.Replay` が書き込み時に
`replayCommands` で反転し、読み込み時に再び反転する。

現在の v1 は `seq`、実行前ターン、開始位置、チェックポイント、最終結果を
持たない。これらは将来の v2 で追加する。

### 4.2 コマンド

`type` は `Core.Command` の構築子名。引数は次の通り。

| `type` | 追加フィールド |
| --- | --- |
| `Move` | `dir`: `N`, `NE`, `E`, `SE`, `S`, `SW`, `W`, `NW` |
| `Wait`, `Search`, `PickUp`, `Descend`, `Ascend` | なし |
| `Quaff`, `Read`, `Eat`, `Wield`, `Wear`, `PutOnRing`, `TakeOff`, `Drop` | `item`: `ItemId` |
| `Throw`, `Zap` | `item`: `ItemId`, `dir`: 方向 |

- `ItemId` は整数の JSON 数値。現在の ID は小さく、読み込み側は
  整数として正確に表せる 32-bit 値だけを受け付ける。
- キー入力ではなく `Command` を記録する。キーバインド変更でリプレイが壊れない。
- 表示言語はリプレイに保存しない。`--lang` や `settings.json` を変えても
  コマンド列と `gameDigest` は同じで、再生時のログ表示だけが変わる。
- UI のモーダル、ログスクロール、ヘルプ閲覧は記録しない。
- 不成立だったコマンドも記録する。警告メッセージの再現に必要。
- 未知の `type`、必須フィールドの欠落、不正な方向、文字列の item ID は
  ファイル全体の拒否につながる。

### 4.3 検証とバージョン

- `schema` は `lambda-rogue.replay.v1` と完全一致しなければならない。
- `gameVersion` は実行中の `LambdaRogue.Version.version` と完全一致しなければ
  ならない。欠落・不一致のファイルは `Nothing` として拒否する。
- `seed` は 16 文字の小文字 hex。`Persist.Codec` の `seedFromHex` で解析する。
- `commands` は配列で、各要素が 4.2 のいずれかに一致しなければならない。
- `replayFromText` は JSON 自体の構文エラーも `Nothing` にする。
- 将来の `replay.v2` は変換ツールを別に用意する。v1 の読み込みを壊さない。

### 4.4 ファイル名と一覧

- 保存名は `<seedHex>-<utcSeconds>.replay.json`。
  例: `0123456789abcdef-1700000000.replay.json`。
- `utcSeconds` は表示・一覧用のメタデータで、リプレイの内容や
  `gameDigest` には含めない。
- `Persist.Replay.listReplayFiles` は `replays/` 内の
  `.replay.json` だけを辞書順で返す。`F5` のリプレイ一覧はこの結果を
  新しい順に表示し、選択したファイルを `loadReplayFile` で読み込む。
  壊れたファイルは一覧にエラーを表示し、ゲームは継続する。
- 再生位置のシークは保存形式ではなくメモリ内の操作で、`Replay` の
  `seed` と `commands` から prefix を再実行して状態を作る。
  ファイルの書き換えや `gameDigest` の変更は行わない。
- 保存前に `replays/` を作成する。失敗してもゲーム終了処理は継続する。

### 4.5 メモリ内リプレイと検証

```idris
record Replay where
  seed : Bits64
  commands : List Command   -- 新しい順

runReplay : Replay -> Game
gameDigest : Game -> String
replayMatches : Replay -> Game -> Bool
seedHex : Bits64 -> String
```

- App は `step` に渡した `Command` を `recordCommand` で記録する。
  終了後のコマンドは記録しない。
- ゲーム終了時に一度だけ `runReplay` を実行し、`gameDigest` を比較する。
  結果は `replayOk : Maybe Bool` としてスコア画面に出す。
- `gameDigest` は `Game.messages` を除く状態の FNV-1a 64-bit で、
  16 文字 hex。チェックポイント列や `messagesHash` はまだ持たない。
- ゲーム終了へ遷移した瞬間、`App.Update.persistRun` が戦績の追記と
  リプレイの保存を `Perform` で行う。書き込み失敗はゲーム終了処理を
  止めない。
- `seed` の JSON 表現は 16 文字 hex とし、`seedHex` を
  その唯一の整形関数にする。

## 5. セッションロックと復旧（実装済み）

`session.lock` は実行中プロセスの PID と起動時刻を JSON で持つ。

```json
{
  "pid": 12345,
  "startedAt": "2026-11-04T12:00:00Z"
}
```

- 起動時、セーブを読む前に `Persist.Save.acquireSessionLock` が
  `session.lock` を取得する。
- 既存ロックの PID が生きていれば（`kill(pid, 0)` が成功、または `EPERM`）、
  別インスタンスとみなして起動を拒否する。メッセージを出して終了する。
- PID が存在しない（`ESRCH`）、または JSON が壊れている場合は stale とみなし、
  ロックを置き換えて続行する。
- 正常終了時に `releaseSessionLock` が自分が持つロックだけを削除する。
  クラッシュ時は残るが、次回起動時に stale 判定される。
- `hostname` と `bootId` は持たない。PID 再利用の厳密な判定はせず、
  生存している PID は安全側で「実行中」とみなす。
- 読み込みの優先順位:
  1. `--seed` が指定されていれば、`save.json` / `autosave.json` を削除し、
     その seed で新しいランを開始する。
  2. `save.json` があれば読み込んで削除する。
  3. なければ `autosave.json` を読み込んで削除する。
  4. どちらもなければ、起動時刻（UTC ナノ秒）と PID から seed を生成して
     `newGame` を開始する。
- 復旧確認のダイアログはなく、起動時に自動で再開する。復旧したことは
  `SystemMsg` としてログの先頭に追加する。メッセージは `gameDigest` の
  対象外なので検証結果を変えない。
- 死亡・勝利時は `save.json` と `autosave.json` を削除する。
  ロックはプロセスが終了するまで保持する。

## 6. アトミック書き込み（セーブのみ実装済み）

1. 同じディレクトリに `<path>.tmp.<pid>` を作る。
2. JSON を書き、`fsync` する。
3. 既存ファイルを `.bak` に rename する（あれば）。
4. 一時ファイルを本体に rename する。
5. ディレクトリを `fsync` する。
6. 失敗時は一時ファイルを削除し、元のファイルを残す。

- 実装は `Persist.Save.atomicWrite`。手動セーブとオートセーブが使う。
- `settings.json`、`scores.jsonl`、リプレイファイルはこの手順を使わず、
  `writeFile` / `appendFile` で直接書き込む。
- セーブはターン境界（`step` の後、メッセージ確定後）にだけ行う。
- `autosave.json` は 10 ターンごと（`Game.turn mod 10 == 0` になる
  前進ターン）と終了時に書く。クラッシュで失うのは最大 9 ターン。
- セーブ中にクラッシュしても、`.bak` と rename の順序で旧ファイルが残る。
- 書き込みに失敗してもゲームは継続する。

## 7. 戦績 `scores.jsonl`

1 行 1 レコードの JSON Lines。ファイル上は古い順で、`appendFile` で追記する。
`loadScores` は読み込み後に反転して新しい順にし、`finalScore`（`gold`
フィールド）の降順で上位 10 件だけを `App.Model.scores` に入れる。
同点は新しい順を保つ。ファイル自体は全件追記の履歴のまま残す。

```json
{"schema":"lambda-rogue.score.v1","seed":"0123456789abcdef","depth":7,"level":5,"exp":123,"gold":87,"turns":1240,"result":{"result":"dead","cause":{"kind":"monster","monster":"dragon"}}}
{"schema":"lambda-rogue.score.v1","seed":"fedcba9876543210","depth":1,"level":1,"exp":0,"gold":0,"turns":12,"result":{"result":"won"}}
```

- `schema` は `lambda-rogue.score.v1`。一致しない行は読み飛ばす。
- `seed` は 16 文字の小文字 hex。
- `depth`, `level`, `exp`, `gold`, `turns` は整数。`depth` は 1..26、
  `level` は 1..21、`exp`・`gold`・`turns` は 0 以上でなければならない。
- `result` は `gameOverToJSON` と同じ形。
  - 勝利: `{"result":"won"}`
  - 死亡: `{"result":"dead","cause":...}`。`cause` は
    `{"kind":"monster","monster":"dragon"}`、`{"kind":"trap","trap":"bear"}`、
    `{"kind":"starved"}`、`{"kind":"drained"}`、
    `{"kind":"other","text":"..."}` のいずれか。
- 死因は `result.cause` に保存し、スコア画面の `Cause` / `死因` 列に表示する。
  勝利の行は死因を持たないため、その列は空になる。
- 書き込みは `appendScoreAt`（`appendFile`）。`fsync` とロックは未実装。
  同時書き込みは単一プロセス前提とする。
- 空行・空白だけの行・JSON として壊れた行・スキーマ不一致の行はスキップする。
  ファイル全体を失わない。警告 UI はまだない。
- `Score` は seed、深度、レベル、経験値、金、ターン、結果（勝利/死亡と
  死因）を持つ。名前、殺害数、プレイ日時、ゲームバージョンはまだ保存しない。
- スコア画面は `App.Model.scores` の上位 10 件を表示する。ゲーム終了時も
  `topScores 10` を通すため、表示とメモリ上の一覧は同じ順序になる。
  並び替え UI は未実装。
- 起動時に `Main` が `loadScores` を呼ぶ。ゲーム終了時は
  `App.Update.persistRun` が `appendScore` と `saveReplay` をまとめて実行する。

## 8. 検証

### 8.1 セーブ（実装済み）

- `schema` / `gameVersion` / `kind` が既知。`gameVersion` は実行中の版と一致。
- `savedAt` が空でない。
- `seed` 16 文字、`rng` 32 文字、`explored` / `visible` 448 文字の
  小文字 hex。
- `turn >= 0`、`0 <= quietTurns <= turn`、`1 <= depth <= 26`。
- `0 <= noFood <= depth`、`vfHits >= 0`。`flytrapHold` が true なら
  現在の階に `VenusFlytrap` がいる。`vfHits` は flytrap がいなくても
  0 以上ならよい。
- `levels` の `depth` が一意で、現在の `depth` を含む。`levels` の先頭は
  現在の階層で、その `depth` は `Game.depth` と一致する。`depth` は
  `1..length levels` のちょうど集合で、階層の抜けがない。
- `tiles` が 22x80、文字コードが既知。
- 各階の `rooms` は正の幅・高さを持ち 80x22 の範囲に収まり、互いに
  重ならない。
- プレイヤー、モンスター、罠、`upStairs` / `downStairs`、床アイテムの
  座標が `0 <= x < 80` かつ `0 <= y < 22`。各階に `upStairs` があり、
  その位置は `Stairs Up`。`downStairs` は深さ 26 未満で存在して位置は
  `Stairs Down`、深さ 26 では `null`。階段はその階のいずれかの部屋の
  内側にある。
- 同じ階でモンスターの座標が重複せず、罠の座標も重複しない。
  `revealed` が true の罠のマスはその階で探索済み。
- モンスター ID がラン全体で一意。`maxHp >= 1`、`1 <= hp <= maxHp`、
  状態が既知、状態異常が重複しない。モンスターの状態異常は
  `Confused` / `Held` / `Slowed` / `Hasted` / `Mimicking` / `Cancelled` の
  いずれかで、`Confused` は `remaining == 0`、`Held` / `Mimicking` /
  `Cancelled` は 1、`Hasted` / `Slowed` は 1〜20。`Mimicking` は
  `MimicObject` 能力を持つ種別だけが持ち、`Mimicking` と `Cancelled` は
  共存せず、`Held` を持つモンスターの状態は `Chasing`。
- アイテム ID が一意で、アミュレットは全体で 1 個以下。Gold の `count` は
  1〜260、それ以外は 1。Gold は `InPack` にならない。
  `cursed` は武器・防具・指輪だけ、
  `protected` は防具だけが持てる。指輪の `enchant` は能力指輪 4 種が
  -1 / +1 / +2、それ以外は 0。光の杖の `charges` は 0〜19、
  それ以外の杖は 0〜7、杖以外の `charges` は 0。武器の `enchant` と
  `hitBonus` は -3 以上。武器・防具・指輪以外の `enchant` は 0。
  非武器の `hitBonus` は 0。
- `inventory` の長さ <= 23、ID が重複せず、`items` に存在し、
  `location.kind = "pack"`。逆に、`location.kind = "pack"` の全アイテムが
  `inventory` に含まれ、その ID は `foundItems` にも含まれる。
- プレイヤーの `maxHp >= 1`、`maxStrength >= 1`、`1 <= level <= 21`、
  `exp >= expForLevel level`、`level < 21` なら `exp < expForNext level`、
  `-850 <= hunger <= 2000`。状態異常はプレイヤー到達可能な種別
  （`Confused` / `Blinded` / `Hasted` / `SeeInvisible` / `DetectMonsters` /
  `DetectFood` / `DetectMagic` / `Invisible` / `Held` / `Sleeping` /
  `Hallucinating` / `Levitated` / `ConfuseNext` / `Fainted`）だけで、
  `remaining` は 1 以上で、上限は混乱 20、目眩まし・幻覚・透明視 892、
  加速 7、モンスター感知 20、食料・魔法感知 2、透明 20、拘束 4、睡眠 9、
  浮遊 31、気絶 11、`ConfuseNext` は 1。
- 装備中の ID は `inventory` に含まれ、`location.kind = "pack"`。
  スロットの種別（武器・防具・指輪）が一致し、左右に同じ指輪がない。
- `weaponDice` / `weaponSides` / `weaponBonus` / `weaponHitBonus`、`armor`、
  指輪の常時補正が装備から再計算した値と一致する。
- `previousRoom` がある場合、現在の階の `rooms` に同じ部屋が含まれる。
- 可視範囲 `visible` の全ビットが現在の階の探索済み範囲 `explored` に
  含まれる。現在の階でプレイヤーが立つマスも探索済み。各階の上り階段の
  マスも探索済みで、現在の階以外では下り階段のマスも探索済み。
- `knownKinds` に重複がなく、食料・金貨・アミュレットを含まない。
- `appearances` は全 60 種を過不足なく含み、各種別が対応カテゴリの外見名を
  重複なくすべて使う。
- `foundItems` に重複がなく、各 ID は `nextItemId` 未満。パックから
  消えた ID は残っていてよい。
- `nextMonsterId` / `nextItemId` が既存の最大 ID より大きい。
- 床アイテムの `depth` が `levels` に存在し、その階の位置のタイルが
  通行可能。モンスター所持の ID が実在する。
- `over` が `null` か、既知の結果・死因。死亡結果では `player.hp == 0`、
  生存中・勝利では `player.hp >= 1`。飢餓死では `player.hunger == -850`、
  それ以外では `player.hunger > -850`。勝利結果では `depth == 1`、現在の
  階の上り階段にいて、pack にアミュレットを持つ。モンスターによる死因では
  現在の階にその種族がいて、攻撃可能な位置にいるか火炎ブレス能力を持つ。
  罠による死因ではプレイヤーのマスに発見済みのその種別の罠があり、
  種別は `ArrowTrap` / `DartTrap` か深度 26 の `TrapDoor` である。
  `OtherDeath` は理由が `"killed by a bolt"` のときだけ受理し、
  `Drained` は受理しない。
- `messages` が 200 件以下で、各メッセージの `turn` が 0 以上
  `Game.turn` 以下であり、`turn` が新しい順（等しいか減少）に並ぶ。
- プレイヤーの位置が写像範囲内で、現在の階のそのタイルが通行可能または
  開扉可能。現在の階のどのモンスターもプレイヤーと同じマスにいない。
- モンスターの位置が写像範囲内で、現在の階のそのタイルが通行可能。
  最大 HP は種別の `level` d8 の範囲内。罠の位置も写像範囲内で、
  現在の階のそのタイルが `Floor` または `Corridor`。
- `PersistTest` がスキーマ・種別・バージョン・`savedAt` の検証、
  JSON/テキスト往復、不正な ID カウンタ、存在しない所持品、
  `inventory` にない装備、装備種別の不一致、左右の指輪の重複、
  派生値の改ざん、武器の命中補正の改ざん、分割強化値の往復、
  非武器の命中補正拒否、省略時の旧セーブ既定値、非正の最大 HP・筋力・
  上限超過のレベル・飢餓度、HP 0 のモンスター、範囲外の座標、
  負の部屋座標・ゼロ幅・負の高さ・右端/下端/巨大 x はみ出し・部屋の重なり
  の拒否と境界に収まる部屋の受理、`previousRoom` の往復、ファイル往復、
  `.bak`、壊れたファイル、欠損ファイルを検証する。
- `knownKinds` の重複、`appearances` の欠落・重複種別・未知の外見名・
  カテゴリ内の重複名・外見対象外の種別を拒否し、一意な `knownKinds` の
  セーブを受理することを検証する。
- `foundItems` の重複を拒否し、一意な `foundItems` のセーブを受理することを
  検証する。
- メッセージの負の `turn` と `Game.turn` を超える `turn` を拒否し、
  `turn = 0` のセーブを受理することを検証する。
- メッセージの `turn` が新しい順でないセーブを拒否し、同じターンを
  含む新しい順のセーブを受理することを検証する。
- 範囲外のプレイヤー位置を拒否し、岩の上のプレイヤーを拒否、
  閉じたドアの上のプレイヤーを受理することを検証する。
- 範囲外の床アイテムを拒否し、岩の上の床アイテムを拒否、床の上の
  床アイテムを受理することを検証する。
- `quietTurns > turn` を拒否し、`quietTurns = turn` のセーブを受理することを
  検証する。
- 同じ階の同じマスに重なるモンスター・罠を拒否し、位置が異なるモンスターと
  罠を含むセーブを受理することを検証する。
- 岩の上と閉じたドアの上にいるモンスターを含むセーブを拒否することを
  検証する。
- 種別の HP 範囲を超えるモンスターを含むセーブを拒否し、範囲の上限
  ちょうどのモンスターを含むセーブを受理することを検証する。
- プレイヤーの `Cancelled` とモンスターの `Blinded` を拒否し、プレイヤーの
  `Held` とモンスターの `Slowed` を受理することを検証する。
- 残り 0 のプレイヤー状態異常と残り 1 のモンスター混乱を拒否し、
  `ConfuseNext` 1 のプレイヤーと残り 0 のモンスター混乱を受理することを
  検証する。
- 呪われたポーションと保護されたポーションを拒否し、呪われた武器と
  保護された防具を受理することを検証する。
- 0 強化の能力指輪と強化された固定効果の指輪を拒否し、-1 の能力指輪と
  0 強化の固定効果の指輪を受理することを検証する。
- 個数 2 のポーションと 261 枚の金貨を拒否し、個数 1 のポーションと
  25 枚の金貨を受理することを検証する。
- アミュレットを 2 個含むセーブを拒否し、床に 1 個だけ置かれた
  アミュレットを含むセーブを受理することを検証する。
- パック内の金貨を含むセーブを拒否し、モンスターが所持する金貨を含む
  セーブを受理することを検証する。
- `enchant` -4 の武器と `hitBonus` -4 の武器を拒否し、`enchant` /
  `hitBonus` が -3 の武器と `enchant` 2 / `hitBonus` -3 の武器を受理する
  ことを検証する。
- 既知の食料・金貨・アミュレットを含むセーブを拒否し、既知の武器・防具を
  含むセーブを受理することを検証する。
- +1 の呪われた能力指輪と呪われた固定効果の指輪を拒否し、呪いのない
  +2 能力指輪と呪いを解かれた -1 能力指輪を受理することを検証する。
- 強化 0 の呪われた武器・防具と `hitBonus` が `enchant` と異なる呪われた
  武器を拒否し、呪いを解かれて強化値が分かれた武器と負の強化値の
  呪われた防具を受理することを検証する。
- 21 ターンの混乱、3 ターンの魔法感知、32 ターンの浮遊を拒否し、20 ターンの
  混乱と 11 ターンの気絶を受理することを検証する。
- 上り階段を探索していないセーブを拒否し、プレイヤーのマスと上り階段だけを
  探索済みにしたセーブを受理することを検証する。
- 現在階以外の下り階段が未探索のセーブを拒否することを検証する。
- `foundItems` に記録のないパック内アイテムを持つセーブを拒否し、パックから
  消えた発見済み ID を持つセーブを受理することを検証する。
- flytrap のいない拘束セーブを拒否し、flytrap のいない `vfHits > 0` の
  セーブを受理することを検証する。
- 深度を超える `noFood` のセーブを拒否し、`noFood` が深度に等しいセーブを
  受理することを検証する。
- 睡眠中の拘束モンスターと `Mimicking` / `Cancelled` を併せ持つ Xeroc を
  拒否し、`Chasing` の拘束モンスターと変身中の Xeroc を受理することを
  検証する。
- 未探索マスの発見済み罠を拒否し、探索済みマスの発見済み罠を受理することを
  検証する。
- 上り階段を外れた勝利、隠れた罠による死、別マスの発見済み罠による死を
  拒否し、発見済み罠の上で死んだセーブを受理することを検証する。
- 遠くのモンスターによる死を拒否し、隣接モンスターと遠くの火炎ブレス
  Dragon による死を受理することを検証する。
- Bear 罠による死と深度 1 の落とし戸罠による死を拒否し、DartTrap と
  深度 26 の落とし戸罠による死を受理することを検証する。
- 反射ビーム死を受理し、到達不能な毒死・Drained・未知の `OtherDeath` を
  拒否することを検証する。
- 開いたドア・上り階段・下り階段の上の罠を拒否することを検証する。
- 部屋の外の上り階段・下り階段を拒否し、角の部屋に階段を置いたセーブを
  受理することを検証する。
- 岩の上と閉じたドアの上にある罠を含むセーブを拒否することを検証する。
- プレイヤーと同じマスにいるモンスターを含むセーブを拒否し、隣のマスに
  いるモンスターを含むセーブを受理することを検証する。
- 探索済みでないマスを可視にしたセーブを拒否し、可視範囲が空のセーブを
  受理することを検証する。
- 探索済み範囲が空のセーブを拒否し、プレイヤーのマスだけを探索済みに
  したセーブを受理することを検証する。
- 現在の階層が `levels` の先頭にないセーブを拒否し、先頭が現在の階層と
  一致するセーブを受理することを検証する。
- インベントリにない pack アイテム、非杖の `charges`、非装備品の `enchant`
  を拒否し、正しい pack アイテムを含むセーブを受理することを検証する。
- 光の杖 20 充填とそれ以外の杖 8 充填を拒否し、光の杖 19 充填と
  それ以外の杖 7 充填を受理することを検証する。
- 結果が `null` なのに HP 0 のセーブ、死亡結果なのに HP が正のセーブを
  拒否し、HP 0 の死亡セーブと HP が正の勝利セーブを受理することを検証する。
- 1 階を欠くセーブと、階層の途中に抜けがあるセーブを拒否することを
  検証する。
- アミュレットを持たない勝利セーブを拒否し、pack にアミュレットを持つ
  勝利セーブを受理することを検証する。
- レベルに対して経験値が不足するセーブと、次のレベルに届く経験値を
  持つセーブを拒否し、閾値ちょうどのセーブを受理することを検証する。
- 飢餓死なのに飢餓度が `-850` でないセーブ、飢餓死以外の死亡で飢餓度が
  `-850` のセーブ、生存中で飢餓度が `-850` のセーブ、深さ 2 以上での
  勝利セーブを拒否し、飢餓度 `-850` の飢餓死セーブを受理することを
  検証する。
- 上り階段がないセーブ、26 階未満で下り階段がないセーブ、上り階段が
  下り階段のタイルを指すセーブを拒否することを検証する。
- 現在の階にいるモンスター・罠による死亡セーブを受理し、いない種族・
  種別による死亡セーブを拒否することを検証する。
- 数コマンド進めたゲームを保存し、読み込み後の `gameDigest` が元の状態と
  一致することを検証する。`FuzzTest` はランダムなコマンド列の各実行後に
  `validGame` を要求する。

### 8.2 リプレイ（実装済み）

- `schema` が `lambda-rogue.replay.v1` と一致する。
- `gameVersion` が実行中の版と一致する。
- `seed` が 16 文字の小文字 hex。
- `commands` が配列で、各要素の `type` と引数が 4.2 の表に一致する。
- 実行時に各コマンドの ID がその時点の `Game` に存在するか検証する。
  存在しなければ `step` は警告メッセージを出し、ゲーム状態を進めない。
- `PersistTest` が JSON/テキストの往復、全コマンド種別、未知スキーマ、
  バージョン不一致、未知コマンド、不正方向、ファイル往復、
  壊れたファイルの拒否を検証する。
- チェックポイントと `messagesHash` はまだない。

### 8.3 戦績（実装済み）

- `schema` が `lambda-rogue.score.v1` と一致する。
- `seed` が 16 文字の小文字 hex。
- 数値フィールドが整数で、`depth` は 1..26、`level` は 1..21、
  `exp`・`gold`・`turns` は 0 以上。`result` が 7 節の形に一致する。
- 壊れた行はスキップし、前後の有効な行を残す。
- `PersistTest` が勝利/死亡の往復、JSON Lines の追記と読み込み順、
  壊れた行のスキップ、範囲外の数値の拒否、欠損ファイル、未知スキーマを
  検証する。

## 9. 未決事項

- `messages` の保持件数は 200 件で固定した。セーブに含める範囲も同じ。
- `messagesHash` は未実装。リプレイ検証は `gameDigest` の状態比較だけ。
- リプレイの一覧・選択 UI、チェックポイント、シーク。
- スコアの名前・殺害数・日時・並び替え UI。
- スコアの同時書き込みが必要になったときのロック方式。
- `settings.json` のアトミック書き込み。
- PID 再利用を厳密に扱うための `bootId` / プロセス開始時刻の記録。
- セーブの暗号化・改ざん検知は非目標。ローカルゲームの利便性を優先する。
