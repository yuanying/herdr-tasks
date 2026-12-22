# herdr / Rex の運用

同じタスクの `TASK.md`、`STATE.md`、`PROGRESS.md`、`notes/` と `worktrees/` を両方で使う。起動中のプロセス、会話、terminal の ID は移さない。切替先のターミナルから、既存記録を読んで新しいプロセスを立てる。同じタスクを両方から動かさない。

## 選択と前提

```bash
B="<herdr-tasks スキルへの絶対パス>/scripts/backend.sh"  # 実行時は展開した絶対パスを直接書く
"$B" detect
```

- `herdr` は `HERDR_ENV=1`、Rex は完全 ID の `REX_BLOCK` で判定する。両方があれば止まる。CLI がインストールされているだけでは選択しない。
- Rex は **CLI / サーバー 1.0.1 (API rev 31)、pi 1.10.0 で検証**した。`claim` / `readopt` はサーバー 1.0.1 以上かつ API revision 31 以上を受け入れるが、上位版の動作確認を意味しない（[検証の範囲](backend-verification.md)）。`bash`、`jq`、`uuidgen` と `pi` を同じホストの `PATH` に置く。Rex CLI は [Rex が開いたサーバー側 terminal](https://www.superlogical.com/rex/docs/automate/cli.md) から、サーバーのローカル Unix ソケットに接続する。iPhone/Mac からリモートを使う場合も、タスクを置いたサーバー上の terminal で操作する。タスク管理からリモート接続・サーバー設定・認証は変更しない。`REX_SERVER` が空の terminal は、運用者が `export HERDR_TASKS_REX_ENDPOINT=unix:///絶対パス/rex.sock` で確認済みのソケットを明示する。両変数が異なれば拒否し、既定サーバーへは接続しない。CLI の完全 ID 一覧で、この terminal がそのソケットのサーバー上にあることを確認する。作成する pi には確定した endpoint を引き継ぐ。
- Rex の対話 agent は pi のみ。agy は両バックエンドとも [単発レビュー](#agy-の単発レビュー)だけで使う。poteto-mode を有効にしたタスクでは [herdr / Rex の読み替え](../harness/poteto-mode.md)を使う。
- herdr のコマンドは既存の `herdr ...` と `scripts/prompt-agent.sh` を使う。サンドボックスの自動許可を維持するため、herdr と worktree ラッパーには展開済みの具体的な引数を外側の単独コマンドとして渡す。パイプやサブシェル、共通ラッパーに包まない。
- `backend.sh` と `answer-agent.sh` も同じで、Rex / herdr のソケットに接続するためサンドボックスの外で動かす。手順書の `"$B"` や `"$TASK_DIR"` は説明用の表記であり、実行時は `~/.agents/skills/herdr-tasks/scripts/backend.sh claim /絶対パス/task` のように展開した絶対パスと引数で直接実行する。前に `bash` を付けず、変数やコマンド置換で結果を受け取らない。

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

- **Rex**: `start TASK_DIR COORD_NAME [--agent KIND] [--model MODEL] [--thinking LEVEL]`。名前が `supervisor` なら `supervisor`、`coord-*` なら `coordinator` を使う。`spawn TASK_DIR NAME CWD [--role ROLE] [--agent KIND] [--model MODEL] [--thinking LEVEL]` の役割を省略すると `implement`。`--role` はほかのオプションより先に置く。成功応答には ID と起動引数の `agent` / `model` / `thinking`（未指定なら `null`）が含まれる（実行モデルの証明ではない）。
- **herdr**: まず `"$B" model-plan "$TASK_DIR" <役割> [--agent KIND] [--model MODEL]` を単独で実行し、対話の場合は表示された `agent:` と `model:` を次の**別の単独コマンド** `herdr agent start <名前> --kind <agent> --pane <pane ID> -- --model <model>` に展開して渡す。`model-plan` は設定を読むだけで、接続・予約・起動を行わない。対話のモデル指定は `pi`、`claude`、`codex` に対応する。`answer-agent.sh` は引き続き pi 専用。
- `model-plan` は Rex でも起動前の確認に使える。レビュー役の計画が `agent: agy` なら単発レビューへ進む。対話起動に渡すとエラーになり、別の種類への置き換えや単発レビューの自動起動は行わない。

## 新規起動

タスクディレクトリを作ったら、**`TASK.md` 等の記録や workspace/session を作る前に** `"$B" claim "$TASK_DIR"` で排他的な稼働枠を確保する。supervisor は `herdr-supervisor` の専用ディレクトリを `TASK_DIR` の代わりに用いる。既存の Active な herdr タスクは現状のまま継続でき、移行は不要。新規・復旧からこの枠を使う。既存の記録があり枠が無い場合は、自動では新規と見なさない（下記「停止と再開」）。

管理情報は `.herdr-tasks-runtime/` にあり、作成を要求する**前に**役名を予約し、成功応答の ID を保存する。ここには通信先・実行ホスト・Rex の server instance・生成した端末 ID・pi の隔離 session ディレクトリを保管する。タスクの進捗表とは別の一時実体の記録で、古い世代も調査用にそのまま残る。pi の会話を含むので共有・コミットしない。

- **herdr**: 新規 workspace の作成前に `"$B" reserve-herdr "$TASK_DIR" "$COORD_NAME" "$TASK_DIR"`。従来どおり workspace を作り、応答から取得した workspace ID を `"$B" record-herdr "$TASK_DIR" "$WORKSPACE_ID"` に渡す。その後、同じ応答の root pane に、`model-plan` で解決した agent とモデルを指定して開始する。名前だけで既存 workspace を使わない。
- **Rex**: `"$B" start "$TASK_DIR" "$COORD_NAME"`。Rex の session / 先頭 window / block の作成と pi 起動は `rex new` の一操作で行う。root は task cwd（supervisor ならその専用ディレクトリ）、他の役は `spawn` で task session 内の新しい window に立てる。返る ID は `TASK.md` の実行環境にバックエンド名と併記できるが、**自動操作は稼働枠に保存した ID を使う**。起動結果が不明なら再度 `start` しない。

Rex の root（coordinator / supervisor）では `start` が専用 cwd の `.pi/settings.json` に `sessionDir` として稼働枠内の会話ディレクトリの絶対パスを設定する。既存のほかのキーは残し、同じタスクの退役済み root を指す場合を除いて別の `sessionDir` は上書きしない。**専用ディレクトリで別用途の素の `pi` を起動しない。** 最新の会話が入れ替わるため、調査用なら別の `--session-dir` か `--no-session` を指定する。`start` と root の `relaunch` は、最初の `prompt` が project trust の確認で止まらないよう pi に `--no-approve` を渡す。pi は trust の判定前に `sessionDir` を読むため、会話の保存先は有効なまま、その起動に限りほかの保護対象の project 設定・資源を読み込まない。利用者の trust 設定は変更しない。worker / 補助席にはこのフラグを付けず、cwd に設定を書かずに起動引数で保存先を指定する。

Rex の `spawn` は `work-*` とタスクの `worktrees/` 配下の組を使う。例外は [poteto-mode の補助席](../harness/poteto-mode.md#rex)だけで、`panel-<slug>-<seat>` と `notes/poteto/<名前>` の組を使い、`--agent pi` と `--model` を必ず明示する。どちらも `close-worker TASK_DIR NAME` で呼び出し元以外の記録済み block を閉じる。名前の予約は消えない。`--thinking` は pi 起動時だけの指定（off / minimal / low / medium / high / xhigh / max）。役割全体の設定にはせず、`spawn` ごとに再起動用の記録を残す。初回に省略した場合は pi に任せる。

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

Rex の管理 block には手入力・別の agent 起動・他の session への移動を行わない。管理下の pi が入力できる状態であることを、block の所属・前景 PID・cwd・pi の OSC ステータスで確認する。`blocked` に通常のプロンプトは送らない。worker の許可や確認のダイアログには、coordinator が `"$B" answer "$TASK_DIR" "$WORKER_NAME" "<タイトルの 1 行目>" "<選択肢>"` で答える（[coordinator.md「worker のダイアログに答える」](../coordinator.md#worker-のダイアログに答える)）。coordinator や supervisor 自身のダイアログと trust は、運用者が対象と理由を目視確認して処理する。

着弾は Rex の書き込み成功や `working` だけではなく、pi の JSONL に該当する user メッセージが記録されたことで確かめる。着弾不明なら管理情報に保留が残り、次の送信も止める。後から JSONL へ記録された場合に限り `"$B" ack "$TASK_DIR" "$WORKER_NAME"` で保留を解ける。**同じ指示の再送を意味しない。** 記録が見つからなければ画面、agent と生成物を調べる。止めて復旧する場合も重複して同じ仕事を振らず、永続記録と Git を突き合わせて未完のものだけを指示する。

## agy の単発レビュー

`review-of-opus` の既定は agy。coordinator が明示的に実行する単発の print であり、管理 block、worker の稼働枠、`prompt` / `ack` / `answer` は使わない。`review-of-astra` でも agent を明示的に agy に上書きした場合は同じ経路を使う。逆にレビュー役を pi に設定した場合は対話 worker とする。

1. レビュー対象のコミット、観点、送信してよい差分・補足だけを、共有しないローカルの UTF-8 テキストにまとめる。先頭に「提示した資料だけをレビューし、ツール実行や変更をしない」と指示し、差分は指示とは分けて置く。**ファイル全文が agy に渡り、モデル提供先に送られうる。** 対象を読み返し、秘密・不要なパスや機密を除き、その提供先への送信が許可された内容だけにする。ファイル名やリポジトリを渡して自動で読み込ませる運用ではない。
2. `review-agy.sh <タスクディレクトリ> review-of-opus <確認済みプロンプトの絶対パス>` を一度だけ明示的に実行する。`--agent` / `--model` の優先順位は上と同じ。レビュー対象は空の一時 cwd からコマンドの一引数として渡すので、長い資料は送信範囲を見直して小さくまとめる。同じホストに認証済みの agy が必要。サンドボックス内で認証状態への書き込みが拒否される場合は、通常のサンドボックス外実行の承認を求める。このコマンドを事前許可済みの `backend.sh` で包まない。
3. `--sandbox --mode plan`、スラッシュコマンド無効、`--print-timeout 120s`（agy の制限）で起動する。常時許可・承認スキップ設定は使わない。作業ディレクトリの分離はファイルアクセスの許可を追加するものではない。trust や追加の承認が必要なら自動で答えない。
4. 終了コードと出力を両方確認する。`stream-json` は人が確認する診断・結果出力であり、未文書のフィールドを使って成功・着弾を判定しない。終了 0 でも所見が無い、途中までしかない、承認待ちで止まった、または結果の帰属が不明ならレビュー未確認。終了非 0、タイムアウト、起動や結果が不明なときは自動再送・自動切替しない。実行結果を調べて、ユーザーと次の手を決める。

## 停止と再開

### Rex が同じ session と root block を復元した場合

サーバーの再起動で instance だけが変わり、**同じホスト・endpoint の同じ稼働枠**を使い続ける場合に限る。Rex が復元したのは端末で、元の pi ではない（[検証記録](backend-verification.md#rex-再起動時の復元2026-12-22)）。Linux ホストの `/usr/bin/python3`（3.7 以上）と、ホストの全プロセスが見える `/proc` が必要。

1. 運用者は `inspect` で session と `root-request` の block を照合する。既に pi がいれば二重に起動しない。自動で戻らなかった場合は復元された root block の zsh でタスクディレクトリに移り、endpoint を確認してから **まず事前検査を実行し、成功した場合だけ会話を開く**。supervisor は専用ディレクトリで同様に行う。

   ```bash
   "$B" readopt "$TASK_DIR" --check
   # recovery preflight passed の場合のみ（旧タスクは下記の初回手順）
   pi --continue
   ```

   - `--check` は稼働枠を書き換えず、session・root block と旧プロセスの有無を照合する。Rex が報告した root の子プロセスをホストの `/proc` で確認できない場合も拒否する。付け替え時にも再検査する。
   - タスクディレクトリで素の `pi` を起動すると別の会話が最新になりうる。調査には別の `--session-dir` か `--no-session` を使う。
   - 手動の `pi --continue` では初回に project trust の確認が出ることがある。`Trust` と `Do not trust` のどちらでも会話は見つかる。確認を出さずに保護対象の project 資源を無視するなら `pi --continue --no-approve` を使う。
   - `REX_SERVER` が無ければ事前検査の前に上記の endpoint を明示する。`PI_CODING_AGENT_SESSION_DIR` は project 設定より優先されるので外しておく。
   - **旧タスクで root の設定が無ければ初回のみ** `pi --session-dir <root 役の sessions の絶対パス> --continue`。保存先は `.herdr-tasks-runtime/active` が指す run の `agents/<root 名>/sessions`。`readopt` が project 設定を追加する。
2. 戻った会話を確認し、運用者は「Rex が再起動した」と伝える。coordinator が自分の block から `"$B" readopt "$TASK_DIR"` を実行する。Rex 起動前から残るプロセスが無く、前景の pi の起動時刻・cwd・Rex が報告した会話 ID と保存先を照合できれば `<root 名> adopted` となる。`state` でも本人を確認する。
   - 稼働枠の `readopted` に日時と新旧 instance を残し、各役の `launched/` と未確認の `pending` は `before-<旧 instance>/` に退避する。旧指示を再送しない。
   - 再開記録が無いなどで `<root 名> awaiting relaunch` と出たら、付け替えは済んでいるが pi は引き取っていない。`readopt` は繰り返さない。運用者が会話と停止を確認できた場合だけ、復元された root の空の zsh から直接 `"$B" relaunch "$TASK_DIR" "$COORD_NAME"` を実行できる（`exec` は付けない）。最初から空の zsh で `readopt` した場合もこの予備手順を使える。
3. coordinator は記録と Git・PR から未完の役を特定し、**復元された旧 block が空のシェルであることを確認してから**次のように戻す。再起動前の会話を続けるため、旧 block を閉じて同じ session の新 block で `--continue` する。新 ID は稼働枠に記録される。退避された役には `relaunch` まで送信できない。

   ```bash
   "$B" relaunch "$TASK_DIR" "$WORKER_NAME"
   "$B" prompt "$TASK_DIR" "$WORKER_NAME" "Rex サーバーの再起動から戻った。指示ファイルと git の状態を確かめて続けよ"
   ```

   `relaunch TASK_DIR NAME [--role ROLE] [--agent pi] [--model MODEL] [--thinking LEVEL]`。cwd は記録から、worker / 補助席の役割と明示した agent・モデル・thinking は `spawn` 時の記録から復元する。今回の明示引数があれば項目ごとに優先する。未指定のモデル等は通常の設定から解決する。記録の無い旧 worker の既定は `implement` なので、異なる役割や明示引数は再指定する。旧補助席には `--agent pi --model MODEL` を明示する。root は名前で役割が決まるので `--role` は付けない。

session・root・必要な block が無い、ID が曖昧、旧プロセスが残る、別の pi が前景にいる、検査できない、途中で結果が不明になった場合は、**自動再試行せず**次の手順で停止を確認する。instance が違うと `stop` も拒否するので、運用者が Rex 上で対象を照合して停止する。退避済みの指示についても着弾と成果を照合し、作業を重複させない。

**Rex 自身の自動再開は前提にしない。** 運用者が再開ルールを試す場合の候補は `~/.config/rex/init.lua` の次の 1 行（スキルからは変更しない）。`rex config check` で pi の `--session-dir kept` を確認し、対象サーバーを照合してから `rex config reload` で反映する。ただし 1.0.1 の隔離実験では設定が受理されても `no_rule` で pi は再開されなかった。手動復旧にこの設定は不要。別の版や設定で pi が起動していたら二重に起動しない。

```lua
rex.set("resume.trust.pi.flags.--session-dir", "keep")
```

### 稼働枠を作り直す場合

1. `"$B" inspect "$TASK_DIR"` で記録した backend、host、Rex endpoint/instance、session、予約した役を確認する。この読み取りはオフラインでも可能。枠のない既存タスクなら `TASK.md` / `STATE.md` と旧ホストの実物を照合する。ID・cwd・role が曖昧なら進めない。`"$B" check "$TASK_DIR"` は現在の環境が稼働枠に合うかの確認で、停止証明ではない。
2. **旧環境で停止を確認する**。旧 herdr は `herdr workspace list` / `herdr tab list` / `herdr agent list` で照合した workspace を、旧 Rex は同じ endpoint の **別の Rex terminal** から `"$B" stop "$TASK_DIR"` で照合した session を止める。その後、旧サーバーの正常な一覧で対象が残っていないこと、旧ホストで実際に coordinator/worker と付随プロセス（移された端末、detach した処理、バックグラウンドジョブを含む）が終了し、再開設定で復活しないことを運用者が確認する。実体不明、単なる一覧/接続失敗、クライアントの終了は停止ではない。サーバー自体が終了した場合は、旧ホストのプロセスを確認して判断する。停止確認に使った対象と根拠を `PROGRESS.md`（supervisor なら `LOG.md`）に残す。
3. **運用者だけが**、停止を確認した後に `"$B" retire "$TASK_DIR" --verified-stopped` を実行する。これは停止コマンドではなく確認済みの宣言で、通信の失敗で自動実行されることはない。残った `lock` は再実行の許可ではない。操作中のプロセスが無く、旧操作の結果を確認するまで削除しない。起動したか不明な予約も、名前だけで拾い直さず旧環境で確認する。
4. 同じタスクの退役済み Rex root の `sessionDir` は、新しい枠の `start` が切り替える。キーを手で外す必要はない。別用途や退役の確認ができない設定なら上書きせず止まる。新しい端末で `"$B" detect` → `"$B" claim "$TASK_DIR" --verified-stopped`。現存する元の worktree と Git/PR を調べ、新しい workspace/session と coordinator を起動する。`TASK.md` と `STATE.md` の実行環境を新応答の ID に更新し、旧 ID では操作しない。herdr に戻す際は従来のコマンドを直接使う。Rex の同一 backend 復旧でも、上記の例外以外は同じ手順。Rex で worker だけが失われた場合も、曖昧な block を復用せず、必要な場合はタスク単位で止めて再開する。

同じ稼働枠の **herdr** worker だけを再起動する場合は、従来どおり旧 pane/agent と cwd、Git の状態を調べ、停止確認後に管理下の予約だけ `"$B" release-herdr "$TASK_DIR" "$WORKER_NAME" --verified-stopped` で退避する。再び `reserve-herdr` してから新しい pane を作る。稼働枠のない既存 herdr の再接続をこのコマンドに置き換える必要はない。

## supervisor

supervisor も同じ稼働枠を専用ディレクトリに持つ。既存 supervisor がいるならその場に戻り、他方には作らない。新規は `claim` してから入口を用意し、Rex なら `"$B" start "$SUPERVISOR_DIR" supervisor` と `"$B" prompt "$SUPERVISOR_DIR" supervisor "<supervisor への指示>"`。herdr なら `model-plan` の `supervisor` 役を使う。タスクの永続記録を見ても、現在の backend/host ではない実体に接続・送信・起動しない。Rex では `inspect` → `check` → `state` で現在の稼働枠と役を確認する。不明・外の backend のものは「監督範囲外」または「在否未確認」であって「停止中」ではない。
