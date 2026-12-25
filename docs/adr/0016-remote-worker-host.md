# 0016. 別ホストの worker を手元の稼働枠から個別に管理する

- Date: 2026-12-25
- Status: Accepted

## Context

iPhone アプリの開発では、タスクを管理する Linux の devbox とは別に、ビルドと Simulator に Mac を使う。worker を devbox に置くと、変更のたびに Mac へ作業内容を転送して検証する必要がある。一方、タスクを丸ごと Mac に移すと、devbox の coordinator がほかの作業単位とまとめて管理できない。

Rex は別ホストの端末（block）を操作できるが、pi の会話記録と作業ディレクトリは実行したホストにある。また、最後の block が消えても端末のまとまり（session）は残った。稼働中の Mac でも接続がタイムアウトしたため、応答がないことから worker の終了は判断できない。

## Decision

1. **配置** — 明示した対話 worker だけを別ホストに置く。相手の worktree で実装からテスト、相手の認証による push と PR 作成まで行う。相手では worker ごとに専用 session を作り、閉じるときは空になった session だけを消す。同じホストの役は引き続きタスクの session にまとめる。
2. **管理と照合** — タスクの記録と、役を端末に結び付ける稼働枠の正は devbox だけに置く。呼び出し元と root block は devbox で照合し、worker の所属・起動したプロセス・受領だけを記録した相手で照合する。起動・再起動・閉鎖・ダイアログへの回答は記録した root block に限る。supervisor が監督するのは同じサーバーの coordinator だけとする。
3. **写しと報告** — タスク仕様・その役の指示・手順書と入口は、ユーザーが認めたホストにだけ送る。ツールは許可の有無を検査しない。coordinator が許可を確認できなければ送信・起動しない。認証情報やそのホストに送れない情報は写しに含めない。出所が違う既存の記録には書かず、写しを更新できなければ起動・入力しない。worker は写しを編集せず、自分の端末で報告する。専用の記録置き場に残した成果は coordinator がサンドボックス内で回収する。
4. **不明時の扱い** — 通信不能や session の消失を停止としない。起動や着弾が不明なら自動再試行せず、別ホストにも振り替えない。停止を確認できた worker だけを同じホスト・session で再開する。稼働枠を退役させる前には相手の停止も運用者が確認する。

### 本 ADR で決定しないこと

- 接続名、ファイルの配置と回収・復旧の操作（委譲先: Rex の運用「別ホストの worker」）。
- SSH、モデルと GitHub の認証・許可の設定（委譲先: 各ホストの運用者）。

## Consequences

Mac のツールを使う作業だけを現地で完結できる。相手で session を共有しないため、最後の worker を判定する共有記録も要らない。一方、事前許可された backend.sh から別ホストで pi を起動できるようになる。送信先と指示の内容を起動前に確認し、相手側の認証とサンドボックスに依存することを受け入れる。coordinator が SSH でテストを再実行すると Mac 上でサンドボックスなしに動く。そのため差分と worker が残したテスト出力、PR の CI を確認し、自分で再実行するのは差分を読んだ後に限る。Mac がスリープして接続できなければ状態は不明になり、復帰まで再開や片付けを待つ。devbox の session の停止だけではタスク全体を停止できない。

## Related ADRs

- Related: [ADR-0013 端末のバックエンドを Rex に限定する](0013-rex-only.md) — 1 タスク 1 session の範囲を同じホストの役とする。
- Related: [ADR-0015 役の生存を Rex と稼働枠だけで判定する](0015-rex-role-identity.md) — Decision 項 1（照合の範囲）の同じホスト・接続先という条件を、別ホスト指定時は呼び出し元側と対象側に分けて適用する。
- Related: [ADR-0005 タスクディレクトリに手順書への入口を置き、coordinator をそこに座らせる](0005-task-directory-entry-point.md) — 相手にも worktree の親に入口を置く。
- Related: [ADR-0006 全タスクを束ねる supervisor を置き、STATE.md に状態行を持たせる](0006-supervisor-across-tasks.md) — supervisor の監督範囲を広げない。

## References

- タスク記録 `~/.local/state/herdr-tasks/remote-worker-host/TASK.md`「背景」「ユーザーの決定」、同 `notes/probe/probe.log`「variant a」「variant b: launch」「unreachable」（2026-12-25 確認）。
- [Rex の検証「別ホストの worker の手動検証」](../backend-verification.md#別ホストの-worker-の手動検証2026-12-25)（2026-12-25 確認）。
- [Rex の運用「別ホストの worker」](../backends.md#別ホストの-worker)、[backend.sh](../../scripts/backend.sh) の require_run、load_block、sync_worker、close_worker（2026-12-25 確認）。
