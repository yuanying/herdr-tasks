# Rex の検証

## 確認済みと未確認の範囲

- Rex CLI は手元の `/opt/homebrew/bin/rex` の `version --json`（1.0.1、API revision 31）、各コマンドの `--help`、同梱の `rex skill show` で確認した。公式の CLI/API と照合し、`server.status`、端末の `process` / `program_status` / `write` のフィールドはインストール済みバイナリのスキーマ文字列でも照合した。Web の最新版だけを対応根拠にしていない。
- pi 1.10.0 はインストール済みの `ProgramStatusReporter`（idle/working/done/blocked/error を OSC 7501 で通知）と `SessionManager`（最初の user メッセージから JSONL を永続化）を確認した。`rex skill setup` は既存設定に触れるため実行しない。
- `bash scripts/test-backend.sh` は CLI のモックで実行する。通信・認証・Rex サーバー・実際の pi の連携を検証した結果ではない。
- coordinator が隔離 Rex 1.0.1 / rev 31 の専用ソケットで `server.version/status`、`new` の完全 ID、`process.child/foreground` と `last_exit=null`、素の Bash で `program_status.records=[]`、`send` / `send-key` / `capture` を実測した。素の Bash では `REX_BLOCK` があり `REX_SERVER` は空だった。このため Unix ソケットの明示と呼び出し元 block の所属照合を実装した。
- worker の実機実行はツール単位のサンドボックス外許可が下りず、実行していない（通常 HOME の `pi --help` でも既存 trust ロックへの書き込みが拒否された）。実 pi の OSC レコードと前景の照合、ブラケットペーストと JSONL 受領、実 worker / supervisorは未検証。devbox、外部ホスト、既存設定・セッション・認証は対象外。以下は改めて承認された場合の再現手順。

## 別ホストの worker の手動検証（2026-12-25）

devbox から `rex --autostart=false -S ssh://augusta.fraction.lan` を直接使用。Mac の既定サーバー（Rex 1.0.1 / API rev 31）に検証用 session を作成した。以下は **backend.sh 経由ではない**。

- `--interactive` で pi 1.10.0 を起動。子と前景は bash から node（argv0 は pi）に変わっても同じ PID 90687。idle → 入力 → Mac の JSONL に user メッセージ → done、画面に openai/gpt-6.3-astra の応答を確認した。会話の保存先は再開報告にもあった。
- `--shell=none` と pi の絶対パスでは node が見つからず終了した。残った block の process は `{"last_exit":{"exit_code":127,"error":"exit status 127"},"home":"/Users/yuanying"}`。child と foreground はキー自体が無い。claude-bridge の応答は未確認。
- `rex cp` の往復は成功したが、転送に一時 block を使う。起動前の写しには使わない。`/quit` で動作中の pi の block は消え、空の session は残った。
- 接続拒否・到達不能は終了 4、応答するサーバーの存在しない block は 3。稼働中にも一度、接続が 10 秒でタイムアウトした。スリープそのものは試していない。
- 検証用 session とディレクトリを削除後、開始時と同じ二つの session ID と検証用ディレクトリの不在を確認した。worktree からの push や backend.sh での再起動・復旧はこの検証に含まない。

## 別ホストの worker の通し検証（2026-12-25）

boucherie の coordinator が `ba923ec` の `backend.sh` から augusta.fraction.lan の検証用 worktree を操作した。変更前に作った稼働枠でも `check` は成功し、`state` で手元の root は working、worker は done と読めた。

- `spawn --host` は約 2.3 秒で成功。手動検証で未確認だった claude-bridge/claude-opus-5-5 が応答した。`state` で idle、`prompt` で受領、`wait` で done、`read` で報告を確認した。
- 検証用 worker の記録上のホストを一時的に到達不能な 192.0.2.1 に替えた。`state`、`relaunch`、`prompt` は失敗し、`wait` は約 52 秒後に停止ではなく不明で終了した。実際の切断や Mac のスリープは試していない。
- ホストを戻すと done。稼働中の `relaunch` は拒否された。`/quit` 後の stopped からは同じ session の別 block に再起動できた。再度受領を確認し、前の指示で作ったファイル名を尋ねると、`second.txt` に `first.txt` と記録した。成果は `scp` で回収した。
- `close-worker` 後は検証前と同じ二つの session ID に戻った。消えた session の `state` は不明。

