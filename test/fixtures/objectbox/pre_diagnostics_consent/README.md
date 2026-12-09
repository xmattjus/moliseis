# Legacy diagnostics consent fixture

`data.mdb.gz` was produced with the ObjectBox 5.3.2 binding from
`5d7e15429d7ce9a355cf50de9dd921723f9daf34` (unchanged at the TASK-60
planning head). The baseline binding opened the existing
`pre_content_sync_cursor` fixture and wrote singleton 1 with
`crashReporting: true` and an additional content cursor of
2026-10-12 08:29 UTC. The existing settings, cache and relations were
left in place. The regression reopens a temporary copy.
