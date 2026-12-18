# moliseis — AGENTS.md

Repository-wide operational rules for Molise Is. Read an area's instructions
before changing or reviewing its code. Read them also when working on tests,
specifications or callers that cover the area from outside its directory.

- [Data](lib/data/AGENTS.md) for repository implementations, persistence, DTOs and writes.
- [Domain](lib/domain/AGENTS.md) for domain rules, use cases and repository contracts.
- [UI](lib/ui/AGENTS.md) for widgets, ViewModels and command behavior, including the shared helpers in `lib/utils/`.
- [Routing](lib/routing/AGENTS.md) for route ownership, restoration and Admin presentation, including its workspace and shared modals under `lib/ui/`.

## 1. Think Before Coding

- State assumptions that affect the outcome. Ask when ambiguity changes the
  scope or result. Raise simpler approaches when they change the tradeoff.
- Use the user's request to set the outcome, approved plans or specifications
  to guide execution, and applicable repository instructions to govern the work.
  Verify behavior against relevant code, callers, tests, contracts, and authoritative docs.
  Pause affected work and surface material contradictions for resolution.

## 2. Simplicity First

- Reuse sound patterns. Choose the smallest design that covers supported
  behavior and plausible failures. Justify new dependencies and abstractions.
- Get explicit user authorization for new architectural patterns, frameworks,
  shared abstractions, or cross-cutting conventions unless the request or an
  approved plan or specification already authorizes them. Resolve routine local
  decisions independently. Prioritize delivery time or cost only when asked.

## 3. Surgical Changes

- Keep edits tied to the request. Preserve unrelated working-tree changes and
  avoid incidental refactors, formatting, and cleanup.
- Remove imports, variables, and helpers made unused by your changes.

## 4. Goal-Driven Execution

- Define observable success and verify it. Use a brief plan when multiple steps
  need coordination.
- Add a focused regression test when existing coverage misses the behavior.
  For refactors, compare affected behavior before and after where practical.

## 5. Delegation

Use `.codex/agents/` role instructions when supported; keep model, sandbox, and
prompt configuration there. Delegate selectively, not for trivial work or extra
opinions after sufficient evidence exists. Prefer parallel independent reads;
avoid concurrent writers on the same production surface.

Give each task explicit scope, expected results, constraints, and evidence
requirements, with one owner per bounded implementation. The main agent retains
request interpretation, scope, evidence reconciliation, integration, and final
architecture/readiness judgments. Verify material delegated conclusions rather
than treating reports as authority. Subagents must not broaden scope; confirmed
contradictions that make the task unsafe or impossible require escalation.

## 6. Shared architecture contracts

- Keep presentation, ViewModel orchestration, domain rules, persistence, and
  backend enforcement in their owning layers.
- Keep Provider/`ChangeNotifier` for state and dependency injection, with
  `lib/config/dependencies.dart` as the primary composition root. Do not introduce
  parallel state management.
- Preserve deliberate local exceptions rather than performing unrelated
  architectural cleanup.

Use `Result.success(T)` / `Result.error(Exception)` for expected recoverable
failures across repository, use-case, and ViewModel boundaries. Translate expected
infrastructure failures at the boundary owning the error contract, preserving
logging/reporting. Internal code and Result transformations may throw; there is
no blanket prohibition on exceptions.

## 7. Application logging

- Use typed events through `Logger.log(event, error: error, stackTrace: stack)`.
  Pass original causes/stacks; Debug Talker retains them and `extra` locally.
- Talker creation, sink, console/history, observer and viewer/export are guarded
  by `kDebugMode`, excluding both Profile and Release. Sentry reporting remains
  independent of the optional Talker instance; do not gate `Logger.log` itself.
- Ordinary callers do not choose remote policy. Severity alone never authorizes
  a report. Add new remote event families only through AppLogger's reviewed,
  bounded projection; never forward raw input, URLs, messages or stack text.
- Respect the existing terminal reporting owner. A returned `Result.error` may
  already be reported; logging/rethrowing it elsewhere must not add a capture.
