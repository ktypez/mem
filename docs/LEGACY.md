# Legacy Go implementation

The v2 Go service remains in the repository root (`*.go`, `go.mod`, `go.sum`)
and builds with `go build`. It is kept as a reference and rollback path; the
running system uses the Blood implementation under `blood/`.

## Differences from the Blood service

| Area | Go v2 | Blood v3 |
|---|---|---|
| Search | SQLite FTS5 (trigram) + LIKE fallback, 5-minute rescan | live case-insensitive substring scan, no index |
| Web UI | MCKY UI V6 page, Basic auth | none |
| TUI / CLI | full CLI (`list`, `show`, `search`, `add`, `backup`, `restore`, …) | `server` and `organize` only |
| Backup | HTTP `/v1/memory/backup` + `restore`, tar.gz | none (GitLab mirror only) |
| Auth | Bearer + Basic UI auth, `MEM_ALLOW_UNAUTHENTICATED` | Bearer only, `/health` open |
| Index compat | FTS index files `.mem-index.db*` | ignored; files may still exist |

The Go binary can coexist: build it as `/usr/local/bin/mem-go` and point a
separate `MEM_LISTEN_ADDR` at it if you need the UI or FTS.

## Rollback

1. Build the Go binary: `cd /home/admin/projects/mem && go build -o mem-go .`
2. `sudo install -m 0755 mem-go /usr/local/bin/mem-go`
3. Point `memory.service` `ExecStart` at `/usr/local/bin/mem-go server` and
   `mem-organize.service` at `/usr/local/bin/mem-go organize`.
4. `sudo systemctl daemon-reload && sudo systemctl restart memory.service`

The data format (markdown pages) is identical, so no migration is needed. The
FTS index rebuilds from the files on startup.
