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

- **Markdown files are the source of truth.** Each page is `<slug>.md` with a
  small frontmatter header (title, tags, created, updated, updated_by).
- **Facts are appended, never buried.** `POST /v1/memory/nodes` or
  `/v1/memory/extract` writes a `- <fact> — <source>, <date>` line under the
  page's `## Facts` section. Duplicate bodies update the page instead of piling up.
- **No review gate.** There is no proposed inbox: writes are active at once.
- **Nothing is erased.** Deleting a page moves it to `trash/`.
- **Search is a live scan.** Every request lists the page files and matches
  substrings case-insensitively, so Thai and other unspaced languages work and
  hand edits are visible immediately — there is no index to rebuild or rescan.
- **Single backup path.** The wiki directory is a git repo mirrored to a
  private GitLab project; `mem-git-sync` commits and pushes after writes and on
  a timer. No separate encrypted backup runs for it.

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
GitLab mirror is the only backup path.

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

Run it through vaultctl:

```sh
vaultctl exec MEM_API_TOKEN --env MEM_API_TOKEN -- /usr/local/bin/mem-mcp
```

The `~/AGENTS.md` index block is refreshed by `mem-index`
(`/usr/local/bin/mem-index`) using the `<!-- mem-index:start -->` …
`<!-- mem-index:end -->` markers.

## CLI

```sh
mem server                        # start the HTTP server (default)
mem list [-json]                  # list pages
mem show PAGE                     # show a page (raw markdown)
mem search QUERY [-limit N] [-json]
mem add PAGE TEXT [-source S]     # append a fact line
mem organize                      # dedupe, trash rotation, log the run
mem help
```

The CLI reads/writes the wiki directory directly — no server needed. Output is
plain text; `-json` gives machine-readable output for `list` and `search`.
There is no web UI or TUI.

## Configuration

```ini
MEM_WIKI_DIR=/home/admin/mem-wiki   # where the pages live
MEM_LISTEN_ADDR=127.0.0.1:3200      # loopback by default
MEM_API_TOKEN=...                   # Bearer token for agents (read + write)
MEM_STEWARD_TOKEN=...               # accepted as an equivalent token
MEM_TRASH_DAYS=30                   # organizer trash retention
```

## Build

Requires Blood 0.0.22+ and Clang 16+ for native builds.

```sh
export PATH="$HOME/.blood/bin:$HOME/clang-local/bin:$PATH"
export LD_LIBRARY_PATH="$HOME/clang-local/usr/lib/aarch64-linux-gnu:$HOME/clang-local/usr/lib"
blood test                                             # workspace: 21 tests
(cd mem && blood build --release)                      # -> mem/mem
(cd mem-mcp && blood build --release)                  # -> mem-mcp/mem_mcp
(cd mem-index && blood build --release)                # -> mem-index/mem_index
```

## Setup (fresh clone)

```sh
./deploy/setup.sh --wiki-dir ~/mem-wiki --git-remote git@gitlab-mem:ktypez/mem-wiki.git
./deploy/pilot.sh
```

`deploy/setup.sh` installs the binaries, prepares the wiki directory (git-backed
when `--git-remote` is given), stores the API token in `vaultctl` (or falls back
to the env file when the vault is unavailable), writes `/etc/mem/mem.env`, and
installs the system/user systemd units. `deploy/pilot.sh` runs a throwaway
end-to-end smoke test (CLI, HTTP auth, MCP bridge). See [docs/SETUP.md](docs/SETUP.md)
and [docs/PILOT.md](docs/PILOT.md).

## History

v1 stored nodes and relationships in PostgreSQL with a steward review inbox and
optional pgvector semantic search. v2 switched to markdown pages + a SQLite FTS5
index. v3 (this version) reimplements the service in Blood with a live scan
instead of the FTS index, and relies on the GitLab mirror as its single backup.