続いて `11ee048` の `backend.sh` で同じ Mac に openai/gpt-6.3-astra を起動し、`spawn --host` → `prompt` → `wait` → `read` が成功した。到達不能時の挙動と `relaunch` は上の `ba923ec` でのみ確認した。

- Mac の worker がサンドボックス内で worktree に空コミット `64e8f09` を作り、許可ダイアログなしで `git push origin verify-remote-worker-host` に成功した。`git ls-remote` の結果は HEAD と一致し、devbox からもリモートの同じコミットを確認した。Mac からの `gh pr create` は試していない。
- `/bin/echo answer-test` のサンドボックス外実行を求めさせ、`wait` で blocked を確認。`answer` で「許可しない」を選ぶと、コマンドは実行されず、worker は再試行せず done になった。「今回だけ外で実行」は試していない。
- `close-worker` 後、`inspect` に `closed` が付き、検証前と同じ二つの session ID に戻った。検証用ブランチをリモートと Mac の両方から削除し、Mac の worktree と `remote-worker-host-from-boucherie/` も削除した。

## 役ごとの起動記録と再起動後の受領（2026-12-25）

Linux、Rex 1.0.1 / API revision 31。専用 HOME、Unix ソケット、state-dir、空の設定、復元ありの専用サーバーを使った。認証を引き継がず、接続先を localhost の閉じたポートにしたダミー provider を使用した。既定サーバーは操作していない。検証スクリプトから、隔離 console、次に記録した root の完全 ID を `REX_BLOCK` に指定して操作した。初回の検証では root の会話の手動再開は試していない。

1. `claim` → `start` → `spawn`。worker の起動直後は子と前景が PID 778321、`argv0: node`、`script: /usr/local/bin/pi`。空の作業ディレクトリで trust の質問に **Do not trust** を選んだ。起動記録を一時的に旧形式の `launched/pid` のみにして `state` が `idle`。記録を戻し、`prompt` が `pi receipt confirmed`。
2. 専用サーバーの PID に SIGTERM を送り、終了を待って同じ設定で再起動。instance が変わり、同じ worker block の子と前景はともに zsh（PID 779480）、`last_exit: null`。`state` は `stopped`。
3. `relaunch` で新しい block に pi（PID 779931）が起動し、`prompt` が再び `pi receipt confirmed`。両指示の検索で該当した JSONL は 1 ファイル。確認したのは指示の受領でありモデルの応答ではない。
4. 別の worker（`--shell=none`、PID 780936）で `/quit`。2 秒後に block は一覧から消え、`process` は block not found、`state` は `stopped`。終了後に block が残る場合の `last_exit` の形は実機未確認（モックのみ）。macOS と別ホストでの起動も未検証。

### root の手動再開を含む再検証（同日）

同じ隔離手順に、別の console から root に送る操作を加えた。空の HOME では復元後の zsh の初回設定が入力の先頭を消費したため、専用 HOME に空の `.zshrc` を置いて最初からやり直した。

- 起動した root と worker（PID 918869）でそれぞれ `pi receipt confirmed`。一時的に旧形式にした worker は `idle`。専用サーバーを再起動すると worker は zsh（PID 919595）になり `stopped`。
- 復元された root block の cwd と zsh を確認し、`pi --no-approve --continue --model fixture/mock` を入力。子は zsh（PID 919594）のまま、前景は pi（PID 919820）。再開報告の所有者と前景 PID が一致し、保存先は root の `sessions/`。別の console の ID から root への `prompt` が成功した。
- worker も `relaunch`（PID 920451）後に `prompt` が成功。root と worker のそれぞれで、再起動前の指示が入った JSONL に再起動後の指示もあることを確認した。別の worker（PID 921103）の `/quit` 後は再び block が消えて `stopped`。

