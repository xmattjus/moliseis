# Data layer

Follow the [repository instructions](../../AGENTS.md) and read the
[domain instructions](../domain/AGENTS.md) when changing a repository contract.

- Implement domain repository contracts in `lib/data/repositories/`. The data
  layer owns infrastructure details.
- Keep ObjectBox entities and local data sources in `lib/data/data-sources/`,
  wire DTOs in `lib/data/dtos/`, and mappings in `lib/data/mappers/`.
- Reuse repository and write boundaries before adding direct data-source access.
