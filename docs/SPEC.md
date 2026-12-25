# mem — Specification (v3, Blood implementation)

Status: implemented and deployed on the lab host as of 2026-12-25.
Source of truth: `mem/wiki.blood`, `mem/search.blood`, `mem/server.blood`,
`mem/organize.blood`. Repository is Blood-only (Go/Python implementations removed
2026-12-25, kept in git history).

## 1. Model

A wiki-style memory service for AI agents.

- **Markdown pages on disk are the source of truth.** One page = one file
  `<slug>.md` in `MEM_WIKI_DIR` (default `~/mem-wiki`). A slug may be a folder
  path (`services/mem-service`), so pages can be grouped by kind.
- **Links and backlinks.** `related: [slug, …]` in the front matter plus ordinary
  markdown links in the body define references; `mem links PAGE` and
  `GET /v1/wiki/links?slug=` return both directions.
- **No search index.** Search is a live case-insensitive substring scan over the
  page files on every request; there is no SQLite/FTS database and no rescan
  timer. Hand edits are visible immediately.
- **Open writes.** Any authenticated client may read and write. There is no
  review inbox; the writer label is stored as provenance only.
- **Append semantics.** New knowledge is appended as fact lines; nothing is
  silently overwritten.
- **Nothing is erased.** Page deletion moves the file into `<wiki>/trash/`.
- **Backup: git first.** The wiki directory is a git repo mirrored to a private
  GitLab project by `mem-git-sync` (commit + push after writes and on a timer).
  `mem backup --file ARCHIVE.tar.gz` and `mem restore --file ARCHIVE --into DIR`
  are an optional CLI fallback (gzipped tar of the wiki, no `.git` or derived
  files); there is no HTTP backup/restore endpoint and no Salt backup.

## 2. Page format

```markdown
---
title: Truck
tags: [memory, migrated]
created: 2026-11-14T13:28:54+07:00
updated: 2026-11-14T13:35:10+07:00
updated_by: opencode
---

Free-form markdown body.

## Facts
- battery at 64% — opencode, 2026-11-14
```

- Frontmatter keys: `title`, `tags`, `created`, `updated`, `updated_by`
  (timestamps RFC 3339). Malformed headers do not break a page: the file stem
  becomes the title and the whole content becomes the body.
- Fact lines: `- <body> — <source>, <YYYY-MM-DD>` under `## Facts` (heading
  created on demand). A fact whose body already appears on the page is a no-op
  (the page is touched, not duplicated).
- Slugs: Unicode word characters plus `-` and space are kept (via
  `regex.ucd.is_word`, so Thai survives), separators collapse to `-`, max 80
  chars, collisions get `-2`, `-3`, …
- `trash/` files are named `<slug>.<timestamp>.md`.

## 3. Search

- `search_wiki(query, limit)` lists every page, lowercases title/body, and keeps
  pages whose title or body contains the lowercased query (or whose tags contain
  it), then ranks title matches above body matches, then by updated_at.
- `excerpt()` builds a display window centred on the first match.
- Short queries work the same way (no minimum length).
- Limits: `search` clamps 1..200 (default 10), `context` clamps 1..50 (default 5),
  `brief` default 8.

## 4. HTTP API

Binding: `MEM_LISTEN_ADDR` (default `127.0.0.1:3200`). `/health` is always open.
Everything else requires a Bearer token (`MEM_API_TOKEN`;
`MEM_STEWARD_TOKEN` accepted as an equivalent), compared in constant time.

### Wiki API
| Method & path | Behaviour |
|---|---|
| `GET /v1/wiki/pages` | list pages (frontmatter + 160-char body preview) |
| `GET /v1/wiki/links?slug=X` | outgoing links and backlinks for a page |
| `POST /v1/wiki/pages` | create/upsert `{title?, slug?, body, tags}`; no slug → slug from title (case-insensitive title match reuses the existing page) |
| `GET /v1/wiki/pages/{slug}` | full page |
| `PUT /v1/wiki/pages/{slug}` | replace body / title / tags |
| `DELETE /v1/wiki/pages/{slug}` | move to `trash/` |
| `POST /v1/wiki/reindex` | accepted for compatibility; no index to rebuild |

### Compatibility API (kept for existing clients)
| Method & path | Behaviour |
|---|---|
| `GET /v1/memory/nodes` | pages listed node-shaped |
| `POST /v1/memory/nodes` | `{body, topic?, subject?, source?/bot_id?}` → append a fact to the topic page (fallbacks: subject, `Inbox`) |
| `GET/DELETE /v1/memory/nodes/{id}` | page read / trash (id = slug) |
| `POST /v1/memory/nodes/{id}/promote` or `/reject` | accepted, answers `noop` |
| `GET /v1/memory/edges` | always empty |
| `GET/POST /v1/memory/search` | `{query, limit}` → node-shaped hits (`semantic: false`) |
| `GET/POST /v1/memory/context` | joined excerpts `[Title] …` |
| `POST /v1/memory/extract` | append a fact |
| `GET /v1/memory/stats` | `{pages, nodes (=pages), edges: 0, layers: {}, status: {active: n}}` |
| `GET /v1/memory/brief` | recently updated pages with previews |
| `GET /v1/memory/inbox` | always empty |

