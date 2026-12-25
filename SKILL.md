---
name: herdr-tasks
description: >-
  Rex の session / worktree を使って、与えられたタスクを完遂まで面倒を見る。
  トリガー: "herdr-tasks", "/herdr-tasks", "Rex でタスクを進めて",
  "このタスクを別 session でやって"。使用場面: (1) 独立したタスクを専用
  session に切り出したい、(2) 複数リポジトリにまたがる修正、
  (3) 時間のかかる実装を別セッションに任せて手元を空けたい
---

# herdr-tasks

タスクを受け取ったら、Rex 上に原則 **1 タスク = 1 session** の専用 session を作り、
root window に常駐する **coordinator** にタスク完遂までの責任を持たせる。作業対象ごとに
同じ session 内へリポジトリ別の worktree window を作って **worker** を立て、
coordinator がそれらを取りまとめる。

全タスクを束ねる **supervisor** は別スキル `herdr-supervisor`（同リポジトリの
`skills/herdr-supervisor/`）で起動する。手順書は `supervisor.md` にある（→ ADR 0006）。

Rex 上で pi を起動する。[Rex の運用](docs/backends.md)を参照。

## 役割

| 役割 | 居場所 | 責任 |
|---|---|---|
| 呼び出し元 | 現在の block | タスク仕様書を書き、coordinator を起動し、起動報告をして手を引く |
| coordinator | タスク専用 session の root window（cwd はタスクディレクトリ） | タスク完遂までの責任。worker の起動・監視・検証・取りまとめ |
| worker | 作業単位ごとの worktree window | その作業単位の実装・テスト・コミット |

- **coordinator は実装しない。** 呼び出し元のリポジトリが対象に含まれていても、対象が 1 つでも、
  必ず対象リポジトリの worktree window と worker を作る（→ ADR 0005）。
