# Flutter UI

Follow the [repository instructions](../../AGENTS.md). For navigation, modal
presentation or the Admin workspace, read the
[routing instructions](../routing/AGENTS.md).

- Use domain-facing contracts in UI and ViewModels. Keep privileged backend
  details out of the UI.

## Flutter UI composition

- Before creating or changing widgets, Screens, or ViewModels and when reviewing
  Flutter UI code, read the [Flutter UI skill](../../.agents/skills/molise-is-flutter-ui-engineering/SKILL.md).
  Apply its composition, ownership and review guidance together with this file.
  It takes precedence over conflicting generic Flutter skills within its
  specific UI scope but cannot override applicable repository instructions or
  approved specifications.
- UI file/build lengths are review heuristics, not automatic failures. Do not
  split code mechanically to meet a threshold or refactor unrelated legacy
  Screens solely for size.

## ViewModel command contracts

For new ViewModel async actions:

- Default to `createResultCommand` / `createResultCommandNoParam` from
  `lib/utils/result_command.dart`. They wrap `command_it.Command<P, Result<T>?>`
  and reject concurrent invocations while running; consumer-required coalescing
  belongs in orchestration.
- Use `RestartableCommand<P, T>` from `lib/utils/restartable_command.dart` only
  when newer intent must supersede older work, such as search or identity/selection
  reads. Its child commands and `switchMap` revoke obsolete work's publication
  authority even when physical work continues. It is not the default for actions.
- Keep expected failures as `Result.error`; raw throws are unexpected runtime or
  programming failures. Do not catch generic `Object` and convert it to
  `Result.error` to bypass lifecycle or error routing. While commands remain live,
  handled unexpected failures use the configured `command_it` global reporter.
- Views trigger commands rather than duplicating ViewModel orchestration.

`command_it 9.5.2` has a late-throw-after-dispose limitation: after deferred
internal notifier teardown, raw async throws can fail on disposed state before
reaching the global handler. Preserve ViewModel lifecycle guards; global reporting
cannot make post-dispose throws safe. Re-audit this when upgrading `command_it`.