Aliases: `/api/nodes`, `/api/nodes/…`, `/api/brief`, `/api/inbox`.

`format=text` is supported on `brief`, `search`, `stats` and
`/v1/wiki/pages/{slug}`.

### Web UI
Not implemented.

## 5. CLI

```
mem server                        # HTTP service (default bind 127.0.0.1:3200)
mem list [--folder F] [--tag T] [-json]   # pages (title, slug, date, tags)
mem orphans                        # pages no other page links to
mem stale [--days N]               # pages not updated in N days (default 30)
mem show PAGE                     # raw markdown page
mem search QUERY [-limit N] [-json]
mem add PAGE TEXT [-source S]     # append a fact line (default source: cli)
mem links PAGE [-json]            # outgoing links and backlinks for a page
mem toc [--file PATH] [--check]   # regenerate the README.md table of contents
mem backup --file ARCHIVE.tar.gz  # optional tar.gz snapshot (git is default)
mem restore --file ARCHIVE.tar.gz --into EMPTY_DIR   # extract it
mem organize                      # housekeeping (see §6)
mem help
```

The CLI reads/writes `MEM_WIKI_DIR` directly and needs no server. `show` looks
up by slug, then by title. `search` joins all positional words into one query
and defaults to limit 10. Output is plain text; `-json` is available on `list`
and `search`. `toc` rewrites the managed
`<!-- mem-toc:start --> … <!-- mem-toc:end -->` block in `README.md` (grouped
by folder, sorted by slug, one link and summary per page, `README` skipped);
`--check` exits 1 when the block is stale. `mem-git-sync` runs it before each
commit. `links` shows the page's markdown links plus its `related` frontmatter
entries and the pages that link back. There is no TUI, web UI, HTTP
backup/restore, reindex or legacy import.

## 6. Organizer

`mem organize` (systemd timer `mem-organize.timer`, daily 03:30 local,
`Persistent=true`):

1. within a page, drop exact duplicate fact lines (auto)
2. count facts whose normalized body appears on more than one page — reported
   in the summary only (a script must not decide which page a fact belongs to)
3. hard-delete `trash/` files older than `MEM_TRASH_DAYS` (default 30)
4. append a run summary to the `mem-organizer` page

## 7. Configuration

| Variable | Default | Meaning |
|---|---|---|
| `MEM_WIKI_DIR` | `~/mem-wiki` | page directory |
| `MEM_LISTEN_ADDR` | `127.0.0.1:3200` | bind address |
| `MEM_API_TOKEN` | — | Bearer token for agents (read + write) |
| `MEM_STEWARD_TOKEN` | — | accepted as an equivalent token (legacy) |
| `MEM_TRASH_DAYS` | `30` | organizer trash retention |
| `MEM_SERVICE_URL` | `http://127.0.0.1:3200` | service URL used by the MCP bridge and index refresher |
| `MEM_SOURCE` | detected | provenance label sent as `X-Mem-Source` |
| `MEM_GIT_SYNC` | `1` | set `0` to stop the MCP bridge triggering git sync |

Deployment on the lab host: Blood binaries are installed to
`/usr/local/bin/mem`, `/usr/local/bin/mem-mcp`, `/usr/local/bin/mem-index`;
systemd `memory.service` runs `ExecStart=/usr/local/bin/mem server` with env
`/etc/mem/mem.env`. There is no LAN listener: the old plaintext
`mem-lan.socket` forward was removed (2026-12-25). Use an encrypted tunnel or a
TLS reverse proxy if another host must reach the service.

## 8. Clients

- **mem-mcp** (`/usr/local/bin/mem-mcp`, Blood) — stdio MCP server fronting the
  REST API; configured in DSH (`dsh-mem-mcp` bundle), OpenCode, Gemini/
  Antigravity and pi. Tools: `memory_brief`, `memory_search`, `memory_page`,
  `memory_add`, `memory_extract`, `memory_context`, `memory_stats`.
- **mem-index** (`/usr/local/bin/mem-index`, Blood) — refreshes the
  `<!-- mem-index -->` block in `~/AGENTS.md` every 10 minutes.
- Any agent with filesystem access can also read/append the `.md` files
  directly; there is no rescan timer because there is no index.

## 9. Guarantees and limits

Guarantees
- Writes are atomic (`Fs.write_atomic`), serialized across processes with an
  advisory lock beside the wiki directory.
- Deletes are reversible within the retention window.

Limits (accepted trade-offs)
- Fact dedupe is substring-based: a short fact that is a substring of another
  line on the same page is suppressed.
- Search scans all page files per request: fine for the current ~100-page wiki,
  O(pages × body size) for large wikis.
- No per-identity permissions: one token = full read/write (provenance only).
- Single host, single wiki namespace; all agents share one wiki.
- No web UI, TUI, backup/restore endpoints or CLI search/list in the Blood
  service.
- The Blood toolchain is pre-alpha (0.0.22): crypto/TLS are unaudited, so the
  service stays on loopback, gets its token via `vaultctl exec` (or the env file
  on hosts without vaultctl), and never uses Blood TLS.

## 10. Legacy / rollback

- The Go v2 implementation was removed from the working tree (2026-12-25). It
  is still available in git history (commit 90feb49 and earlier) if the FTS5
  index, web UI, TUI or full CLI are ever needed again.
