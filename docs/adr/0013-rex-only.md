# 0013. 端末のバックエンドを Rex に限定する

- Date: 2026-12-22
- Status: Accepted（別ホストの worker については [ADR-0016](0016-remote-worker-host.md) を適用する）

## Context

herdr-tasks は herdr と Rex の両方でタスクを起動できるようにしていた。
端末の作成だけでなく、入力の受領確認や許可ダイアログへの回答にも別々の手順があり、
運用者は使う端末に合わせて手順を選んでいた。運用者は今後 herdr を利用する予定がなく、
互換性を保つより Rex に一本化することを決めた。

## Decision

- 両スキルの端末操作を Rex に限定する。herdr の検出、稼働枠の管理、直接の起動・送信・回答、
  バックエンド間の切替を廃止する。既存の herdr のタスクや稼働枠は引き継がない。
- タスクごとに一つの session を作り、coordinator と各 worker を別の window に置く。
  supervisor はラベル `supervisor` の独立した session で同じサーバーのタスクだけを監督する。
- 誤った端末からの操作を防ぐため、起動元が Rex terminal か確認する入口（`detect`）を残す。
  これは送信や停止の許可ではない。稼働枠（実行環境と役ごとの端末を結び付ける記録）で
  サーバーと対象の完全 ID を照合できなければ操作しない。起動・受領が不明なら自動再試行しない。
  同じ稼働枠の復元を除き、新たな枠での再開には運用者による旧実体の停止確認を要する。
- 端末の変更と利用者の設定変更を切り離すため、スキル名、記録の場所、worktree 操作と
  環境設定の公開名は変えない。役割別モデルの起動前確認と承認の規則も維持する。

### 本 ADR で決定しないこと

- 再起動後に同じ稼働枠を復元できる条件（委譲先: ADR-0015）。
- モデルの選択と単発レビューの扱い（委譲先: ADR-0010）。

## Consequences

起動から復旧まで端末ごとに手順を選ぶ必要がなくなる。一方で Rex が使えない環境では
タスクを起動できず、別の端末製品に切り替えて作業を続けることもできない。
従来の公開名に herdr が残っても、対応する端末を示すものではない。

## Related ADRs

- Related: [ADR-0016 別ホストの worker を手元の稼働枠から個別に管理する](0016-remote-worker-host.md) — 同じ session にまとめるのは同じホストの役。
- Related: [ADR-0001 herdr-tasks スキルのアーキテクチャ](0001-herdr-tasks-skill-architecture.md) — 旧構成からの変更。
- Related: [ADR-0002 1 タスクを 1 workspace とし、作業リポジトリを tab にまとめる](0002-task-workspace-with-repository-tabs.md) — 1 タスクに集約する方針を維持し、workspace と tab を Rex の session と window に変更する。
- Related: [ADR-0003 coordinator の会話文脈が失われても再開できる状態をタスクディレクトリに残す](0003-coordinator-session-recovery.md) — 再開時の端末照合は Rex に限定する。
- Related: [ADR-0004 worker のライフサイクルは 1 PR で閉じる](0004-worker-lifecycle.md) — worker の配置と終了には Rex を使う。
- Related: [ADR-0005 タスクディレクトリに手順書への入口を置き、coordinator をそこに座らせる](0005-task-directory-entry-point.md) — 役割と cwd は維持し、端末は Rex に限定する。
- Related: [ADR-0006 全タスクを束ねる supervisor を置き、STATE.md に状態行を持たせる](0006-supervisor-across-tasks.md) — 監督対象と取り次ぎ先は同じ Rex サーバーに限定する。
- Related: [ADR-0007 poteto-mode の実行方針をタスク単位で選ぶ](0007-opt-in-poteto-mode.md) — 承認の規則は維持し、委譲先の端末は Rex に限定する。
- Supersedes: [ADR-0008 停止したタスクを別のターミナルバックエンドで復旧する](0008-recover-tasks-between-terminal-backends.md) — バックエンド間の復旧を廃止し、稼働枠と停止確認は Rex で維持する。
- Related: [ADR-0009 worker の許可ダイアログには coordinator が答える](0009-coordinator-answers-worker-dialogs.md) — 回答方針は維持し、送信先は Rex のみにする。
- Related: [ADR-0010 agent とモデルを役割で選び、agy のレビューは単発で実行する](0010-role-models-and-one-shot-reviews.md) — 対話は Rex の pi に限定する。
- Related: [ADR-0011 Rex の poteto-mode 補助席をタスクの稼働枠で管理する](0011-manage-poteto-seats-in-rex.md) — 補助席の稼働枠は維持し、herdr との併用はしない。
- Related: [ADR-0015 役の生存を Rex と稼働枠だけで判定する](0015-rex-role-identity.md) — 同じ Rex 稼働枠の復元は維持する。

## References

- 運用者の決定を記録した [PR #16「変更と理由」](https://github.com/yuanying/herdr-tasks/pull/16)（2026-12-22 確認）。
- 変更前の `b1a0fc4` の `scripts/backend.sh`（detect、claim、prompt、answer）と `docs/backends.md`「停止と再開」（2026-12-22 確認）。
- [Rex の運用](../backends.md)「前提」、[herdr-tasks](../../SKILL.md)「命名規則」、[herdr-supervisor](../../skills/herdr-supervisor/SKILL.md)「前提条件」、[coordinator 手順書](../../coordinator.md)「対話 worker を起動する」。維持する名前には `herdr-tasks`、`herdr-supervisor`、`~/bin/herdr-task-worktree`、`HERDR_TASKS_REX_ENDPOINT` を含む（2026-12-22 確認）。
