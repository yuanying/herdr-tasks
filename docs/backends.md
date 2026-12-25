# Rex の運用

タスクの記録と worktree は再開時も引き継ぐ。同じタスクを二重に起動しない。

## 前提

```bash
B="<herdr-tasks スキルへの絶対パス>/scripts/backend.sh"  # 実行時は展開した絶対パスを直接書く
"$B" detect
```

- `detect` は完全 ID の `REX_BLOCK` を確認する。CLI がインストールされているだけでは起動しない。
- Rex は **CLI / サーバー 1.0.1 (API rev 31)、pi 1.10.0 で検証**した。`claim` はサーバー 1.0.1 以上かつ API revision 31 以上を受け入れるが、上位版の動作確認を意味しない（[検証の範囲](backend-verification.md)）。`bash`、`jq`、`uuidgen` と `pi` を同じホストの `PATH` に置く。Rex CLI は [Rex が開いたサーバー側 terminal](https://www.superlogical.com/rex/docs/automate/cli.md) から、サーバーのローカル Unix ソケットに接続する。iPhone/Mac からリモートを使う場合も、タスクを置いたサーバー上の terminal で操作する。タスク管理からリモート接続・サーバー設定・認証は変更しない。`REX_SERVER` が空の terminal は、運用者が `export HERDR_TASKS_REX_ENDPOINT=unix:///絶対パス/rex.sock` で確認済みのソケットを明示する。両変数が異なれば拒否し、既定サーバーへは接続しない。CLI の完全 ID 一覧で、この terminal がそのソケットのサーバー上にあることを確認する。同じホストに作成する pi には確定した endpoint を引き継ぐ。
- スキルが起動する対話 agent は pi のみ。手動起動の root と [agy の単発レビュー](#agy-の単発レビュー)は別扱い。poteto-mode を有効にしたタスクでは [Rex の連携規則](../harness/poteto-mode.md)を使う。
- `backend.sh` と worktree ラッパーはサンドボックスの自動許可を維持するため、引数を具体値に展開した単独コマンドで実行する。パイプやサブシェル、共通ラッパーに包まない。
- `backend.sh` は Rex のソケットに接続するためサンドボックスの外で動かす。手順書の `"$B"` や `"$TASK_DIR"` は説明用の表記であり、実行時は `~/.agents/skills/herdr-tasks/scripts/backend.sh claim /絶対パス/task` のように展開した絶対パスと引数で直接実行する。前に `bash` を付けず、変数やコマンド置換で結果を受け取らない。

## 役割別の agent とモデル

| 役割キー | 用途 | agent | モデル ID |
|---|---|---|---|
| `coordinator` | タスクの統括 | `pi` | `claude-bridge/claude-opus-5-5` |
| `supervisor` | タスク横断の監督 | `pi` | `claude-bridge/claude-opus-5-5`（提案） |
| `implement` | 実装 | `pi` | `openai/gpt-6.3-astra` |
| `design` | 設計 | `pi` | `claude-bridge/claude-opus-5-5` |
| `review-of-astra` | Astra が作った成果物のレビュー | `pi` | `claude-bridge/claude-opus-5-5` |
| `review-of-opus` | Opus が作った成果物のレビュー | `agy`（単発） | `gemini-4-neon-medium`（Medium は提案） |

`agent.<役割>` と `model.<役割>` は**キーごと**に、次の上位の値を採る。

1. その起動だけの `--agent KIND` / `--model MODEL`。
2. `TASK.md` の `## 実行環境` の箇条書き（例: `- model.implement: openai/gpt-6.3-astra`）。supervisor は専用ディレクトリに `TASK.md` を置けば同じ形式が使える。
3. `~/.config/herdr-tasks/models` の `キー: 値`（箇条書きの `- ` は付けない）。空行、`#` から始まるコメント行を置ける。
4. 上の表の既定値。

値は引用符や行末コメントを付けない単一の識別子とする。参照する階層に同じキーが複数ある、または空なら起動しない。役割の既定と異なる種類を選んだら、その種類用のモデルも引数か設定で指定する。pi には曖昧でない `provider/model` ID を推奨する。モデルの登録や認証は各 CLI の側で確認する。環境変数からのモデル上書きはない。既存の実行環境欄に残る agent kind は起動時の記録であって設定ではなく、稼働中の pi は起動モデルに関わらず従来どおり操作する。

- `start TASK_DIR COORD_NAME [--agent KIND] [--model MODEL] [--thinking LEVEL]`。名前が `supervisor` なら `supervisor`、`coord-*` なら `coordinator` を使う。`spawn TASK_DIR NAME CWD [--role ROLE] [--host HOST] [--agent KIND] [--model MODEL] [--thinking LEVEL]` の役割を省略すると `implement`。`--role` はほかのオプションより先に置く。成功応答には ID と起動引数の `agent` / `model` / `thinking`（未指定なら `null`）が含まれる（実行モデルの証明ではない）。
- `"$B" model-plan "$TASK_DIR" <役割> [--agent KIND] [--model MODEL]` は設定を読むだけで、接続・予約・起動を行わない。
- `model-plan` は起動前の確認に使える。レビュー役の計画が `agent: agy` なら単発レビューへ進む。対話起動に渡すとエラーになり、別の種類への置き換えや単発レビューの自動起動は行わない。

## 新規起動

タスクディレクトリを作ったら、**`TASK.md` 等の記録や session を作る前に** `"$B" claim "$TASK_DIR"` で排他的な稼働枠を確保する。supervisor は `herdr-supervisor` の専用ディレクトリを `TASK_DIR` の代わりに用いる。既存の記録があり枠が無い場合は、自動では新規と見なさない（下記「停止と再開」）。

管理情報は `.herdr-tasks-runtime/` にあり、作成を要求する**前に**役名を予約し、成功応答の ID を保存する。ここには通信先・実行ホスト・役ごとの起動時の Rex server instance と子 PID（`launch`）・端末 ID・pi の隔離 session ディレクトリを保管する。タスクの進捗表とは別の一時実体の記録で、古い世代も調査用にそのまま残る。pi の会話を含むので共有・コミットしない。

- `"$B" start "$TASK_DIR" "$COORD_NAME"`。Rex の session / 先頭 window / block の作成と pi 起動は `rex new` の一操作で行う。root は task cwd（supervisor ならその専用ディレクトリ）、同じホストの他の役は `spawn` で task session 内の新しい window に立てる。返る ID は `TASK.md` の実行環境にバックエンド名と併記できるが、**自動操作は稼働枠に保存した ID を使う**。起動結果が不明なら再度 `start` しない。

Rex の root（coordinator / supervisor）では `start` が専用 cwd の `.pi/settings.json` に `sessionDir` として稼働枠内の会話ディレクトリの絶対パスを設定する。既存のほかのキーは残し、同じタスクの退役済み root を指す場合を除いて別の `sessionDir` は上書きしない。この設定は手動の `pi --continue` のために残し、`start` 自身は `--session-dir` でも同じ保存先を指定する。`start` は、最初の `prompt` が project trust の確認で止まらないよう pi に `--no-approve` を渡す。pi は trust の判定前に `sessionDir` を読むため、会話の保存先は有効なまま、その起動に限りほかの保護対象の project 設定・資源を読み込まない。利用者の trust 設定は変更しない。worker / 補助席にはこのフラグを付けず、cwd に設定を書かずに起動引数で保存先を指定する。

Rex の `spawn` は `work-*` とタスクの `worktrees/` 配下の組を使う。例外は [poteto-mode の補助席](../harness/poteto-mode.md#rex)だけで、`panel-<slug>-<seat>` と `notes/poteto/<名前>` の組を使い、`--agent pi` と `--model` を必ず明示する。どちらも root block から `close-worker TASK_DIR NAME` で記録済みの worker / 補助席の block を閉じる。名前の予約は消えない。`--thinking` は pi 起動時だけの指定（off / minimal / low / medium / high / xhigh / max）。役割全体の設定にはせず、`spawn` ごとに再起動用の記録を残す。初回に省略した場合は pi に任せる。

Rex の起動・委譲の例（task の文書と worktree の作り方は従来どおり）:

```bash
"$B" start "$TASK_DIR" "$COORD_NAME"
"$B" prompt "$TASK_DIR" "$COORD_NAME" "<coordinator への指示>"
# 以下は coordinator の役割。Git worktree を既存のラッパーで作ってから行う。
"$B" spawn "$TASK_DIR" "$WORKER_NAME" "$WORKTREE_PATH"
"$B" prompt "$TASK_DIR" "$WORKER_NAME" "<worker 指示ファイルの絶対パスを含む指示>"
"$B" state "$TASK_DIR" "$WORKER_NAME"
# 完了待ちはバックグラウンド。送信のレシート取得後に待つ。
"$B" wait "$TASK_DIR" "$WORKER_NAME"
"$B" read "$TASK_DIR" "$WORKER_NAME"
```

worker / 補助席の block には手入力・別の agent 起動・他の session への移動を行わない。`spawn` / `relaunch` / `close-worker` / `answer` は記録した root block からだけ実行する。状態確認と `prompt` は同じサーバーの別の block からも行える。管理下の pi が入力できる状態であることを、block の所属・起動記録・前景 PID・pi の OSC ステータスで確認する。`blocked` に通常のプロンプトは送らない。worker の許可や確認のダイアログには、coordinator が `"$B" answer "$TASK_DIR" "$WORKER_NAME" "<タイトルの 1 行目>" "<選択肢>"` で答える（[coordinator.md「worker のダイアログに答える」](../coordinator.md#worker-のダイアログに答える)）。coordinator や supervisor 自身のダイアログと trust は、運用者が対象と理由を目視確認して処理する。

着弾は Rex の書き込み成功や `working` だけではなく、pi の JSONL に該当する user メッセージが記録されたことで確かめる。着弾不明なら管理情報に保留が残り、次の送信も止める。後から JSONL へ記録された場合に限り `"$B" ack "$TASK_DIR" "$WORKER_NAME"` で保留を解ける。**同じ指示の再送を意味しない。** 記録が見つからなければ画面、agent と生成物を調べる。止めて復旧する場合も重複して同じ仕事を振らず、永続記録と Git を突き合わせて未完のものだけを指示する。

## 別ホストの worker

devbox の coordinator が自分の root block から、指定した `work-*` だけを別ホストに置く。補助席は対象外。例は boucherie の penelope から augusta の apple-ui を担当させる場合。ホストはユーザーが認めた接続先を使う。backend.sh は許可の有無を検査しない。許可を確認できなければ送信・起動しない。SSH のホスト鍵・認証、稼働中の Rex、対話シェルの pi とモデル、GitHub 認証を相手側で確認する。鍵や設定は送らず、追加の許可や設定変更が必要ならユーザーに確認する。ホスト名は英数字で始まり、以降は英数字・ドット・ハイフンだけ。Rex のホスト登録は不要。

### Mac に worktree を用意する

coordinator がサンドボックス内から SSH を実行する。各コマンドは別々に実行し、失敗したら止まる。clone が無いときだけ ghq get を使う。origin と既定ブランチを確認し、fetch 後の SHA を記録する。

```bash
ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 augusta.fraction.lan 'zsh -lc "ghq get -p github.com/yuanying/penelope"'
ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 augusta.fraction.lan '/Users/yuanying/bin/herdr-task-worktree fetch --repo "/Users/yuanying/src/github.com/yuanying/penelope"'
ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 augusta.fraction.lan 'git -C "/Users/yuanying/src/github.com/yuanying/penelope" rev-parse origin/main'
ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 augusta.fraction.lan 'ls -la "/Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie"'
```

相手の置き場は `~/.local/state/herdr-tasks/<タスク名>-from-<devbox の hostname>`。新規なら最後の ls で存在しないことを確かめる。既存なら `.origin` が `boucherie:/home/yuanying/.local/state/herdr-tasks/penelope` と一致するか、今回用意した worktrees 以外が無いことを確認する。出所が違う場合は削除も上書きもしない。従来の `penelope/` は使わない。

devbox の STATE.md に名前・ホスト・相手の絶対パス・ブランチ・base を先に記録する。次の SHA は例なので上で得た完全 SHA に替える。既存の worktree はリポジトリ・ブランチ・履歴が一致すれば作り直さない。

```bash
ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 augusta.fraction.lan '/Users/yuanying/bin/herdr-task-worktree --repo "/Users/yuanying/src/github.com/yuanying/penelope" --path "/Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie/worktrees/apple-ui" --branch apple-ui --base 0123456789abcdef0123456789abcdef01234567'
```

### 起動・委譲・回収

devbox の `notes/workers/work-apple-ui.md` に担当・相手のパス・完了条件を記す。TASK.md と指示ファイルに相手に送れない情報を入れない。AGENTS.md のパスを読み替えても、相手にあるのは下記の写しだけ。ほかの notes やタスク専用スキル（penelope-dev など）は送られないので、必要な内容だけ指示ファイルに含める。事前許可された backend.sh は以下のように単独で起動し、返った session / block の完全 ID を控える。起動モデルは通常どおり devbox で選ぶ。必要なら `--role` を `--host` より先に置く。

以下は **poteto-mode が有効な Penelope** の例。[連携規則](../harness/poteto-mode.md)に従い、起動ごとに agent・モデル・thinking を明示する。相手に poteto-mode があることを確認し、再開時も kickoff の 1 行目には相手の絶対パスを使う。補助席が必要なら worker は自分の block で coordinator に頼み、coordinator が devbox で立てる。無効なタスクなら poteto-mode 用の 3 引数と kickoff の 1 行目を省く。

```bash
/home/yuanying/.agents/skills/herdr-tasks/scripts/backend.sh spawn /home/yuanying/.local/state/herdr-tasks/penelope work-apple-ui /Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie/worktrees/apple-ui --host augusta.fraction.lan --agent pi --model openai/gpt-6.3-astra --thinking high
/home/yuanying/.agents/skills/herdr-tasks/scripts/backend.sh state /home/yuanying/.local/state/herdr-tasks/penelope work-apple-ui
/home/yuanying/.agents/skills/herdr-tasks/scripts/backend.sh read /home/yuanying/.local/state/herdr-tasks/penelope work-apple-ui
```

起動確認が取れ、idle / done なら指示を送る。blocked なら画面を読み、通常の[ダイアログの規則](../coordinator.md#worker-のダイアログに答える)に従って `answer` する。保護を解除しない。

```bash
/home/yuanying/.agents/skills/herdr-tasks/scripts/backend.sh prompt /home/yuanying/.local/state/herdr-tasks/penelope work-apple-ui 'Read /Users/yuanying/.agents/skills/poteto-mode/worker.md before anything else.
/Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie/skill/worker.md → /Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie/notes/workers/work-apple-ui.md → /Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie/TASK.md を読み、担当のテスト、push、PR 作成まで進めて自分の block に報告してください。'
/home/yuanying/.agents/skills/herdr-tasks/scripts/backend.sh wait /home/yuanying/.local/state/herdr-tasks/penelope work-apple-ui
/home/yuanying/.agents/skills/herdr-tasks/scripts/backend.sh read /home/yuanying/.local/state/herdr-tasks/penelope work-apple-ui
```

- spawn / relaunch / prompt の直前に TASK.md、担当の指示、入口、skill 内の worker 手順書と poteto-mode 連携規則を送り直す。転送できなければ起動・入力しない。指示変更は devbox の正本に書いてから prompt で読み直させる。相手に稼働枠は作らない。
- 着弾は相手の `sessions/<run>/<worker>/` の JSONL で確認する。着弾不明なら再送せず、画面と成果を確認し、遅れて記録された場合だけ `ack` で保留を解除する。
- worker は Mac から push して PR を作り、報告を自分の block に出す。受領後に wait をバックグラウンドで実行し、read で拾う。記録はサンドボックス内から新しい回収先へ取り、直接指示は正本へ反映する。
- worker にテスト出力を `notes/<worker>/` に残させ、coordinator は Git 差分・回収した出力・PR の CI を確認する。**SSH で再実行するコマンドは Mac 上でサンドボックスなしに動く。** devbox のサンドボックス内から SSH を実行しても同じ。自分で再実行するのは差分を読んだ後に限る。

```bash
scp -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 -r 'augusta.fraction.lan:/Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie/notes/work-apple-ui' '/home/yuanying/.local/state/herdr-tasks/penelope/notes/apple-ui-result'
```

### 通信断と再開

`inspect` は接続なしでホスト・session・block・保留を示す。接続不能、一覧取得失敗、session 消失は停止の証拠ではない。wait は間隔を空けて再照合し、失敗が続けば不明で終わる。Mac の復帰後に state / read で再確認する。session が戻らなければ運用者に旧プロセスと Git の確認を頼み、停止確認までは別名でも別ホストでも起動しない。起動応答が不明なら予約を残し、再試行しない。session と block の両 ID だけ記録できたときは read と明示的な close-worker が使える。

未完で、記録した session が残り state が stopped なら、残存プロセスがないことと worktree を確認し、次を一度だけ実行する。ホストは指定し直せない。同じ session の新しい block に同じ会話を戻す。新 ID を記録し、未完の作業だけを指示する。

```bash
/home/yuanying/.agents/skills/herdr-tasks/scripts/backend.sh relaunch /home/yuanying/.local/state/herdr-tasks/penelope work-apple-ui
```

### 片付け

回収・検証後、root があるうちに閉じる。**`close-worker` の終了 0 が worker の停止確認**。ほかの block があって session を残す場合（`blocks remain`）も含め、`inspect` / `stop` の一覧に `closed` が付く。session も消えた後の `state` は不明になる。stop は別ホストの一覧を表示するだけで devbox の session しか消さない。retire 前には別ホストも含めて運用者が停止を確認する。

```bash
/home/yuanying/.agents/skills/herdr-tasks/scripts/backend.sh close-worker /home/yuanying/.local/state/herdr-tasks/penelope work-apple-ui
ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 augusta.fraction.lan '/Users/yuanying/bin/herdr-task-worktree remove --path "/Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie/worktrees/apple-ui"'
ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 augusta.fraction.lan 'ls -la "/Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie" "/Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie/worktrees"'
ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 augusta.fraction.lan 'cat "/Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie/.origin"'
```

未コミット・未追跡の変更があれば削除せずユーザーに確認する。ブランチは残す。同じタスクの全 worker が片付き、出所、回収済みの記録、会話ログの削除可否、ほかに残す物がないことを確認してから、この写しだけを削除する。

```bash
ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 augusta.fraction.lan 'rm -r "/Users/yuanying/.local/state/herdr-tasks/penelope-from-boucherie"'
```

## agy の単発レビュー

`review-of-opus` の既定は agy。coordinator が明示的に実行する単発の print であり、管理 block、worker の稼働枠、`prompt` / `ack` / `answer` は使わない。`review-of-astra` でも agent を明示的に agy に上書きした場合は同じ経路を使う。逆にレビュー役を pi に設定した場合は対話 worker とする。

1. レビュー対象のコミット、観点、送信してよい差分・補足だけを、共有しないローカルの UTF-8 テキストにまとめる。先頭に「提示した資料だけをレビューし、ツール実行や変更をしない」と指示し、差分は指示とは分けて置く。**ファイル全文が agy に渡り、モデル提供先に送られうる。** 対象を読み返し、秘密・不要なパスや機密を除き、その提供先への送信が許可された内容だけにする。ファイル名やリポジトリを渡して自動で読み込ませる運用ではない。
2. `review-agy.sh <タスクディレクトリ> review-of-opus <確認済みプロンプトの絶対パス>` を一度だけ明示的に実行する。`--agent` / `--model` の優先順位は上と同じ。レビュー対象は空の一時 cwd からコマンドの一引数として渡すので、長い資料は送信範囲を見直して小さくまとめる。同じホストに認証済みの agy が必要。サンドボックス内で認証状態への書き込みが拒否される場合は、通常のサンドボックス外実行の承認を求める。このコマンドを事前許可済みの `backend.sh` で包まない。
3. `--sandbox --mode plan`、スラッシュコマンド無効、`--print-timeout 120s`（agy の制限）で起動する。常時許可・承認スキップ設定は使わない。作業ディレクトリの分離はファイルアクセスの許可を追加するものではない。trust や追加の承認が必要なら自動で答えない。
4. 終了コードと出力を両方確認する。`stream-json` は人が確認する診断・結果出力であり、未文書のフィールドを使って成功・着弾を判定しない。終了 0 でも所見が無い、途中までしかない、承認待ちで止まった、または結果の帰属が不明ならレビュー未確認。終了非 0、タイムアウト、起動や結果が不明なときは自動再送・自動切替しない。実行結果を調べて、ユーザーと次の手を決める。

## 停止と再開

### Rex が同じ session と root block を復元した場合

同じホスト・endpoint に記録した session と root block があれば、instance が変わってもそのまま使う。Rex が復元したのは端末で、元の pi ではない（[検証記録](backend-verification.md#rex-再起動時の復元2026-12-22)）。

1. 運用者は復元された root block のタスクディレクトリ（supervisor は専用ディレクトリ）で `pi`、`pi --continue`、`claude`、`codex`、`agy` のいずれかを起動し、「Rex が再起動した」と伝える。既に agent がいれば二重に起動しない。`AGENTS.md`（Claude は `CLAUDE.md` 経由）から手順書へ入る。agy の workspace rule にも `AGENTS.md` が含まれる（agy 1.5.32 の `agy changelog`「workspace rule files」、2026-12-22 確認）。接続先が環境に無ければ前提のとおり明示する。
   - 手動起動の pi は `.pi/` に対して project trust の確認を出すことがある。`Trust` / `Do not trust` どちらでも `sessionDir` の会話は見つかる。確認を出さずに起動するには `pi --no-approve`（続けるなら `--continue` も付ける）。
2. root はこの block の前景の agent。シェルなら `state` は `stopped`、pi 以外の agent なら `foreign`。別の agent には運用者が直接伝える。pi への `prompt` は前景 PID の状態と専用 cwd に加え、次のいずれかで受領先を確かめる。
   - `program_resume_records` に前景 PID の pi の報告が 1 件あり、`--session-dir` が役の `sessions/` と一致する。不一致や曖昧な報告なら送らない。
   - 再開記録が空なら、役の起動時と同じ instance で、子 PID と前景 PID がともに起動 PID と一致する場合に限り、起動時に指定した保存先を使う。手動で開いた新しい会話には運用者が最初のメッセージを入力する。
3. coordinator は会話だけを失った場合も `STATE.md` と `inspect` / `state`、Git・PR を照合する。worker / 補助席の本人確認には、起動時の instance と子 PID、前景 PID を使う。起動直後のラッパーも同じ instance・PID なら pi の状態通知を待つ。旧記録（`launched/pid`）はその役の再起動まで instance 比較を省く。作成応答で block ID を得た後に起動確認が失敗した場合、`prompt` と `relaunch` はできない。`read` で調べ、明示的に片付けるなら root から `close-worker` を使う。root の起動確認に失敗した枠では手動で pi を戻しても root の `state` / `prompt` は使えないため、必要なら別の端末から `stop` し、[稼働枠を作り直す場合](#稼働枠を作り直す場合)に従う。未完で `stopped` の役だけを root block から戻す。

   ```bash
   "$B" relaunch "$TASK_DIR" "$WORKER_NAME"
   "$B" prompt "$TASK_DIR" "$WORKER_NAME" "Rex の再起動から戻った。指示ファイルと Git の状態を確かめて続けよ"
   ```

   `relaunch TASK_DIR NAME [--role ROLE] [--agent pi] [--model MODEL] [--thinking LEVEL]`。cwd は記録から、worker / 補助席の役割と明示した agent・モデル・thinking は `spawn` 時の記録から復元する。今回の明示引数があれば項目ごとに優先する。未指定のモデル等は通常の設定から解決する。記録の無い旧 worker の既定は `implement` なので、異なる役割や明示引数は再指定する。旧補助席には `--agent pi --model MODEL` を明示する。root 自身には `relaunch` を使わない。

worker / 補助席の `stopped` は、block が全体の一覧から消えた、`process` の `last_exit` に数値の `exit_code` があり子と前景がない、または Rex の再起動後に子と前景が同じシェルになった場合。通信不能、別の前景、応答の欠落は停止とみなさない。Rex の外に切り離されて残ったプロセスは検出できない。異常終了や detach で残存が疑われるときは再起動せず運用者に調査を頼む。`relaunch` は停止を確認し、旧 block が残れば閉じ、なければ閉鎖を省く。どちらも同じ session の新 block で、同じ保存先から `--continue` する。旧起動と未確認の指示は役の `previous.*` に退避する。別の前景、検査不能、起動や着弾が不明な場合は止まり、実物と成果を確認する。自動再試行や旧指示の再送はしない。

**Rex 自身の自動再開は前提にしない。** 運用者が再開ルールを試す場合の候補は `~/.config/rex/init.lua` の次の 1 行（スキルからは変更しない）。`rex config check` で pi の `--session-dir kept` を確認し、対象サーバーを照合してから `rex config reload` で反映する。ただし 1.0.1 の隔離実験では設定が受理されても `no_rule` で pi は再開されなかった。手動復旧にこの設定は不要。別の版や設定で pi が起動していたら二重に起動しない。

```lua
rex.set("resume.trust.pi.flags.--session-dir", "keep")
```

### 稼働枠を作り直す場合

ホストまたは endpoint が変わった、session または root block が無い、ID が曖昧な場合に限る。

1. `"$B" inspect "$TASK_DIR"` で記録した host、Rex endpoint、session、予約した役を確認する。この読み取りはオフラインでも可能。枠のない既存タスクなら `TASK.md` / `STATE.md` と旧ホストの実物を照合する。ID・cwd・role が曖昧なら進めない。`"$B" check "$TASK_DIR"` は現在の環境が稼働枠に合うかの確認で、停止証明ではない。
2. **旧環境で停止を確認する**。別ホストの worker は先に[別ホストの手順](#別ホストの-worker)で閉じる。同じ endpoint の **別の Rex terminal** から `"$B" stop "$TASK_DIR"` で照合した session を止める。その後、旧サーバーの正常な一覧で対象が残っていないこと、旧ホストで実際に coordinator/worker と付随プロセス（移された端末、detach した処理、バックグラウンドジョブを含む）が終了し、再開設定で復活しないことを運用者が確認する。実体不明、単なる一覧/接続失敗、クライアントの終了は停止ではない。サーバー自体が終了した場合は、旧ホストのプロセスを確認して判断する。停止確認に使った対象と根拠を `PROGRESS.md`（supervisor なら `LOG.md`）に残す。
3. **運用者だけが**、停止を確認した後に `"$B" retire "$TASK_DIR" --verified-stopped` を実行する。これは停止コマンドではなく確認済みの宣言で、通信の失敗で自動実行されることはない。残った `lock` は再実行の許可ではない。操作中のプロセスが無く、旧操作の結果を確認するまで削除しない。起動したか不明な予約も、名前だけで拾い直さず旧環境で確認する。
4. 同じタスクの退役済み Rex root の `sessionDir` は、新しい枠の `start` が切り替える。キーを手で外す必要はない。別用途や退役の確認ができない設定なら上書きせず止まる。新しい端末で `"$B" detect` → `"$B" claim "$TASK_DIR" --verified-stopped`。現存する元の worktree と Git/PR を調べ、新しい session と coordinator を起動する。`TASK.md` と `STATE.md` の実行環境を新応答の ID に更新し、旧 ID では操作しない。worker の block だけが消えた場合は上の `relaunch` を使う。

## supervisor

supervisor も同じ稼働枠を専用ディレクトリに持つ。既存 supervisor がいるならその場に戻り、二重起動しない。新規は `claim` してから入口を用意し、`"$B" start "$SUPERVISOR_DIR" supervisor` と `"$B" prompt "$SUPERVISOR_DIR" supervisor "<supervisor への指示>"`。タスクの永続記録を見ても、現在の host / endpoint ではない実体に接続・送信・起動しない。Rex では `inspect` → `check` → `state` で現在の稼働枠と役を確認する。不明・別のサーバーのものは「監督範囲外」または「在否未確認」であって「停止中」ではない。
