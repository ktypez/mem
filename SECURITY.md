# Security and deployment notes

## Historical note (credentials)
Earlier commits in this repository's public git history contain a default
PostgreSQL credential from v1. Rewriting history does not undo that exposure.
As of v2 the service no longer uses PostgreSQL at all (the legacy `mem`
database was dumped and dropped on 2026-11-14), so nothing in this deployment
depends on that credential — but do not reuse it anywhere.

## Runtime (Blood service)

The service is `mem/` compiled to `/usr/local/bin/mem` (Blood 0.0.22,
pre-alpha). Blood's cryptography and TLS are **unaudited**; this service never
uses Blood TLS and must stay on loopback. Tokens are compared with
`std.crypto.ct_eq` (constant time); that is the only crypto primitive used.

## Required environment
Configure `/etc/mem/mem.env` as root with mode `0600`:

```sh
sudo install -d -m 0750 /etc/mem
sudo install -m 0600 /dev/null /etc/mem/mem.env
sudoedit /etc/mem/mem.env
```

```ini
MEM_WIKI_DIR=/home/admin/mem-wiki
MEM_LISTEN_ADDR=127.0.0.1:3200
MEM_API_TOKEN=REPLACE_WITH_A_LONG_RANDOM_SECRET
```

`MEM_STEWARD_TOKEN` is still accepted as an equivalent API token for older
deployments, but there is a single access level: any valid token can read and
write. There is no per-identity permission model — provenance (`X-Mem-Source`,
`bot_id`) is recorded but not enforced.

Generate secrets with `openssl rand -hex 32`.

## Exposure
The service defaults to loopback-only. Plain HTTP exposes tokens on the
network. There is no LAN listener in the repo or on the host: the old
`mem-lan.socket` plaintext forward was removed on 2026-12-25. To reach the
service from another machine, put it behind an encrypted tunnel or a TLS
reverse proxy; do not expose port 3200 directly. The local MCP bridge uses
loopback.

Unlike the Go v2 service, the Blood service has no Basic-auth web UI and no
`MEM_ALLOW_UNAUTHENTICATED` opt-out: when no token is configured every route
except `/health` answers 401.

## Destructive operations
- There is no bulk-delete endpoint. Page deletion moves the file to `trash/`.
- The organizer hard-deletes trash only after `MEM_TRASH_DAYS` (default 30).
- There is no HTTP restore endpoint; restoring means using the GitLab mirror.

## Backup
The **only** backup path for `~/mem-wiki` is its git mirror
(`git@gitlab-mem:ktypez/mem-wiki.git`). `mem-git-sync` commits and pushes after
writes (triggered by the MCP bridge) and on a timer. The encrypted Salt backup
that used to copy the wiki to `~/my-backup-repo` was removed on 2026-12-25: its
binary, config, keys, cache, backup repo, systemd units and GitHub repository
are all gone. Nothing Salt-related remains. To restore, clone the mirror and
point `MEM_WIKI_DIR` at the checkout.

## Runtime changes

```sh
sudo systemctl daemon-reload
sudo systemctl restart memory.service
curl http://127.0.0.1:3200/health
```

## Remaining work
- Per-agent tokens (one identity per token) with read-only levels; today every
  token holder has full read/write.
- Rate limiting and request-level audit logging at the reverse proxy.
- Re-evaluate Blood's crypto/TLS when the language leaves pre-alpha.
