# Routing

Follow the [repository instructions](../../AGENTS.md). Apply the
[UI instructions](../ui/AGENTS.md) when changing route presentation or workspace
widgets.

## Navigation ownership

- One root GoRouter owns public destinations, shell/branch state, restoration
  and the Sync gate. Private Admin presentation is the `/admin` Workspace entry
  only; its Dashboard, Editor, Progress, dialogs, pickers, menus, feedback and
  focus belong to a local Navigator created per authority interval and entry.
- Authority or session changes never drive global navigation, router refresh
  or history repair. Retiring a private presentation does not decide durable
  work: existing draft, execution and settlement owners keep that role.
- Private callers of shared modal helpers opt into their nearest Navigator;
  shared public callers keep their existing presentation behavior.