## Rex 再起動時の復元（2026-12-22）

Linux 上の Rex 1.0.1 / API revision 31 の既存ログと稼働中の端末を読み取った。検証のためにサーバーを停止・再起動していない。

- `rex server stop --help` は “Stopping the server ends every program running in its sessions.”、`rex server run --help` は `--restore`（既定 true）を “restore the saved sessions” とする。
- サーバーログでは 02:58:19 UTC に `restored saved sessions sessions=5 … clean_shutdown=true`、03:00:29 に `restored saved sessions sessions=3 … clean_shutdown=false`。いずれも `terminal: not replaying creation options on restore dropped="[shell command path_prepend]"`。作成時の `--shell=none` と起動コマンドは再実行されない。
- `terminal: resuming saved program program=pi rule=pi shell=zsh` の例もあったが、管理 pi は `program resume record not trusted … program=pi … reason=no_rule`。`program_resume_records` で管理 pi が報告する `--session-dir` は `rex config check` の組み込み pi ルールに無かった。設定を追加した隔離実験の結果は以下のとおり。
- penelope の session と root block の完全 ID は再起動前の記録と一致した。一方、記録した pi は PID 66018。復元後の `block call … process` では child は 03:00:29 起動の zsh（PID 600）、前景は 03:00:43 起動の pi（PID 2980）。後者の会話は通常の pi 保存先に新規作成され、管理用の会話は 02:54:03 以降更新されていない。ホスト自体は再起動していない。
- 管理 pi（PID 20092）の `/proc/<pid>/cmdline` は `pi` だけになり、`/proc/<pid>/environ` には `REX_BLOCK` が残っていた。復元後のシェルも同じ値を持つため、所属だけでは新旧を区別できない。
- 2026-12-22 に coordinator がホストで再確認した。Rex の `server.status` は PID 568、`started_at` は `03:00:29.510082393 UTC`。一方、`/proc/<pid>/stat` の starttime を CLOCK_BOOTTIME 基準で換算すると、サーバープロセスは 03:00:29.4747、復元 zsh の PID 600 は 03:00:29.5047、PID 605・608 は 03:00:29.5147 だった。**復元 zsh の一つは `started_at` より早い**。そこで、ホストで報告された PID のプロセスが rex であることを確認し、その starttime より前に起動したプロセスだけを旧プロセスとする。比較は時計の換算を挟まず同じ起動からの clock tick で行う。同一 tick 内の前後は区別できない。

- penelope の復元後に `readopt --check` を実行すると、Rex より前の 03:00:24 に起動した `devbox-proxyd`（同じ UID 501）で検査が止まった。capability 付きで non-dumpable のため、`/proc/403/environ` は root 所有（`-r--------`）で読めなかった。制御端末のないプロセスだけを除外しても、次に `sudo`（PID 462）で止まった。

devbox コンテナでは 03:00:13 起動の PID 1（`/bin/bash /bin/entrypoint.sh`）自身が制御端末を持ち、常駐サービスも端末を引き継いだ。端末の有無だけでは Rex の block への所属を判定できない。

| PID | PPID | SID | 制御端末 | environ | プロセス |
|---|---|---|---|---|---|
| 1 | 0 | 1 | pts/0 | 読める（REX_BLOCK なし） | entrypoint.sh |
| 403 | 1 | 403 | なし | 読めない | devbox-proxyd |
| 462 | 1 | 1 | pts/0 | 読めない（実効 UID は root） | sudo sshd |
| 466 | 462 | 466 | pts/1 | 読めない | sudo（use_pty） |
| 568 | — | 568 | なし | — | rex server |
| 593、600 ほか | 568 | 各 PID | pts/N | 読める | 復元 zsh |

