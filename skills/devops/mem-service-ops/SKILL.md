---
name: mem-service-ops
description: Use when deploying or verifying the mem service.
version: 3.0.0
author: mem contributors
license: MIT
platforms: [linux]
metadata:
  hermes:
    tags: [mem, wiki, blood, systemd, memory]
    related_skills: []
---

# mem service operations (v3 — Blood)

mem is a wiki memory service: markdown pages on disk (`MEM_WIKI_DIR`, default
`~/mem-wiki`) with no search index (live substring scan). Full specification:
[`docs/SPEC.md`](../../../docs/SPEC.md) in the repo at
`/home/admin/projects/mem`.

## Deploy / restart

```sh
export PATH="$HOME/.blood/bin:$HOME/clang-local/bin:$PATH"
export LD_LIBRARY_PATH="$HOME/clang-local/usr/lib/aarch64-linux-gnu:$HOME/clang-local/usr/lib"
cd /home/admin/projects/mem/mem
blood test && blood build --release
sudo install -m 0755 mem /usr/local/bin/mem
sudo systemctl restart memory.service
curl -s http://127.0.0.1:3200/health        # {"status":"ok","mode":"wiki",...}
```

The service runs `/usr/local/bin/mem server` (Blood binary); the repo is the
build source. Unit: `memory.service` (env `/etc/mem/mem.env`).

## Verify

```sh
curl -s http://127.0.0.1:3200/health
vaultctl exec MEM_API_TOKEN --env MEM_API_TOKEN -- \
  curl -s -H "Authorization: Bearer $MEM_API_TOKEN" \
  'http://127.0.0.1:3200/v1/memory/brief?format=text&limit=3'
systemctl list-timers mem-organize.timer      # nightly organizer scheduled
```

## Housekeeping

```sh
mem organize        # dedupe fact lines, rotate trash, log to mem-organizer page
```

## Backup / recovery

Single backup path: the wiki directory is a git repo mirrored to the private
GitLab project; `mem-git-sync` commits and pushes after writes and on a timer.
There is no HTTP backup/restore endpoint and no Salt backup (retired
2026-12-25). Restore by cloning the mirror into `MEM_WIKI_DIR`.

## MCP bridge / index refresher

- `/usr/local/bin/mem-mcp` — Blood stdio MCP bridge (DSH, OpenCode, Gemini, pi).
- `/usr/local/bin/mem-index` — Blood refresher for the `mem-index` block in
  `~/AGENTS.md` (user timer every 10 minutes).

## Gotchas

- Blood native builds need Clang 16+; on this host it is at `~/clang-local`
  (set `LD_LIBRARY_PATH` for the compiler, not needed at runtime).
- Blood 0.0.22 is pre-alpha; never enable Blood TLS — keep the service on
  loopback behind vaultctl.
- The Go/Python implementations were removed from the working tree (2026-12-25);
  they remain in git history if rollback is ever needed.