- 同じホストならタスク session に window を追加する。[別ホストの worker](docs/backends.md#別ホストの-worker) は coordinator が相手に専用 session を作る。
- coordinator と worker は別プロセスであり、会話文脈は引き継がれない。渡せるのは **ファイルのパス** だけである。
- **手順書へ戻る道はタスクディレクトリの `AGENTS.md` / `CLAUDE.md` が持つ。** 会話文脈を失った
  agent が、次のセッションの開始時にそれを読んで自分で手順書へ戻る（→ ADR 0005）。
- **worker は 1 PR の単位で立てて、その単位が終わったら閉じる。** 使い回さない（→ ADR 0004）。

## 前提条件

```bash
B="<このスキルへの絶対パス>/scripts/backend.sh"  # 実行時は展開した絶対パスを直接書く
"$B" detect
```

Rex terminal と判定できなければ中止する。対応バージョンと接続先は [Rex の運用](docs/backends.md) で確認する。

## 命名規則

タスク名を 1 つ決め、そこからすべてを導出する。

| 用途 | 形式 | 例 |
|---|---|---|
| タスク名（issue 関連） | `#<issue番号>-<slug>` | `#42-add-retry-to-uploader` |
| タスク名（その他） | `<slug>` | `add-retry-to-uploader` |
| session / worker window のラベル | 各 agent 名 | `coord-42-add-retry` / `work-add-retry` |
| ブランチ名 | `issue-<issue番号>-<slug>` / `<slug>` | `issue-42-add-retry-to-uploader` |
| タスクディレクトリ | `~/.local/state/herdr-tasks/<タスク名>/` | |
| coordinator agent 名 | `coord-` + 短縮 | `coord-42-add-retry` |
| worker agent 名 | `work-` + 作業単位のブランチ名 | `work-add-retry` |

- slug は英小文字・数字・ハイフンで、タスク内容が読み取れる 3〜5 語程度にする。
- ブランチ名に `#` は使わない。ディレクトリ名には使う（シェルでは必ずクォートする）。
- **worker まわりは「担当」ではなく「作業単位」で名付ける**（→ ADR 0004）。
  worker worktree は `$TASK_DIR/worktrees/<ブランチ名>` に置く。
  複数リポジトリにまたがるタスクでブランチ名が衝突する場合は、リポジトリ名を前に足す。
- agent 名から `#` を除き、slug を短縮して `[a-z][a-z0-9_-]{0,31}` に収める。`inspect` で予約名を確認し、同じ稼働枠で名前を再利用しない。

## 呼び出し元の手順

### 1. タスク名とブランチ名を決める

issue 由来かどうかを判断し、上の命名規則に従って `TASK_NAME` と `BRANCH` を決める。
判断に迷うほど内容が曖昧な場合は、ここでユーザーに一度確認する。

### 2. タスクディレクトリと仕様書を作る

```bash
TASK_DIR="$HOME/.local/state/herdr-tasks/$TASK_NAME"
mkdir -p "$TASK_DIR/notes/workers"
"$B" claim "$TASK_DIR"
```

claim が拒否されたら新規作成しない。[停止と再開](docs/backends.md#停止と再開)に従い実体を確認する。

`$TASK_DIR/TASK.md` に以下を書く。**coordinator が受け取れる文脈はこのファイルだけ**なので、
会話の中で決まったことを省略せずに書き切る。

- **タスク名 / ブランチ名**
- **現在地** — **空の節として最初に置く。** ここは coordinator が埋める場所であり、
  呼び出し元は枠と「この節が以下の本文より優先する」という一文だけを書く。
  タスクが進むと本文の前提は決定に覆される。**覆した coordinator がここを直す**
  （→ `coordinator.md`「記録を訂正する」）。枠が無いと、直す先が無いまま本文だけが古くなる。
- **背景** — なぜこれをやるのか。会話で共有された前提。
- **ゴール** — 完了時に何が成立していれば良いか。
- **対象リポジトリ** — `ghq` のフルパスと、それぞれの担当範囲。未確定なら「調査対象」と明記する。
- **リポジトリ間の依存関係** — どちらを先に確定させる必要があるか。無ければ「なし（並列可）」。
- **制約・方針** — 既存の設計方針、触ってはいけない箇所、踏襲すべき既存実装。
- **完了条件** — 通すべきテストコマンドを具体的に書く。
- **参考情報** — issue URL、関連ファイル、既存の議論、ADR。
- **実行環境** — このスキルが置かれているディレクトリの絶対パス。coordinator と worker が
  手順書を読むために使う。役割別の agent / モデルをこのタスクだけ変えるなら、起動前に[設定行](docs/backends.md#役割別の-agent-とモデル)をここに書く。session ID・root block ID・起動した agent とモデルは起動時の事実として追記する。
  ユーザーがこのタスクを poteto-mode で進めるよう指定した場合だけ、この節に
  `- poteto-mode: 有効` を 1 行追加する。指定が無ければ行ごと省略する。有効化する前に
  `~/.agents/skills/poteto-mode/SKILL.md` が読めることを確かめる。

タスクディレクトリの記録は **変更頻度で 3 つに分かれている**（→ `coordinator.md` 手順 3）。
残る 2 つも、呼び出し元がここで用意する。

- `$TASK_DIR/STATE.md` — **枠だけ作る。** 1 行目に状態行 `状態: 進行中` を置き、
  続けて状態表の見出しと「次にやること」「未解決の要判断」の見出しを置き、中身は空にする。
  coordinator が毎回上書きする。
- `$TASK_DIR/PROGRESS.md` — 空で作る。日付つきの時系列で、coordinator が追記していく。

```markdown
状態: 進行中

# STATE

## 状態表

## 次にやること

## 未解決の要判断
```

**呼び出し元は状態行のほかに中身を書かない。** STATE.md の状態表が空であることが、
coordinator の新規開始判定の材料になる。状態行は、タスクの外から状態を機械的に読むための
1 行であり、以降は coordinator が更新する（→ `coordinator.md` 手順 3「状態行」）。
起動した直後から一覧に「進行中」として載せるため、最初の値は呼び出し元が入れる。

タスクディレクトリに残したものが、coordinator の会話文脈が失われたときの唯一の手掛かりになる。
会話でしか共有されていない前提は、ここで必ず書き出す。

記録を置いても、**それを読む理由が失われれば同じことである。** セッションをクリアした
coordinator や worker は、手順書のパスをプロンプトで受け取ったこと自体を忘れている。
タスクディレクトリに入口を置き、次のセッションの開始時に自動で読ませる。

```bash
<スキルのパス>/scripts/write-task-agents.sh "$TASK_DIR"
```

`$TASK_DIR/AGENTS.md`（役割の見分け方と読むべき手順書）と、それを `@` で読み込むだけの
`$TASK_DIR/CLAUDE.md` を生成する。worker の worktree はこのディレクトリの下に作るため、
同じファイルが worker にも届く。何度実行してもよい。手で書かれた同名ファイルは上書きしない。

### 3. 対象リポジトリを特定する

```bash
ghq list --full-path
```

タスクに関係しそうなリポジトリを絞り込み、必要なら中を検索して確証を得てから TASK.md に明記する。
ここで特定しきれない部分だけを「調査対象」として残す。

### 4. coordinator を起動する

**cwd は常にタスクディレクトリである。** 呼び出し元のリポジトリが対象に含まれていても、
そのリポジトリの worktree を coordinator の root window にしない。coordinator は実装せず、
対象リポジトリは 1 つでも worker が担当する（→ ADR 0005）。

[役割別の設定](docs/backends.md#役割別の-agent-とモデル)を確認して起動する。既定は pi / Opus。
1 回だけ上書きするなら両方に同じ `--agent` / `--model` を付ける。

```bash
"$B" model-plan "$TASK_DIR" coordinator
"$B" start "$TASK_DIR" "$COORD_NAME"
```

応答の session / block ID、agent とモデルを TASK.md の「実行環境」に記録する。
結果不明なら再試行しない。poteto-mode の委譲は [連携規則](harness/poteto-mode.md) に従う。

### 5. タスクを渡す

```bash
"$B" prompt "$TASK_DIR" "$COORD_NAME" \
  "あなたはこのタスクの coordinator です。まず <スキルのパス>/coordinator.md を読み、次に $TASK_DIR/TASK.md を読み、その手順に従ってタスクを完遂してください。"
```

`<スキルのパス>` はこの SKILL.md が置かれているディレクトリの絶対パスに置き換える。
`prompt` は pi の入力待ちと受領を確認する。着弾が不明なら [運用手順](docs/backends.md) に従い、自動再送しない。

### 6. 報告して終わる

フォーカスは移さない。ユーザーに以下を伝えて終了する。

- タスク名と session ラベル
- coordinator の agent 名（`"$B" read "$TASK_DIR" <名前>` または Rex UI から確認）
- タスクディレクトリのパス
- 対象リポジトリ（判明している分）
- worker の配置（同じ session の window、別ホスト指定ならそのホストの専用 session）

以降の進捗は coordinator が持つ。呼び出し元はこのタスクを監視しない。


## coordinator が停止した場合の再開

`inspect` → `check` → `state` / `read` で実体を照合する。稼働中なら `prompt` を使う。通信失敗を停止と見なさない。

セッションのクリア、コンテキストの喪失、プロセスの停止で coordinator の会話文脈は失われる。
タスクディレクトリは固定パスに残るため、そこから読み直させれば再開できる。**呼び出し元の
会話文脈は必要ない。** 再開に必要な事実はすべてタスクディレクトリのファイルに書かれている
（→ ADR 0003）。

**セッションをクリアしただけなら、coordinator は自分で手順書へ戻る。** タスクディレクトリの
`AGENTS.md` / `CLAUDE.md` が新しいセッションの開始時に読み込まれ、役割と手順書のパスは
そこにある（→ ADR 0005）。以下は、agent プロセスそのものが失われた場合の手順である。

[停止と再開](docs/backends.md#停止と再開)に従い、復元された root block のタスクディレクトリで
運用者が `pi`（`--continue` も可）・`claude`・`codex`・`agy` のいずれかを起動し「Rex が再起動した」と伝える。
会話だけを失った場合も coordinator は `STATE.md` と `inspect` / `state`、Git を照合し、未完かつ
`stopped` の役だけ（通信不能や状態不明は除く） `relaunch` → `prompt` で指示ファイルと Git を確認して続けるよう伝える。
ホスト・endpoint の変更、session・root block の喪失、ID が曖昧な場合だけ、運用者の停止確認後に新しい枠で手順 4 から再開する。

## ファイル

- `SKILL.md` — このファイル。呼び出し元の手順と全体像。
- `coordinator.md` — coordinator が読む手順書。
- `worker.md` — worker が読む手順書。
- `harness/poteto-mode.md` — poteto-mode を有効にした場合の連携規則と、Rex でのサブエージェント操作の対応。
- `supervisor.md` — supervisor が読む手順書（起動は `skills/herdr-supervisor/SKILL.md`）。
- `scripts/install-skill.sh` — このスキルと `skills/*` を `~/.agents/skills` と `~/.claude/skills` に symlink する。
- `scripts/backend.sh` — Rex の稼働枠、起動、対話、復旧を管理する。
- `scripts/write-task-agents.sh` — タスクディレクトリに `AGENTS.md` / `CLAUDE.md` を生成する。
- `templates/task-agents.md` — 生成される `AGENTS.md` の元になる雛形。
- `docs/adr/` — 設計判断の記録。