- Diagnostics must not change results, persistence, retries or exception
  propagation. Avoid fallible pre-rendering of logging arguments.
- Business code must not call Sentry capture, breadcrumbs, structured logging,
  scope mutation or manual tracing directly. Bootstrap/network, consent and
  the local Talker viewer/observer retain their approved roles.
- Use `runTracedResult` for existing manual Result traces; it never reports
  exceptions. Review automatic SDK integration ownership before enabling capture.
- Configure Sentry only through `lib/config/sentry_configuration.dart`; native
  acceptance may override only DSN, environment and transport. The contracts live in
  [application-observability](openspec/specs/application-observability/spec.md),
  [session-replay-privacy](openspec/specs/session-replay-privacy/spec.md) and
  [sentry-consent-lifecycle](openspec/specs/sentry-consent-lifecycle/spec.md), and are
  guarded by `test/config/sentry_configuration_test.dart` and
  `test/utils/logging/sdk_boundary_test.dart`. Never adapt a failing privacy test to
  new behavior: change required behavior only through an intentional, reviewed spec
  change. Fixing a test to restore conformance remains allowed.
- These project rules take precedence over generic bundled Sentry skill examples.
  `test/utils/logging/sdk_boundary_test.dart` guards representative bypasses;
  it does not prove semantic correctness or payload privacy.

## 8. Supabase and database contracts

Current migrations and SQL definitions are authoritative for schema, constraints,
RLS, transactional invariants, and RPC behavior.

- Keep database invariants server-side; Flutter must not be their sole enforcer.
- Preserve existing RPC/transaction boundaries instead of direct table writes.
- Do not weaken RLS, authentication, authorization, service-role, or secret
  boundaries. Keep privileged operations behind existing Edge Function/RPC
  boundaries.
- For database contract changes, inspect affected SQL, Edge Functions, callers,
  generated/shared types where applicable, and regression tests.
- Never expose secret values, full authorization headers, or secret-bearing
  environment contents in source, plans, logs, tests, or chat output.

## 9. Generated code and verification

- Change generator inputs rather than hand-editing generated output. For
  ObjectBox, `dart_mappable`, and Envied, use the established `build_runner`
  workflow, typically `dart run build_runner build --delete-conflicting-outputs`.
  Inspect generated diffs and retain only intentionally caused changes.
- Start with the smallest relevant checks; broaden for shared contracts and risk.
  Follow explicit plan/specification acceptance requirements. Common Flutter
  checks are `flutter analyze` and `flutter test`; follow affected Deno code/tests
  for Edge Function formatting, type checks, and test commands.
- Never invent repository facts or claim a command, test, migration, build,
  deployment, or smoke check passed without executing it and observing success.
- For version-sensitive behavior, inspect the checkout's actual versions and use
  authoritative local source or current official documentation. Use available
  documentation tools within permissions; no particular search tool is required.

## 10. GitHub contributions and pull requests

- `main` is an integration branch. Agent-authored changes intended for it go
  through PRs; direct pushes require an explicit user exception, regardless of
  urgency or change size. Local experiments and uncommitted work need no PR.
- Use one PR per cohesive, independently reviewable change, normally one per
  OpenSpec change. Keep related implementation, tests, docs, generated artifacts,
  and review fixes together; add review-fix commits to the same open PR.
- Agents may create/update PRs within authorized work. Merging requires explicit
  user authorization, as does bypassing branch protections or required checks.
- Generate PR titles with the repository-local
  `.agents/skills/strict-conventional-commit/SKILL.md` and its `--pr-title` mode.
  Consider the entire PR against its base; staging alone does not represent it.
- Follow `.github/PULL_REQUEST_TEMPLATE.md` for descriptions, including via CLI
  or API. Only `Why` is mandatory. Keep descriptions concise; do not duplicate CI
  outcomes, file summaries, logs, or execution histories. Retain materially
  necessary optional information as required by the template.