同じ実 UID で環境を読めない未記録の旧プロセスは、親をたどって最初に環境を読める祖先に記録済みの `REX_BLOCK` があれば拒否する。PID 1 に達したら除外し、途中で親を確認できなければ拒否する。

限界: 旧 block で起動した non-dumpable なプロセスが親を失って PID 1 の直下に移って残っていても、PID の記録がなければ見逃す。

### 専用サーバーでの自動再開の実験

同日、運用中の Rex とは別に Linux の一時 HOME、専用ソケット、専用 state-dir、専用 init.lua で Rex 1.0.1 を起動した。`rex.set("resume.trust.pi.flags.--session-dir", "keep")` を指定し、同じ設定の `rex config check` は `--session-dir kept (init.lua:1)` を表示した。

`--shell=none` で Bash から `exec pi --model fixture/mock --session-dir <専用ディレクトリ>`。認証なしのダミー provider を使い、短い入力後に JSONL が生成されたことを確認した（モデル応答は接続エラー）。`PI_CODING_AGENT_DIR` を指定すると余分な `--agent-dir` が報告されたため、最終試行では一時 HOME 内の既定の agent ディレクトリを使った。

- 停止前：child と前景は同じ pi（PID 82826）。`program_resume_records` は `["pi","--session-dir","<専用ディレクトリ>","--session","<uuid>"]`、`chosen: true` だが `untrusted_reason: no_rule`。ログも `program resume record not trusted … reason=no_rule`。
- 専用サーバーの PID に SIGTERM を送り終了を待ち、同じ設定・state-dir で再起動。ログは `clean_shutdown=true`。同じ session と block の child と前景はどちらも zsh（PID 83243）、再開記録は空。**管理 pi は自動再開されなかった**。原因は設定検査だけからは特定できない。専用サーバーを停止し、一時環境を削除した。

### root の project 設定と pi --continue（2026-12-22）

別の一時 HOME と専用 Rex 1.0.1 で、空の init.lua（組み込みルール）を使用した。cwd の `.pi/settings.json` に `sessionDir` の絶対パスだけを書き、`--shell=none` の Bash から `exec pi --model fixture/mock`。project trust の確認で **Do not trust** を選び、認証不要のダミー provider で短い入力を保存した。接続エラーを使った記録の確認であり、モデルの応答は検証していない。

- PID 111586 の `program_resume_records` は `["pi","--session-dir","<設定した保存先>","--session","01a29c23-a0bc-74a8-8a7f-995034e97c8c"]`。起動引数には無い保存先も報告され、`--model` は無かった。`chosen: true`、`untrusted_reason: no_rule` で、**project 設定だけでは自動再開されない**。
- 専用サーバーだけを SIGTERM で停止し、同じ state-dir で再起動。復元した block は child・前景とも zsh（PID 112151）。そこで **`pi --continue`** を実行すると、child は zsh のまま、前景が pi（PID 112513、`argv0: pi`）になった。再開記録の保存先と UUID は停止前と一致した。
- 復帰後に別の入力を送信。指定先の JSONL は 1 ファイルで、ヘッダーの ID は上記 UUID、停止前の user メッセージと復帰後の user メッセージの両方が入っていた。専用サーバーを止め、一時環境を削除した。

復元された root からの worker の `relaunch` と上位版の受け入れは `scripts/test-backend.sh` の偽 Rex で確認した。実機での再起動を伴う通し検証や上位版の実測ではない。

## Rex での poteto-mode の実測（2026-12-21）

下記の隔離手順に沿い、Linux の一時 HOME・専用ソケット・認証なしで実行した。実行環境に `- poteto-mode: 有効` のある一時タスクを `claim --verified-stopped` → `start`。同じ session に `work-demo` と `panel-demo-1` を別 block で起動し、両方の `state` が `idle`。補助席の `read` で専用 cwd と指定した `gpt-6.3-astra • medium` を確認した。補助席への `prompt` は API キーなしで受領証を確認できず、`wait` は `idle`。成功扱いも再送もせず、`close-worker` と外部 console からの `stop` に成功した。受領成功・遅延受領の `ack`・ダイアログへの `answer` はモックで検証した。

