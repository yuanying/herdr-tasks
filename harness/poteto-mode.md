# poteto-mode を herdr / Rex で使う

`<poteto-mode>` は poteto-mode 本体の絶対パス（インストール後は `~/.agents/skills/poteto-mode`）。
本体の `SKILL.md` と選んだプレイブックを読み、この文書でサブエージェント操作をタスクのバックエンドに読み替える。
`<herdr-tasks>` はこの文書を同梱するスキルの絶対パス。

## herdr-tasks のタスクで有効にしたとき

`TASK.md` の「実行環境」に `- poteto-mode: 有効` があるタスクだけが対象。次を除き、
[coordinator.md](../coordinator.md) と [worker.md](../worker.md) の役割・運用は維持する。

- **進め方は poteto-mode。** Autonomy と選んだプレイブックが、herdr-tasks の要判断の条件、
  マージ前の承認、成果を伴う片付け前の確認に優先する。herdr-tasks 独自の承認を追加しない。
  人の判断を待つのは Autonomy の「元に戻せない書き込み」か、プレイブックが人に判断を渡す箇所
  （Babysit の「human's call」、Autopilot の operator gate など）だけ。明示的なユーザー指示、
  サンドボックス、権限、リポジトリや forge の保護はこの読み替えで解除しない。
- **worker のダイアログは coordinator が答える。** [coordinator.md「worker のダイアログに答える」](../coordinator.md#worker-のダイアログに答える)
  に従う。この読み替えでは、担当ブランチへの `git push` の確認も coordinator が許可する。
  ほかの線引きは同節のまま変えない。
- **要判断の記録は herdr-tasks。** 人の判断を待つときは coordinator が `coordinator.md` の
  「監視とエスカレーション」に従い、`STATE.md` の該当行、1 行目の状態行と「未解決の要判断」を
  更新し、通知と pane で伝える。worker は先に coordinator に届ける。手順書の「自力での解消を
  2 回」の規定を別の承認条件にしない。実行不能な手順を成功扱いせず、作業結果に理由を残す。
- **プレイブックを回すのは依頼を受け取ったセッション。** coordinator はプレイブックを選び、
  判断・分担・検証を行うが、対象リポジトリは編集しない。実装・テスト・PR 作成を要する手順は
  作業単位の worker に渡す。worker は渡された範囲のプレイブックを自分で回し、自分の PR を出す。
  マージを扱うプレイブックも担当単位と検証を保ち、実行可否は上記の承認ルールで決める。
- **1 PR = 1 worker は変えない。** パネル席や検証役は一時的な補助 agent で、PR の担当ではない。
  書き込む補助 agent が必要なら coordinator が管理する専用 worktree に隔離し、候補の差分・
  コミットを PR 担当 worker に渡す。補助 agent は PR を出さず、担当 worker が採否と検証を引き受ける。
- **タスクの記録は 3 ファイルのまま。** `TASK.md` に仕様、`STATE.md` に現在の作業単位と要判断、
  `PROGRESS.md` に日付つきの経緯を残す。一時的な席の記録と中間成果は `notes/poteto/` に置く。
  再開に必要な場合は `STATE.md` の「次にやること」からその回の記録を指す。
  再開時は席の記録と実体を先に突き合わせる。記録された補助 agent の tab・block・worktree は、
  `coordinator.md` の再開判定で未記録の PR 作業単位として取り込まない。席を重複して立てない。

PR 担当 worker には `spawn` の kickoff 1 行目に続けて、`coordinator.md` の「プロンプトを送る」
にある herdr-tasks の `worker.md`、指示ファイル、`TASK.md` を読む順を伝える。poteto-mode の
`worker.md` は行動規則、herdr-tasks の `worker.md` は担当範囲・成果物・報告先の手順とし、
承認・エスカレーション・片付け前確認で食い違うときは上の規則に従う。立て直し時も同じ kickoff を使う。
補助 agent に herdr-tasks の PR 担当 worker の責務を課さない。

## 5 つの操作

### Rex

[バックエンドの運用](../docs/backends.md)の稼働枠を使う。停止確認後の再開も通常の `claim` → `start` と同じ。
以下は `<herdr-tasks>/scripts/backend.sh` の引数。実行時はパス・名前・メッセージを具体値に展開して単独で呼ぶ。
herdr の tab / pane は Rex の window / block に読み替え、名前でなく稼働枠の ID を使う。

| 操作 | Rex での扱い |
| --- | --- |
| **spawn** | PR 担当は `spawn TASK_DIR work-<slug> WORKTREE_PATH`、補助席は `spawn TASK_DIR panel-<slug>-<seat> SEAT_DIR`。どちらも下記のモデル引数を付ける。同じ task session 内に作られた block ID を控える。起動結果不明なら別名でも再試行せず、`inspect TASK_DIR` と実体を照合する。kickoff は herdr と同じく 1 行目を `Read <poteto-mode>/worker.md before anything else.`（絶対パス）とし、続けて役割、ゴール、指示・対象・結果ファイルの絶対パスを **send** で送る。 |
| **send** | 変更は先に指示ファイルか brief に残し、`prompt TASK_DIR NAME MESSAGE`。所属・前景 PID・cwd・OSC が照合でき、`idle` / `done` の場合だけ送る。着弾は pi の JSONL 受領証で判定。不明なら保留し、再送しない。遅れて受領証が届いた場合のみ `ack TASK_DIR NAME` で保留を解く。 |
| **wait** | 各席の着弾確認後に `wait TASK_DIR NAME` をバックグラウンドで実行。`state` / `read` にも同じ引数を渡せる。`blocked` には送らず、画面と許可範囲を確認して coordinator が `answer TASK_DIR NAME TITLE CHOICE` で対応する。`error` や停止を成功とせず、画面と成果物を確認する。 |
| **close** | 回収後に `close-worker TASK_DIR NAME`。呼び出し元は閉じない。同じ稼働枠では閉じても予約名を再利用しない。停止確認後に、下の herdr と同じ手順で隔離した worktree を片付ける。 |
| **isolate** | 下の herdr と同じく coordinator が `~/bin/herdr-task-worktree --repo REPO --path TASK_DIR/worktrees/BRANCH --branch BRANCH --base SHA` で隔離する。書き込む補助席も起動 cwd は変えず、専用 worktree の絶対パスを brief に記す。 |

補助席は有効タスク限定。名前は `panel-demo-1` のように英小文字・数字の語をハイフンで結ぶ（接頭辞込みで最大 32 文字）。
`SEAT_DIR` は **`$TASK_DIR/notes/poteto/<席の名前>` と実パスが一致するディレクトリ**を事前に作る。
下記の席の記録・結果回収の規則は Rex にも適用する。

### herdr

| 操作 | herdr での扱い |
| --- | --- |
| **spawn** | [coordinator.md「worker を起動する」](../coordinator.md#6-worker-を起動する)の tab・pane・agent の起動手順に従う。タスクと同じ workspace に `herdr tab create` で開き、この読み替えでは `TASK.md` の既定の agent kind にかかわらず、委譲先の `herdr agent start` は `--kind pi` と以下のモデル引数を使う。kickoff 1 行目は `Read <poteto-mode>/worker.md before anything else.`（絶対パスに展開）とし、その後に役割、ゴール、指示・対象・結果ファイルへの絶対パスを渡す。kickoff の送信は `send` と同じ。 |
| **send** | 指示を変える場合は先に指示ファイル（補助 agent は brief）に残す。`herdr agent get` で対象を確かめ、実行中なら `wait` で現在のターンが止まるまで待つ。`blocked` なら原因を確認し、入力を受けられる状態に戻してから送る。[SKILL.md「プロンプトの着弾を確認する」](../SKILL.md#プロンプトの着弾を確認する)のとおり、`<herdr-tasks>/scripts/prompt-agent.sh` で着弾を確認する。送信前からの `working` は着弾の証拠にせず、無条件に再送しない。 |
| **wait** | [coordinator.md「完了待ちはバックグラウンドに置く」](../coordinator.md#完了待ちはバックグラウンドに置く)を使う。全席に送ってから席ごとに `herdr agent wait` をバックグラウンドで張り、同節の 3 状態（`idle` / `done` / `blocked`）を対象にする。待ちが返ったら pane と成果物を確認する。停止だけでは成功ではない。 |
| **close** | 結果を回収してから、[coordinator.md「片付け」](../coordinator.md#11-片付け)の tab の閉じ方に従い、作成時に得た ID の tab だけを閉じる。隔離した worktree は本体の Worktree cleanup に沿って確認し、成果の退避後に `~/bin/herdr-task-worktree remove` で片付ける。未コミット・未追跡の変更を強制削除せず、無関係の tab や workspace を閉じない。有効タスクでは確認の要否は上記に従う。 |
| **isolate** | 書き込む席は `~/bin/herdr-task-worktree` で基点を指定して専用 worktree を作る。PR 担当 worker の配置と記録は [coordinator.md「worker を起動する」](../coordinator.md#6-worker-を起動する) に従う。補助 agent 用も `$TASK_DIR/worktrees/` の直下に作るが、補助席と分かる固有のブランチ名を使い、作成前にそのパスを席の記録に残す。プレイブックが未コミット差分も対象にするなら、起動前に専用 worktree へ持ち込む。 |

PR 担当 worker の名前・tab ラベルは [SKILL.md「命名規則」](../SKILL.md#命名規則) のとおり。
補助 agent は同じ slug・長さ・衝突回避の規則で、作業単位と席を識別できる名前にする
（例: tab `add-retry-interrogate-1`、agent `panel-add-retry-interrogate-1`）。`work-` は
PR 担当 worker に残す。タスクの中では起動元が、席の名前・brief・結果の回収先、隔離するなら
worktree のパスと基点を作成前に `notes/` に残す。作成後に tab・pane ID を記録し、回収と片付けも担当する。
補助席は PR 担当 worker 用の `AGENTS.md` の再開経路を使わない。席が文脈を失ったら起動元が
記録と成果を確認し、同じ範囲の kickoff で立て直す。

### 結果と読み取り専用の席

補助席の tab / block の cwd は `notes/` 内の席専用ディレクトリにする。supervisor が cwd から
PR 担当 worker と数える `worktrees/` には tab / block を立てない。対象は絶対パスで伝え、書き込む席の
リポジトリ操作は指定された専用 worktree に限る。

読み取り専用の席には専用 worktree は不要。複数席に渡す証拠は同じコミットを指定するか、
未コミット差分を含めて先にスナップショットを保存し、そのパスを渡す。結果回収まで入力を固定する。
読み取り専用の席はリポジトリを編集したり、
生成物が対象に残るコマンドを実行したりしない。再現コマンドが対象を書き換えるなら読み取り専用ではなく
`isolate` を使う。読み取り専用は brief による制約で、バックエンドがファイル権限を変更するわけではない。

座席ごとの結果ファイルを先に指定する（例: `$TASK_DIR/notes/poteto/<run-id>/<seat>.md`）。
全席に同じ入力を渡す場合も、出力は共有しない。席は結果を指定ファイルに書き、最終応答で絶対パスを返す。
起動元がファイルの内容を読み、プレイブックが求める再検証と取りまとめを行う。pane だけに長い結果を残さない。

### モデルと effort

本体の `models.md` で委譲先ごとにモデルと effort を決める。PR 担当・補助席とも毎回明示する。

- **herdr**: `herdr agent start` の `--` の後に `--model <provider>/<model>`、effort の指定があれば `--thinking <level>` を渡す。
- **Rex**: `spawn` の cwd の後に `--agent pi --model <provider>/<model> --thinking <level>` を付ける。
  補助席では `--agent pi` と `--model` のどちらを省いても起動を拒否する。
  `--role` を使うなら cwd の直後に置く。役割は省略時の agent・モデルを決めるだけで、上記の明示引数がタスク・利用者設定・既定値より優先する。
  `models.md` は自動では読まれない。effort は起動ごとの指定で、省略時は pi に任せる。coordinator の `start` は通常の役割別選択のまま。

effort は `--thinking` で渡し、`--model` の `:level` 記法と併用しない。
指定のレベルを選んだモデルが受け付けない場合は、pi で使える範囲に読み替える。対応が無ければ
`--thinking` は省略し、その旨を報告する。モデルも代替した場合は明記し、指定席が動いたとは数えない。

## `/skill:poteto-mode` を単独で使うとき

Rex の読み替えは管理タスク専用。単独利用では所属と受領証を照合する稼働枠がないため使わない。

herdr-tasks の管理外でも `HERDR_ENV=1` であれば、呼び出した pi が今の workspace 内で上の
5 操作を使える。タスクの枠や `TASK.md` は作らず、呼び出したセッションが席の起動・待機・回収・
片付けを持つ。結果や brief の置き場は書き込み可能な専用ディレクトリを選び、使うパスを kickoff で渡す。
`~/bin/herdr-task-worktree` はタスク配下のパス専用なので、単独利用の `isolate` では許可された
環境の worktree 操作を使う。書き込む席を隔離できない場合は、同じ checkout に書かせない。

`HERDR_ENV=1` でなければこの読み替えは使わない。使えるサブエージェント手段があれば本体の契約に
従って使い、無ければ単独でできる手順に限る。パネル等を実行できなかった箇所は結果に明記する。
