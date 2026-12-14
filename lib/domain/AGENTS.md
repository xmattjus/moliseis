# Domain layer

Follow the [repository instructions](../../AGENTS.md) and read the
[data instructions](../data/AGENTS.md) when changing a contract its implementations use.

- Keep `lib/domain/` independent of `data` and `ui`.
- Put domain repository contracts in `lib/domain/repositories/`. Use the shared
  `Result` contract for expected recoverable use-case and repository failures.