## 役割別モデルと agy の実測（2026-12-20）

- 認証済み環境の `pi --list-models` で `claude-bridge/claude-opus-5-5` と `openai/gpt-6.3-astra` の登録を確認した。pi のモデル応答はこの調査では試していない。`agy models` と応答した対話画面で `gemini-4-neon-medium` を確認した。
- agy 1.6.1 の対話を、既存の管理 block ではなく専用 Rex window と一時 cwd で観測した。起動 PID、child / 前景 PID、OSC 7501 のオーナー PID は一致。root の app は `antigravity`。workspace trust では `blocked`、個別承認後の無害な入力では `idle → working → done` を観測した。一般のツール許可・質問に対する `answer` は未検証。
- 対話を閉じた後も SQLite の行に完全な入力文が残ったが、起動と保存先の対応、ユーザー入力と応答の区別は内部ログと未文書の DB/BLOB 型に依存した。画面エコー、OSC の `done`、ログの部分一致は着弾の証拠にしない。バージョンをまたぐ保存形式や障害時の可視性も未検証。
- 同じ一時 cwd の別 window で `--sandbox --mode plan --disable-slash-commands --model gemini-4-neon-medium --print-timeout 30s --output-format stream-json -p <無害な固定応答の指示>` を一度実行した。承認スキップなし。JSON オブジェクト 6 件のうち 1 件に応答の目印を含み、agy と専用 block は終了 0。イベントの型、実行モデルの機械的証明、タイムアウト・確認要求時の挙動、通常の差分レビューは未検証。これを対話レシートの代替にせず、単発レビューは終了と出力を両方確認する。
- `scripts/test-backend.sh` は Rex 起動引数でモデルの優先順位を確認し、`model-plan` はソケットに接続せず確認する。`scripts/test-review-agy.sh` はモックで限定された CLI 引数と失敗時の扱いを確かめる。本実装の起動経路を認証済み実機で再実行した結果ではない。

## 実機手順（Mac、独立した一時環境）

次の例は **承認後にのみ** 実行する。worktree のルートで始める。最初のシェルはプロセスの親として最後まで残す。`rex server stop` を既定サーバーには実行しない。

```bash
repo="$PWD"
pi_bin="$(command -v pi)"
rex_bin=/opt/homebrew/bin/rex

tmp="$(mktemp -d /tmp/ht-rex.XXXXXX)"
mkdir -p "$tmp/home" "$tmp/config" "$tmp/data" "$tmp/state" "$tmp/pi" \
  "$tmp/run" "$tmp/task" "$tmp/supervisor"
: >"$tmp/rex.lua"
endpoint="unix://$tmp/rex.sock"
test_path="$(dirname "$pi_bin"):$PATH"
# 既存認証の環境変数を継承させず、一時領域のみを指定。
isolated_env=(env -i PATH="$test_path" HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/config" XDG_DATA_HOME="$tmp/data"
  XDG_STATE_HOME="$tmp/state" XDG_RUNTIME_DIR="$tmp/run" PI_CODING_AGENT_DIR="$tmp/pi")
isolated() { "${isolated_env[@]}" "$@"; }
# 前景サーバーの PID をこのシェルで保持。外部リスナーを作らない。
"${isolated_env[@]}" "$rex_bin" server run --listen "$endpoint" --config "$tmp/rex.lua" \
  --state-dir "$tmp/rex-state" --restore=false --no-fs >"$tmp/rex.log" 2>&1 &
rex_pid=$!
rx() { isolated "$rex_bin" --autostart=false -S "$endpoint" "$@"; }
# ソケットが作られたら実行。失敗したら一時ログを確認し、既定サーバーにフォールバックしない。
rx api call server.version
rx api describe server.status --json
rx new isolated-console --cwd "$tmp" --shell=none --json \
  --env "HT_TEST_ROOT=$tmp" --env "HT_TEST_REPO=$repo" --env "HERDR_TASKS_REX_ENDPOINT=$endpoint" \
  -- /bin/bash --noprofile --norc -i
```

