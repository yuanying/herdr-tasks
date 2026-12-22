# 0009. worker の許可ダイアログには coordinator が答える

- Date: 2026-12-20
- Status: Proposed

## Context

worker は pi で動き、サンドボックス拡張と pi-automode が、サンドボックスの外での実行・許可した場所の外への書き込み・ルールで確認を求める操作の前に、選択式のダイアログを出して止まる。worker は coordinator とは別の tab（Rex では window）で動くため、ユーザーがそのダイアログに気づく手がかりは tab の表示くらいしかない。サンドボックスのダイアログは 10 分で拒否として閉じ、worker は拒否されたものとして先へ進む。

これまでの手順書は、worker の承認待ちを coordinator がまず自力で対処すると定めていた。ところが coordinator が worker に返す手段はプロンプトの送信だけで、ダイアログを開いている pi への送信は Rex の送信手順でも herdr でも拒否される。そのため承認待ちの worker は、ユーザーが該当 tab を開いて答えるまで止まっていた。

## Decision

- worker の pi が出す許可や確認のダイアログには、coordinator が答える。ユーザーに判断を求めた場合も、ユーザーの回答を受けて coordinator が答える。ユーザーが worker の tab で直接答えることを前提にしない。
- coordinator が自分で決めてよいのは、担当範囲の作業で、そのタスクの worktree かタスクディレクトリの中で完結する操作の許可と、拒否である。許可は一時的なものに留め、設定に残る許可はユーザーが指示したときだけ選ぶ。
- 担当範囲やタスクの外に及ぶ操作、元に戻せない操作、外部に出る操作、内容から判断できない操作は、ユーザーに判断を求める。担当ブランチへの push は外部に出る操作として扱うが、poteto-mode が有効なタスクでは coordinator が許可してよい。
- 答えるのは、coordinator が読んだダイアログがまだ表示されているときだけとする。表示が消えた・変わった・読めないときは送らない側に倒し、答えた結果を確認できないときは答え直さずに画面を読み直す。
- 誰が何をなぜ選んだかは、タスクの記録に残す。
- 適用範囲は、coordinator が起動・管理する worker の pi ダイアログに限る。coordinator 自身と supervisor のダイアログ、エージェントの directory trust は対象外とし、従来どおりユーザーが目視で処理する。

### 本 ADR で決定しないこと

- ダイアログを見つけて答える具体的な方法（委譲先: [coordinator 手順書「worker のダイアログに答える」](../../coordinator.md#worker-のダイアログに答える)）。
- 拡張機能がダイアログの種類を端末に知らせる方法と、herdr が pi-automode の確認を `blocked` として表示しない問題（委譲先: 各拡張機能の側。herdr-tasks の範囲外）。

## Consequences

worker がダイアログで止まっている時間が短くなり、ユーザーへの問い合わせも coordinator の要判断と通知の流れに乗る。一方で、承認の多くを人ではなくエージェントが行うので、サンドボックスが期待していた「人が毎回決める」性質は担当範囲の中では失われる。coordinator の読み違いで誤った選択肢を選ぶおそれもあり、安全側に倒すための確認（表示の照合、結果の確認、記録）の手間を受け入れる。ユーザーの回答待ちのあいだにダイアログが時間切れで閉じた場合は、回答を待った分だけ worker の操作をやり直す必要がある。

## Alternatives Considered

- ユーザーが worker の tab を開いて直接答える: 気づく手段が乏しく、時間切れで拒否扱いになる。coordinator の記録にも残らない。
- すべてのダイアログを自動で許可する: 担当範囲の外や元に戻せない操作までエージェントだけで決まり、サンドボックスの意味がなくなる。

## Related ADRs

- Related: [ADR-0013 端末のバックエンドを Rex に限定する](0013-rex-only.md) — 回答方針は維持し、送信先は Rex のみにする。

- Related: [ADR-0001 herdr-tasks スキルのアーキテクチャ](0001-herdr-tasks-skill-architecture.md) — worker の承認待ちを coordinator がまず自力で対処する方針を、ダイアログに答える形で具体化する。
- Related: [ADR-0007 poteto-mode の実行方針をタスク単位で選ぶ](0007-opt-in-poteto-mode.md) — poteto-mode が有効なタスクでは push の許可を coordinator に委ねる。
- Related: [ADR-0008 停止したタスクを別のターミナルバックエンドで復旧する](0008-recover-tasks-between-terminal-backends.md) — herdr と Rex のどちらでも同じ方針で答える。

## References

- pi 1.10.0 の `ExtensionSelectorComponent`（矢印キーと j/k でしか選べない）と `InteractiveMode.showExtensionSelector` / `showExtensionConfirm`（ダイアログを `blocked` として通知する）（2026-12-20 確認）。
- 利用者環境のサンドボックス拡張 `sandbox/index.ts` の `confirmOutside` / `askToAllow`（10 分で拒否として閉じる）と、pi-automode 1.18.0 の `permissions.ask` の確認（2026-12-20 確認）。
