# 0014. Rex の稼働枠を端末と前景プロセスで照合する

- Date: 2026-12-22
- Status: Superseded by ADR-0015

## Context

Rex の再起動後、penelope の session と block（端末）は同じ ID で復元されたが、端末の中には元の pi ではなく新しいシェルがいた。タスクと端末を結び付ける記録（稼働枠）は、サーバーの起動ごとに変わる instance が違うため worker の起動を拒んだ。

従来の復旧は全役を一括で新しい instance に結び直し、coordinator の pi が元の会話を開いたことを確認していた。これでは、タスクの記録から仕事を再開できても、新しい会話や別の agent からは worker を戻せない。逆に端末 ID だけでは、そこにいるのが起動した worker かどうかは分からない。

新しい会話では、pi が最初のメッセージを保存するまで Rex に再開コマンドを報告しない。この報告だけで会話の保存先を確かめると、起動直後の root に最初の指示を送れない。

## Decision

1. **同じ稼働枠の継続** — 同じホスト・接続先で、記録した session と root block（coordinator または supervisor の端末）、呼び出し元と操作対象の所属を完全 ID で照合する。instance の一致や付け替えは求めない。別の稼働枠を作るには引き続き運用者の停止確認を要する。
2. **root の役割** — root block の前景で専用ディレクトリから起動した agent が役を担う。運用者による起動は pi に限らない。スキルによる対話起動は pi のままとし、worker と補助席の起動・再起動・閉鎖・ダイアログへの回答はそのタスクの root block に限る。
3. **仕事の保護** — worker と補助席は起動 PID と起動時刻、端末の前景で見分ける。旧記録に起動時刻が無い間は PID の記録時刻と前景も使う。停止を確認した役だけを同じ会話の保存先で起動し直す。旧端末が残る場合は旧プロセスの残存を調べ、空のシェル以外を閉じない。所属や停止が不明なら再起動しない。
4. **指示の保護** — 別の端末からの指示は、対象の前景が入力可能な pi で、役の会話記録で受領を確認できる場合に限る。root の保存先は前景の pi の再開報告で確かめる。再開記録が空の間だけ、スキルが保存先を指定して起動した pi と前景が同一だと確認できれば、その起動時の指定を使う。状態表示だけでは受領とせず、着弾が不明な指示は再送しない。

### 本 ADR で決定しないこと

- プロセス検査の方法と再開コマンド（委譲先: Rex の運用「停止と再開」）。
- Rex 自体の自動再開設定（委譲先: Rex サーバーの運用者）。

## Consequences

実機で Rex の再起動から worker の再起動・受領確認まで通して検証できるまでは Proposed とする。

スキルが起動した root には最初の指示から自動で送れるが、手動起動した新しい会話には運用者が最初のメッセージを入力する必要がある。

運用者は root を起動するだけで、会話を失っていても同じ稼働枠から仕事を続けられる。一方、root block で何を起動するかは運用者の責任となり、pi 以外には他の端末から自動で報告できない。旧プロセスの検査にはホストのプロセスが見える環境が必要で、古い記録の PID が再利用された場合には安全のため再起動を断ることがある。

## Related ADRs

- Superseded by: [ADR-0015 役の生存を Rex と稼働枠だけで判定する](0015-rex-role-identity.md) — ホストのプロセス検査を廃止する。
- Related: [ADR-0003 coordinator の会話文脈が失われても再開できる状態をタスクディレクトリに残す](0003-coordinator-session-recovery.md) — 会話を失ってもタスクの記録から再開する。
- Related: [ADR-0005 タスクディレクトリに手順書への入口を置き、coordinator をそこに座らせる](0005-task-directory-entry-point.md) — 手動起動した agent も同じ入口を使う。
- Supersedes: [ADR-0012 Rex が復元した端末を照合し、同じ稼働枠で役ごとの会話を続ける](0012-readopt-restored-rex-sessions.md)
- Related: [ADR-0013 端末のバックエンドを Rex に限定する](0013-rex-only.md) — Rex 限定とスキルによる対話起動の範囲は変えない。
- Related: [ADR-0008 停止したタスクを別のターミナルバックエンドで復旧する](0008-recover-tasks-between-terminal-backends.md) — 別の環境への切替ではなく、同じ稼働枠の継続を扱う。
- Related: [ADR-0011 Rex の poteto-mode 補助席をタスクの稼働枠で管理する](0011-manage-poteto-seats-in-rex.md) — 補助席にも worker と同じ操作の境界を適用する。

## References

- `@earendil-works/pi-coding-agent` 1.11.0 の `docs/terminal-setup.md`「Program resume」と `dist/modes/interactive/interactive-mode.js` の `InteractiveMode.handleEvent`（`programResume.reportIfNone`）、変更前の `fca3945` の `scripts/backend.sh` の `status`（2026-12-23 確認）。
- [バックエンドの検証「Rex 再起動時の復元」](../backend-verification.md#rex-再起動時の復元2026-12-22) と [「root の project 設定と pi --continue」](../backend-verification.md#root-の-project-設定と-pi---continue2026-12-22)（2026-12-22 確認）。
- 変更前の `46dae12` の `scripts/backend.sh` の `verify_instance`、`scripts/lib/rex-recovery.sh` の `readopt`、`root_conversation`、`prepare_relaunch`、[Rex の運用「停止と再開」](../backends.md#停止と再開)（2026-12-22 確認）。
