# mem

`mem` is a self-hosted **wiki-style memory service** for AI agents. Pages are
markdown files on disk (`MEM_WIKI_DIR`, default `~/mem-wiki`); every agent can
read and write: a fact is appended to the page for its topic immediately, with
the writer recorded as provenance.

The service and its tools are written in **[Blood](https://blood-lang.org)**, a
memory-safe systems language with typed effects and no garbage collector. The
legacy Go implementation is kept at the repository root for reference and
rollback (see `docs/LEGACY.md`).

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
blood/mem/        Blood service: wiki.blood, search.blood, server.blood, organize.blood
blood/mem-mcp/    Blood stdio MCP bridge (main.blood)
blood/mem-index/  Blood refresher for the ~/AGENTS.md mem-index block
scripts/          legacy Python helpers (mem-mcp.py, mem-agents-index.py)
*.go              legacy Go implementation (reference / rollback)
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

`blood/mem-mcp` is the stdio MCP server for MCP-capable runtimes (DSH, OpenCode,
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

Run it through vaultctl like the old bridge:

```sh
vaultctl exec MEM_API_TOKEN --env MEM_API_TOKEN -- /usr/local/bin/mem-mcp
```

The `~/AGENTS.md` index block is refreshed by `blood/mem-index`
(`/usr/local/bin/mem-index`), same output format and `<!-- mem-index:start -->`
… `<!-- mem-index:end -->` markers as the old Python script.

## CLI

```sh
mem server       # start the HTTP server
mem organize     # dedupe fact lines, rotate trash, log the run
```

The Go-only commands (`list`, `show`, `search`, `add`, `tui`, `backup`,
`restore`, `reindex`, `import-legacy`) are not part of the Blood service; use
the HTTP API or the legacy Go binary for those.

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
cd blood/mem && blood test && blood build --release   # -> ./mem
cd ../mem-mcp && blood build --release                # -> ./mem_mcp
cd ../mem-index && blood build --release              # -> ./mem_index
```

Deploy on the lab host:

```sh
sudo install -m 0755 blood/mem/mem /usr/local/bin/mem
sudo install -m 0755 blood/mem-mcp/mem_mcp /usr/local/bin/mem-mcp
sudo install -m 0755 blood/mem-index/mem_index /usr/local/bin/mem-index
sudo cp memory.service mem-organize.service mem-organize.timer /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl restart memory.service
```

## History

v1 stored nodes and relationships in PostgreSQL with a steward review inbox and
optional pgvector semantic search. v2 switched to markdown pages + a SQLite FTS5
index. v3 (this version) reimplements the service in Blood with a live scan
instead of the FTS index, and relies on the GitLab mirror as its single backup.
