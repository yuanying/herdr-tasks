# 0011. Rex の poteto-mode 補助席をタスクの稼働枠で管理する

- Date: 2026-12-21
- Status: Proposed

## Context

poteto-mode はタスクごとに選ぶ進め方で、PR 担当 worker のほかに、比較や検証のため一時的な補助席を使う。補助席は PR を持たず、席ごとにモデルと推論の強さ（effort）を指定する。

変更前の Rex バックエンドは、poteto-mode の記載があるだけで稼働枠の取得と起動を拒否していた。停止を確認した既存タスクでも、選んだ進め方を維持して再開できなかった。また、委譲先の起動場所は PR 作業用の worktree に限られ、読み取り専用の補助席を PR 担当と区別して管理する方法がなかった。

## Decision

1. **適用範囲** — Rex でもタスクの明示的な選択を引き継ぐ。補助席の追加は有効な管理タスクに限る。管理外の単独利用には、所属と受領証を照合できる仕組みが用意されるまで Rex の読み替えを提供しない。
2. **担当と隔離** — 補助席は PR 担当とは別の名前と席専用の記録場所に結び付ける。書き込む席には別途専用 worktree を割り当て、成果の採否と PR は担当 worker に任せる。
3. **操作の境界** — 既存の仕事、端末、指示を守るため、補助席もタスクと同じ稼働枠で予約する。所属を照合した対象だけを操作し、呼び出し元を閉じない。通常の指示は起動した本人が入力可能と確認できたときだけ送る。起動結果や受領が不明なら再試行せず、状態表示を受領証の代わりにしない。実際の pi で補助席への指示の受領を確認できるまで、本 ADR は Proposed とする。
4. **委譲先の選択** — poteto-mode が選ぶ pi とモデルを起動ごとの明示指定として役割別の設定より優先し、effort もその起動に限って渡す。補助席ごとの恒久的な役割設定は増やさない。

### 本 ADR で決定しないこと

- プレイブックとモデルの割り当て（委譲先: poteto-mode 本体）。
- 名前・パス・起動引数の書式（委譲先: 連携手順「5 つの操作」「モデルと effort」）。

## Consequences

補助席のために別の監視・復旧経路を持たずに、停止済みタスクの進め方を保てる。一方、短いレビューでも起動元が席の予約、記録、受領確認、回収を担う。失敗が確定しない場合は、別名で席を増やすのではなく実体の調査を待つ。

## Related ADRs

- Related: [ADR-0015 役の生存を Rex と稼働枠だけで判定する](0015-rex-role-identity.md) — 補助席は worker と同じ条件で照合する。
- Related: [ADR-0013 端末のバックエンドを Rex に限定する](0013-rex-only.md) — 補助席の稼働枠は維持し、herdr との併用はしない。
- Related: [ADR-0007 poteto-mode の実行方針をタスク単位で選ぶ](0007-opt-in-poteto-mode.md) — 選択と PR の責任分担を維持する。
- Related: [ADR-0008 停止したタスクを別のターミナルバックエンドで復旧する](0008-recover-tasks-between-terminal-backends.md) — 稼働枠と停止確認の境界を補助席にも適用する。
- Related: [ADR-0010 agent とモデルを役割で選び、agy のレビューは単発で実行する](0010-role-models-and-one-shot-reviews.md) — 通常の役割別選択と poteto-mode の明示指定を両立させる。

## References

- 変更前の `scripts/backend.sh` の `claim`、`start|spawn`、`close-worker` と `scripts/lib/models.sh` の `resolve_model`（base `ef9085b`、2026-12-21 確認）。
- poteto-mode 本体 `~/.agents/skills/poteto-mode/models.md`「Models by role」、[poteto-mode を herdr / Rex で使う](../../harness/poteto-mode.md)「5 つの操作」「モデルと effort」（2026-12-21 確認）。
- [バックエンドの検証「Rex での poteto-mode の実測」](../backend-verification.md#rex-での-poteto-mode-の実測2026-12-21)（2026-12-21 確認）。
