# Pilot

`deploy/pilot.sh` is a throwaway end-to-end check for a fresh install. It never
touches the live wiki, the live service or systemd units.

What it covers:

| Step | Check |
|---|---|
| CLI | `mem add`, `list`, `show`, `search`, `list -json` on a temp wiki |
| Server | `/health` without auth; `/v1` rejects a missing token (401) |
| Auth API | search, page read and append with `Authorization: Bearer` |
| MCP | `initialize`, `tools/list`, `tools/call` over stdio |

Run it:

```sh
./deploy/pilot.sh            # port 3299, temp dir removed at the end
./deploy/pilot.sh --keep     # keep the temp dir
```

After a real deployment also run the same checks against the live service:

```sh
curl -s http://127.0.0.1:3200/health
mem list | tail -1
vaultctl exec MEM_API_TOKEN --env MEM_API_TOKEN -- \
  curl -s -H "Authorization: Bearer $MEM_API_TOKEN" \
  'http://127.0.0.1:3200/v1/memory/search?q=test&format=text'
```

Pilot checklist for a new host:

1. `blood test` passes (26 tests).
2. `deploy/setup.sh --dry-run` shows the expected paths and token mode.
3. `deploy/pilot.sh` passes.
4. `systemctl is-active memory.service` and `curl /health` return ok.
5. `mem add` on the live wiki shows up in `mem search` and in `git log` of the
   wiki repo after the next sync.
6. Restore drill: `git clone <wiki remote> /tmp/wiki-restore` and check
   `MEM_WIKI_DIR=/tmp/wiki-restore mem list`.