Rex で専用 endpoint に接続し、返された `isolated-console` の session/block を選ぶ。console 内で `rex --autostart=false -S "$HERDR_TASKS_REX_ENDPOINT" whoami --json` と `printf '%s\n' "$HERDR_TASKS_REX_ENDPOINT" "$REX_BLOCK"` で照合する。`REX_SERVER` が空でも構わないが、明示した endpoint と console の完全 ID が一致しなければ止める。アプリの既存設定に接続先を追加しない場合は、元のシェルから **記録した console ID と専用 endpoint** を指定した `rx send` / `rx send-key` で、専用シェルだけに以下のコマンドを入力できる。

```bash
B="$HT_TEST_REPO/scripts/backend.sh"
T="$HT_TEST_ROOT/task"
S="$HT_TEST_ROOT/supervisor"
"$B" detect                       # rex
"$B" claim "$T"
# 本物のリポジトリや worktree は作らない。cwd だけを模擬する。
mkdir -p "$T/worktrees/demo"
printf '# Isolated mock task\n' >"$T/TASK.md"
"$B" start "$T" coord-isolated   # session_id と block_id を控える
"$B" spawn "$T" work-isolated "$T/worktrees/demo"  # block_id を控える
"$B" state "$T" work-isolated    # 起動後 idle
"$B" prompt "$T" work-isolated $'検証です。ファイルは変更せず応答してください。\n2行目です。'
"$B" wait "$T" work-isolated     # done / blocked / error / idle。結果は画面も確認
"$B" read "$T" work-isolated
"$B" claim "$S"
"$B" start "$S" supervisor       # 別 session
"$B" prompt "$S" supervisor '検証です。待機してください。'
"$B" state "$S" supervisor
```

一時 pi にモデル認証を用意していない場合、モデル応答は `error` / `blocked` になり得る。プロンプト成功はモデル応答ではなく `pi receipt confirmed` を判定基準とする。認証や trust で起動前に停止した場合、既存の設定をコピーしたり無条件に承認したりしない。手元の状態に応じて阻害条件を記録する。

実際の出力スキーマも控える（セッション・ブロックには上で取得した **完全 ID** を使う）。期待は `process.child.pid` / `foreground.pid` / `foreground.cwd`、`last_exit`、`program_status.records[]` の `app/state/owner.pid`。異なれば対応済みと判断しない。

```bash
rex --autostart=false -S "$HERDR_TASKS_REX_ENDPOINT" block inspect "$WORKER_BLOCK" -s "$TASK_SESSION" --json
rex --autostart=false -S "$HERDR_TASKS_REX_ENDPOINT" block call -s "$TASK_SESSION" -b "$WORKER_BLOCK" process
rex --autostart=false -S "$HERDR_TASKS_REX_ENDPOINT" block call -s "$TASK_SESSION" -b "$WORKER_BLOCK" program_status
"$B" start "$T" coord-isolated   # 拒否され、session は増えない
```

### 既存記録からの再開

1. `isolated-console` から `"$B" stop "$T"`。専用 endpoint の `rex ls --json` で記録した ID が無いことを確認し、移動・detach した block やバックグラウンドプロセスが残っていないことを確認する。次に `"$B" retire "$T" --verified-stopped`。`$T/TASK.md` と `$T/worktrees/demo` を残す。
2. `isolated-console` で `"$B" claim "$T" --verified-stopped` → `"$B" start "$T" coord-isolated` を実行し、別の session ID が生成され、既存の記録が残ることを確認する。
3. レシート不明や通信不能での再送・起動拒否と、instance が変わっても同じ session・root block を使えることは自動モックで検証する。接続エラーを停止証明として retire しない。

最後は各自が作った専用 Rex のみを終了する。元のシェルで Rex の PID を `wait` した後、一時データを削除してよい。既存セッションや外部ホストの起動・停止はこの手順に含めない。
