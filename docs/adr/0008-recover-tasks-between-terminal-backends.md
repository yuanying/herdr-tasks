# 0008. 停止したタスクを別のターミナルバックエンドで復旧する

- Date: 2026-12-19
- Status: Superseded by ADR-0013

## Context

このスキルは役割と Git の作業単位をタスクディレクトリに保存する一方、実行環境には herdr の workspace、tab、pane、agent が存在することを前提にしていた。Rex で devbox に接続した端末から同じ作業手順を使うには、タスクの記録を保ちつつ、この実行環境への依存を切り離す必要がある。Rex で対応する単位は session、window、block で、herdr の ID は意味を持たない。

Rex は CLI と server API で完全 ID を返し、所属・端末プロセス・プログラムの報告を調べられる。pi は OSC 7501 で状態を通知し、別途 user メッセージを会話ログに残す。ただし状態通知は特定メッセージの受領証ではなく、一部の状態はプロセスの終了後も残る。また、隔離した Rex 端末で block ID が渡っても server endpoint が環境に渡らないことがあった。

## Decision

- herdr を維持し、Rex をもう一方の実行バックエンドとして採る。タスクの論理的な記録、worktree、役割と Git の手順は共通にする。バックエンド側のリソース識別子と未確定の操作は稼働枠の記録として分け、進捗表や supervisor の一覧には別の正を作らない。
- 適用範囲はローカルで照合できるターミナルの実体に限る。Rex の検証対象は 1.0.1 / API revision 31 と OSC 7501 を実装した pi 1.10.0。ほかの実装・組み合わせまで対応とみなさない。実際の pi の起動・受領と両方向の手順の通し検証が済むまで Proposed とする。
- 切替は旧側のプロセスの停止を運用者が確認した後、永続記録から新たな実体を作って行う。プロセスや会話は移送せず、古い ID は渡さない。同じタスクの稼働枠を重ねず、supervisor も起動したバックエンドの同一実行環境だけを監督する。
- 守る対象は、旧環境でまだ動いている仕事、新旧それぞれの端末、送る指示、既存の作業記録である。送信・停止は稼働枠で照合したサーバーと完全 ID の対象に限る。確認後の通信失敗を含め、起動・着弾が不明なら自動再試行しない。不在・通信不能から停止を推定せず、端末への書き込み成功だけから受領を推定しない。

### 本 ADR で決定しないこと

- リモート接続と認証の構成（委譲先: [バックエンドの運用](../backends.md)が参照する Rex の運用手順）。
- 異なるバックエンドを同時に監督する方式（委譲先: [supervisor 手順書](../../supervisor.md)の将来の改訂。現行の適用範囲外）。

## Consequences

新しいスキルやタスクディレクトリへの移行を要さず、端末を変えても同じ作業単位から再開できる。一方、切替は無停止ではなく、停止を証明できないときは作業を始められない。未知の起動・送信は人が照合する必要があり、Rex の管理端末への手入力との並行運用は扱わない。安全を確認できない操作を止めることを、利便性より優先する。

## Alternatives Considered

- Rex 用にスキルを複製する: 役割、PR、復旧手順が分岐して同じ永続記録を再利用しにくい。
- 両方を並行に操作し supervisor が横断する: 複数の現用実体を調停する必要があり、停止を境界とする今回の運用に不要。

## Related ADRs

- Superseded by: [ADR-0013 端末のバックエンドを Rex に限定する](0013-rex-only.md) — バックエンド間の復旧を廃止し、稼働枠と停止確認は Rex で維持する。

- Related: [ADR-0012 Rex が復元した端末を照合し、同じ稼働枠で役ごとの会話を続ける](0012-readopt-restored-rex-sessions.md) — 同じ Rex 稼働枠の復元に限る例外を扱う。
- Related: [ADR-0003 coordinator セッションの復旧](0003-coordinator-session-recovery.md) — 論理的な記録から再開する方針を継承する。
- Related: [ADR-0006 全タスクを束ねる supervisor を置き、STATE.md に状態行を持たせる](0006-supervisor-across-tasks.md) — 状態行と派生一覧はそのままに、実体を照合する範囲を選択中のバックエンドに限る。

## References

- [Rex — The CLI: Command Targets / Machine-Readable Output](https://www.superlogical.com/rex/docs/automate/cli.md)、[Server API: Discovering Methods](https://www.superlogical.com/rex/docs/automate/server-api.md)、[Program Status Protocol: States](https://www.superlogical.com/rex/docs/build/program-status.md)（2026-12-19 確認）。
- インストール済み Rex の `version --json`、`skill show` とコマンドの `--help`、pi の `ProgramStatusReporter` と `SessionManager._persist`（2026-12-19 確認）。実機プローブの範囲は [バックエンドの検証](../backend-verification.md#確認済みと未確認の範囲)。
