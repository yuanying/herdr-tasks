# 0015. 役の生存を Rex と稼働枠だけで判定する

- Date: 2026-12-25
- Status: Accepted（別ホストの worker については [ADR-0016](0016-remote-worker-host.md) を適用する）

## Context

Rex の再起動後、同じ session と block（端末）が戻っても、前景には元の pi ではなくシェルがいた。タスクと端末を結ぶ記録（稼働枠）だけでは、指示を送ってよい相手か分からない。一方、Linux のプロセス一覧から古い仕事を探す方式では、無関係な devbox-proxyd や sudo の環境を読めず復旧が止まった。起動時にも Linux のプロセス情報を必要とし、Rex のある別の OS で同じ手順を使えない。

## Decision

1. **照合の範囲** — 同じホスト・接続先で、記録した session と root block（coordinator または supervisor の端末）、呼び出し元と対象の所属を完全 ID で照合する。サーバーの起動ごとに変わる識別子（instance）は稼働枠全体ではなく、役ごとに起動したプロセスを識別するために使う。新しい稼働枠には引き続き運用者の停止確認を要する。
2. **役の保護** — Rex が報告する端末の子プロセスと前景を起動記録に照らし、ホストのプロセス一覧は使わない。instance のない旧記録は、その役を起動し直すまで端末と起動 PID で照合する。worker と補助席の管理は記録した root block に限る。再起動では停止を確認した役だけを同じ会話の保存先で起動し直し、復元された端末では空のシェル以外を閉じない。明示的な片付けでは、記録した端末と所属を確認できれば起動結果が不明でも閉じられる。通信不能や矛盾は停止としない。
3. **入力の保護** — 専用ディレクトリで運用者が起動した別の agent も root を担えるが、自動で指示を送る相手は入力可能な前景の pi に限る。root の会話の保存先は本人の再開報告で確認し、報告がまだないときだけ起動した本人と確認できれば起動時の指定を使う。受領は役の会話記録で確認する。起動や受領が不明なら自動で再試行しない。

### 本 ADR で決定しないこと

- 照合に使う応答の項目と復旧コマンド（委譲先: Rex の運用「停止と再開」）。
- Rex の復元設定や異常終了後の残存プロセスの調査方法（委譲先: Rex サーバーの運用者）。

## Consequences

役の生存確認にホストのプロセス一覧へのアクセスは不要になる。一方、Rex の異常終了や detach で Rex の外へ切り離されて生き残ったプロセスは検出できない。残存が疑われるときは運用者が調査するまで再起動を控える。旧記録では同じ端末での PID 再利用を instance で区別できない。前景の照合と入力は別の操作なので、その間に Rex が再起動すると復元されたシェルに入力が届くおそれがある。

## Related ADRs

- Related: [ADR-0016 別ホストの worker を手元の稼働枠から個別に管理する](0016-remote-worker-host.md) — 別ホスト指定時は呼び出し元と対象をそれぞれの接続先で照合する。
- Related: [ADR-0006 全タスクを束ねる supervisor を置き、STATE.md に状態行を持たせる](0006-supervisor-across-tasks.md)
- Related: [ADR-0008 停止したタスクを別のターミナルバックエンドで復旧する](0008-recover-tasks-between-terminal-backends.md)
- Related: [ADR-0011 Rex の poteto-mode 補助席をタスクの稼働枠で管理する](0011-manage-poteto-seats-in-rex.md)
- Related: [ADR-0012 Rex が復元した端末を照合し、同じ稼働枠で役ごとの会話を続ける](0012-readopt-restored-rex-sessions.md)
- Related: [ADR-0013 端末のバックエンドを Rex に限定する](0013-rex-only.md)
- Supersedes: [ADR-0014 Rex の稼働枠を端末と前景プロセスで照合する](0014-rex-foreground-identity.md)

## References

- 変更前の `412ebd7` の `scripts/backend.sh` の `status` と `verify_root_receipts`、`scripts/lib/rex-pi.sh` の起動記録、`scripts/lib/rex-recovery.sh` の `inspect_processes`（2026-12-25 確認）。
- [Rex の検証「役ごとの起動記録と再起動後の受領」](../backend-verification.md#役ごとの起動記録と再起動後の受領2026-12-25)（2026-12-25 確認）。
- [Rex の検証「Rex 再起動時の復元」](../backend-verification.md#rex-再起動時の復元2026-12-22)、[Rex の運用「停止と再開」](../backends.md#停止と再開)（2026-12-25 確認）。
