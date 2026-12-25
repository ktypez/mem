# mem

`mem` is a self-hosted **wiki-style memory service** for AI agents. Pages are
markdown files on disk (`MEM_WIKI_DIR`, default `~/mem-wiki`); every agent can
read and write: a fact is appended to the page for its topic immediately, with
the writer recorded as provenance.

The service and its tools are written in **[Blood](https://blood-lang.org)**, a
memory-safe systems language with typed effects and no garbage collector. The
repository is Blood-only: the earlier Go and Python implementations were removed
in 2026-12-25 (history keeps them).

## Design

- **Markdown files are the source of truth.** Each page is `<slug>.md` (a slug
  may be a folder path, e.g. `services/mem-service`) with a small frontmatter
  header (title, tags, created, updated, updated_by, optional related).
- **Facts are appended, never buried.** `POST /v1/memory/nodes` or
  `/v1/memory/extract` writes a `- <fact> — <source>, <date>` line under the
  page's `## Facts` section. Duplicate bodies update the page instead of piling up.
- **No review gate.** There is no proposed inbox: writes are active at once.
- **Nothing is erased.** Deleting a page moves it to `trash/`.
- **Search is a live scan.** Every request lists the page files and matches
  substrings case-insensitively, so Thai and other unspaced languages work and
  hand edits are visible immediately — there is no index to rebuild or rescan.
- **Backup: git first.** The wiki directory is a git repo mirrored to a private
  GitLab project; `mem-git-sync` commits and pushes after writes and on a
  timer. An optional `mem backup --file ARCHIVE.tar.gz` takes a portable tar.gz
  snapshot (and `mem restore --file … --into EMPTY_DIR` extracts it); it is a
  fallback, not a second scheduled backup.

## Layout

```
workspace.blood   Blood workspace: members mem, mem-mcp, mem-index
mem/              service: wiki.blood, search.blood, server.blood, organize.blood
mem-mcp/          stdio MCP bridge (main.blood)
mem-index/        refresher for the ~/AGENTS.md mem-index block
docs/SPEC.md      behaviour spec
```

## API

Binding: `MEM_LISTEN_ADDR` (default `127.0.0.1:3200`). `/health` is open;
everything else requires `Authorization: Bearer $MEM_API_TOKEN`
(`MEM_STEWARD_TOKEN` is accepted as an equivalent token).

Wiki API:

- `GET  /v1/wiki/pages` — list pages (frontmatter + 160-char body preview)
- `POST /v1/wiki/pages` — create/upsert `{title, slug?, body, tags}`
- `GET|PUT|DELETE /v1/wiki/pages/{slug}` — read, replace, trash
- `POST /v1/wiki/reindex` — accepted for compatibility (no index to rebuild)

Compatibility API (existing clients keep working):

- `GET|POST /v1/memory/nodes` — list pages as nodes / append a fact
- `GET|DELETE /v1/memory/nodes/{id}` — page read / trash
- `POST /v1/memory/nodes/{id}/promote|reject` — answers `noop`
- `GET /v1/memory/edges`, `GET /v1/memory/inbox` — always empty
- `GET|POST /v1/memory/search`, `/v1/memory/context` — substring search
- `POST /v1/memory/extract` — append a fact
- `GET /v1/memory/stats`, `/v1/memory/brief`

Aliases: `/api/nodes`, `/api/nodes/…`, `/api/brief`, `/api/inbox`.

Add `format=text` to `brief`, `search`, `stats` and `/v1/wiki/pages/{slug}` for a
token-cheap plain-text shape: `brief` and `search` print one compact line per
page/hit under a header line (`mem index: N of M pages`, `mem search: N hit(s)`),
`stats` prints a single summary line, and a page renders as markdown. JSON stays
the default, so existing clients are unaffected.

There are **no** `/v1/memory/backup` or `/v1/memory/restore` endpoints: the
GitLab mirror is the default backup path. The CLI's optional
`mem backup --file` / `mem restore` work on the filesystem instead.

## MCP bridge

`mem-mcp` is the stdio MCP server for MCP-capable runtimes (DSH, OpenCode,
Gemini/Antigravity, pi-bolt). It speaks JSON-RPC 2.0 on stdin/stdout and exposes
seven tools: `memory_brief`, `memory_search`, `memory_page`, `memory_add`,
`memory_extract`, `memory_context`, `memory_stats`.

- Token: `MEM_API_TOKEN` / `HERMES_MEMORY_SERVICE_TOKEN`, then `~/.hermes/.env`
  or `/etc/mem/mem.env`.
- Service URL: `MEM_SERVICE_URL` (default `http://127.0.0.1:3200`).
- Provenance: `MEM_SOURCE` or the parent process chain (`dsh`, `opencode`,
  `antigravity`, `pi`, …).
- Git sync: `systemctl --user start --no-block mem-git-sync.service` once on the
  first tool call and after a successful `memory_add` / `memory_extract`
  (`MEM_GIT_SYNC=0` opts out).

Run it through vaultctl when one is present, otherwise start it directly:

```sh
vaultctl exec MEM_API_TOKEN --env MEM_API_TOKEN -- /usr/local/bin/mem-mcp
/usr/local/bin/mem-mcp          # no vaultctl: token comes from the env file
```

The `~/AGENTS.md` index block is refreshed by `mem-index`
(`/usr/local/bin/mem-index`) using the `<!-- mem-index:start -->` …
`<!-- mem-index:end -->` markers. If the file or markers are missing it appends
a new block; a failed fetch leaves the file untouched.

## CLI

```sh
mem server                        # start the HTTP server (default)
mem list [--folder F] [--tag T] [-json]   # list pages, optionally filtered
mem orphans                        # pages no other page links to
mem stale [--days N]               # pages not updated in N days (default 30)
mem show PAGE                     # show a page (raw markdown)
mem search QUERY [-limit N] [-json]
mem add PAGE TEXT [-source S]     # append a fact line
mem links PAGE [-json]            # outgoing links and backlinks for a page
mem toc [--file PATH] [--check]   # regenerate the README.md table of contents
mem organize                      # dedupe, trash rotation, log the run
mem help
```

The CLI reads/writes the wiki directory directly — no server needed. Output is
plain text; `-json` gives machine-readable output for `list`, `search` and
`links`. `links` reads the page's markdown links plus its `related` frontmatter
list and returns both the outgoing links and the pages that point back.

There is no web UI or TUI.

## Configuration

```ini
MEM_WIKI_DIR=/home/admin/mem-wiki   # where the pages live
MEM_LISTEN_ADDR=127.0.0.1:3200      # loopback by default
MEM_API_TOKEN=...                   # Bearer token for agents (read + write)
MEM_STEWARD_TOKEN=...               # accepted as an equivalent token
MEM_TRASH_DAYS=30                   # organizer trash retention
```

`MEM_API_TOKEN` is required for anything except `/health`. With `vaultctl`
installed the token lives in the vault and the service unit injects it with
`vaultctl exec`, so it never appears in a file. Without `vaultctl` (or with
`--no-vaultctl`) `deploy/setup.sh` writes the token to the env file
(mode 0600); `mem-mcp` and `mem-index` read that file when the variable is not
already in their environment.

## Build

Requires Blood 0.0.22+ and Clang 16+ for native builds.

```sh
export PATH="$HOME/.blood/bin:$HOME/clang-local/bin:$PATH"
export LD_LIBRARY_PATH="$HOME/clang-local/usr/lib/aarch64-linux-gnu:$HOME/clang-local/usr/lib"
blood test                                             # workspace: 26 tests
(cd mem && blood build --release)                      # -> mem/mem
(cd mem-mcp && blood build --release)                  # -> mem-mcp/mem_mcp
(cd mem-index && blood build --release)                # -> mem-index/mem_index
```

## Setup (fresh clone)

```sh
./deploy/setup.sh --wiki-dir ~/mem-wiki --git-remote git@gitlab-mem:ktypez/mem-wiki.git
./deploy/pilot.sh
```

`deploy/setup.sh` installs the binaries and helper scripts, prepares the wiki
directory (git-backed when `--git-remote` is given), configures the API token,
writes `/etc/mem/mem.env`, installs the system/user systemd units and checks
`/health`. It picks the token mode by itself:

| | vaultctl available | no vaultctl (`--no-vaultctl`) |
|---|---|---|
| token | vault entry `MEM_API_TOKEN` | env file (mode 0600) |
| service | `vaultctl exec … -- mem server` | `mem server` + `EnvironmentFile` |
| units | order after `vaultctl.service` | no vaultctl reference |

Other flags: `--prefix DIR`, `--env-file FILE`, `--token-file FILE`,
`--user USER`, `--no-systemd`, `--dry-run`.

`deploy/pilot.sh` runs a throwaway end-to-end smoke test (CLI, HTTP auth, MCP
bridge) without touching the live wiki or service. See [docs/SETUP.md](docs/SETUP.md)
and [docs/PILOT.md](docs/PILOT.md).

## History

v1 stored nodes and relationships in PostgreSQL with a steward review inbox and
optional pgvector semantic search. v2 switched to markdown pages + a SQLite FTS5
index. v3 (this version) reimplements the service in Blood with a live scan
instead of the FTS index, and relies on the GitLab mirror as its single backup.
