# herdr / Rex の運用

同じタスクの `TASK.md`、`STATE.md`、`PROGRESS.md`、`notes/` と `worktrees/` を両方で使う。起動中のプロセス、会話、terminal の ID は移さない。切替先のターミナルから、既存記録を読んで新しいプロセスを立てる。同じタスクを両方から動かさない。

## 選択と前提

```bash
B="<herdr-tasks スキルへの絶対パス>/scripts/backend.sh"  # 実行時は展開した絶対パスを直接書く
"$B" detect
```

- `herdr` は `HERDR_ENV=1`、Rex は完全 ID の `REX_BLOCK` で判定する。両方があれば止まる。CLI がインストールされているだけでは選択しない。
- Rex は **CLI / サーバー 1.0.1 (API rev 31)、pi 1.10.0 を対象**とする（[検証の範囲](backend-verification.md)）。`bash`、`jq`、`uuidgen` と `pi` を同じホストの `PATH` に置く。Rex CLI は [Rex が開いたサーバー側 terminal](https://www.superlogical.com/rex/docs/automate/cli.md) から、サーバーのローカル Unix ソケットに接続する。iPhone/Mac からリモートを使う場合も、タスクを置いたサーバー上の terminal で操作する。タスク管理からリモート接続・サーバー設定・認証は変更しない。`REX_SERVER` が空の terminal は、運用者が `export HERDR_TASKS_REX_ENDPOINT=unix:///絶対パス/rex.sock` で確認済みのソケットを明示する。両変数が異なれば拒否し、既定サーバーへは接続しない。CLI の完全 ID 一覧で、この terminal がそのソケットのサーバー上にあることを確認する。作成する pi には確定した endpoint を引き継ぐ。
- 対応する Rex 上の coding agent は pi のみ。coordinator / worker は `openai/gpt-6.2-sol`、supervisor も Rex では同じモデルで起動する。poteto-mode は herdr の既存手順のみ対応する。
- herdr のコマンドは既存の `herdr ...` と `scripts/prompt-agent.sh` を使う。サンドボックスの自動許可を維持するため、herdr と worktree ラッパーには展開済みの具体的な引数を外側の単独コマンドとして渡す。パイプやサブシェル、共通ラッパーに包まない。
- `backend.sh` と `answer-agent.sh` も同じで、Rex / herdr のソケットに接続するためサンドボックスの外で動かす。手順書の `"$B"` や `"$TASK_DIR"` は説明用の表記であり、実行時は `~/.agents/skills/herdr-tasks/scripts/backend.sh claim /絶対パス/task` のように展開した絶対パスと引数で直接実行する。前に `bash` を付けず、変数やコマンド置換で結果を受け取らない。

## 新規起動

タスクディレクトリを作ったら、**`TASK.md` 等の記録や workspace/session を作る前に** `"$B" claim "$TASK_DIR"` で排他的な稼働枠を確保する。supervisor は `herdr-supervisor` の専用ディレクトリを `TASK_DIR` の代わりに用いる。既存の Active な herdr タスクは現状のまま継続でき、移行は不要。新規・復旧からこの枠を使う。既存の記録があり枠が無い場合は、自動では新規と見なさない（下記「停止と再開」）。

管理情報は `.herdr-tasks-runtime/` にあり、作成を要求する**前に**役名を予約し、成功応答の ID を保存する。ここには通信先・実行ホスト・Rex の server instance・生成した端末 ID・pi の隔離 session ディレクトリを保管する。タスクの進捗表とは別の一時実体の記録で、古い世代も調査用にそのまま残る。pi の会話を含むので共有・コミットしない。

- **herdr**: 新規 workspace の作成前に `"$B" reserve-herdr "$TASK_DIR" "$COORD_NAME" "$TASK_DIR"`。従来どおり workspace を作り、応答から取得した workspace ID を `"$B" record-herdr "$TASK_DIR" "$WORKSPACE_ID"` に渡す。その後、同じ応答の root pane に agent を開始する。名前だけで既存 workspace を使わない。
- **Rex**: `"$B" start "$TASK_DIR" "$COORD_NAME"`。Rex の session / 先頭 window / block の作成と pi 起動は `rex new` の一操作で行う。root は task cwd（supervisor ならその専用ディレクトリ）、他の役は `spawn` で task session 内の新しい window に立てる。返る ID は `TASK.md` の実行環境にバックエンド名と併記できるが、**自動操作は稼働枠に保存した ID を使う**。起動結果が不明なら再度 `start` しない。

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

## 停止と再開

1. `"$B" inspect "$TASK_DIR"` で記録した backend、host、Rex endpoint/instance、session、予約した役を確認する。この読み取りはオフラインでも可能。枠のない既存タスクなら `TASK.md` / `STATE.md` と旧ホストの実物を照合する。ID・cwd・role が曖昧なら進めない。`"$B" check "$TASK_DIR"` は現在の環境が稼働枠に合うかの確認で、停止証明ではない。
2. **旧環境で停止を確認する**。旧 herdr は `herdr workspace list` / `herdr tab list` / `herdr agent list` で照合した workspace を、旧 Rex は同じ endpoint の **別の Rex terminal** から `"$B" stop "$TASK_DIR"` で照合した session を止める。その後、旧サーバーの正常な一覧で対象が残っていないこと、旧ホストで実際に coordinator/worker と付随プロセス（移された端末、detach した処理、バックグラウンドジョブを含む）が終了し、再開設定で復活しないことを運用者が確認する。実体不明、単なる一覧/接続失敗、クライアントの終了は停止ではない。サーバー自体が終了した場合は、旧ホストのプロセスを確認して判断する。停止確認に使った対象と根拠を `PROGRESS.md`（supervisor なら `LOG.md`）に残す。
3. **運用者だけが**、停止を確認した後に `"$B" retire "$TASK_DIR" --verified-stopped` を実行する。これは停止コマンドではなく確認済みの宣言で、通信の失敗で自動実行されることはない。残った `lock` は再実行の許可ではない。操作中のプロセスが無く、旧操作の結果を確認するまで削除しない。起動したか不明な予約も、名前だけで拾い直さず旧環境で確認する。
4. 新しい端末で `"$B" detect` → `"$B" claim "$TASK_DIR" --verified-stopped`。現存する元の worktree と Git/PR を調べ、新しい workspace/session と coordinator を起動する。`TASK.md` と `STATE.md` の実行環境を新応答の ID に更新し、旧 ID では操作しない。herdr に戻す際は従来のコマンドを直接使う。Rex の同一 backend 復旧でも server instance が変われば同じ手順。Rex で worker だけが失われた場合も、曖昧な block を復用せず、必要な場合はタスク単位で止めて再開する。

同じ稼働枠の **herdr** worker だけを再起動する場合は、従来どおり旧 pane/agent と cwd、Git の状態を調べ、停止確認後に管理下の予約だけ `"$B" release-herdr "$TASK_DIR" "$WORKER_NAME" --verified-stopped` で退避する。再び `reserve-herdr` してから新しい pane を作る。稼働枠のない既存 herdr の再接続をこのコマンドに置き換える必要はない。

## supervisor

supervisor も同じ稼働枠を専用ディレクトリに持つ。既存 supervisor がいるならその場に戻り、他方には作らない。新規は `claim` してから入口を用意し、Rex なら `"$B" start "$SUPERVISOR_DIR" supervisor` と `"$B" prompt "$SUPERVISOR_DIR" supervisor "<supervisor への指示>"`。タスクの永続記録を見ても、現在の backend/host ではない実体に接続・送信・起動しない。Rex では `inspect` → `check` → `state` で現在の稼働枠と役を確認する。不明・外の backend のものは「監督範囲外」または「在否未確認」であって「停止中」ではない。
