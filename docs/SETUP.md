# Setup

Install the Blood `mem` service on a fresh machine from a clone of this repo.

## Prerequisites

- Blood 0.0.22+ (`~/.blood/bin` on PATH) and Clang 16+ for native builds.
  Blood's TLS/crypto are unaudited — the service is loopback-only and never
  uses Blood TLS.
- `git`, `curl`; optional `vaultctl` for secret injection. No vaultctl is
  required: without it the token goes into the env file (mode 0600), and
  `openssl` is optional too (`/dev/urandom` is the fallback).
- sudo for installing binaries and system units. Without systemd, use
  `--no-systemd` and run `mem server` yourself (see "Without systemd").

## 1. Build

```sh
export PATH="$HOME/.blood/bin:$HOME/clang-local/bin:$PATH"
export LD_LIBRARY_PATH="$HOME/clang-local/usr/lib/aarch64-linux-gnu:$HOME/clang-local/usr/lib"
blood test
(cd mem && blood build --release)
(cd mem-mcp && blood build --release)
(cd mem-index && blood build --release)
```

## 2. Run setup

```sh
./deploy/setup.sh --wiki-dir ~/mem-wiki --git-remote git@gitlab-mem:ktypez/mem-wiki.git
```

`deploy/setup.sh`:

1. installs `mem`, `mem-mcp`, `mem-index`, `mem-git-sync`, `mem-health` into
   `/usr/local/bin` (override with `--prefix`).
2. creates the wiki directory (`--wiki-dir`); with `--git-remote` it initializes
   the git repo, fetches the remote and checks out `main`, and installs the
   union-merge `.gitattributes` and derived-file `.gitignore`.
3. configures the API token:
   - **with vaultctl** (initialized): the token lives in the vault entry
     `MEM_API_TOKEN` (created with `openssl rand -hex 32` if missing), and the
     service starts through
     `vaultctl exec MEM_API_TOKEN --env MEM_API_TOKEN -- mem server` so the
     value never lands in a unit or env file. `mem-index` is started the same
     way; the units order after `vaultctl.service`.
   - **without vaultctl** (not installed, not initialized, or `--no-vaultctl`):
     setup generates a 64-hex token and writes it into the env file
     (`MEM_API_TOKEN=...`, mode 0600, owned by the service user). The units run
     `mem server` / `mem-index` directly and load the env file themselves. No
     `vaultctl` reference appears anywhere in the units.
   - `--token-file FILE` supplies your own token; it takes precedence over an
     existing vault entry. Never point a test at a host whose vault holds the
     real token unless you pass `--no-vaultctl`.
4. writes `/etc/mem/mem.env` with `MEM_WIKI_DIR`, `MEM_LISTEN_ADDR=127.0.0.1:3200`
   and `MEM_TRASH_DAYS=30`. In vaultctl mode that is all it holds; in
   no-vaultctl mode it also holds `MEM_API_TOKEN` (mode 0600, owned by the
   service user).
5. installs system units `memory.service`, `mem-organize.{service,timer}`,
   `mem-health.{service,timer}` and user units `mem-git-sync.{service,timer}`,
   `mem-agents-index.{service,timer}`; enables timers and starts the service.
6. checks `http://127.0.0.1:3200/health` and prints the wiki/env/prefix paths.

Useful flags: `--prefix DIR`, `--env-file FILE`, `--user USER`, `--no-systemd`,
`--no-vaultctl`, `--dry-run`.

## 3. Pilot

```sh
./deploy/pilot.sh
```

Runs a safe end-to-end smoke test on a throwaway wiki and port (3299): CLI
`add/list/show/search/-json`, server `/health`, auth rejection without a token,
authenticated search/page read/append, and the MCP bridge
(`initialize`, `tools/list`, `tools/call`). The live wiki and service are not
touched. `--keep` keeps the temp dir for inspection.

## 4. Configure agent runtimes

Point each MCP-capable runtime at the bridge. With vaultctl:

```json
{
  "command": "/path/to/vaultctl",
  "args": ["exec", "MEM_API_TOKEN", "--env", "MEM_API_TOKEN", "--", "/usr/local/bin/mem-mcp"],
  "env": { "MEM_SOURCE": "dsh" }
}
```

Without vaultctl the bridge reads the token from `/etc/mem/mem.env` (see
"Agents without vaultctl" below):

```json
{
  "command": "/usr/local/bin/mem-mcp",
  "env": { "MEM_SOURCE": "dsh" }
}
```

`mem-mcp` reads `MEM_SERVICE_URL` (default `http://127.0.0.1:3200`) and
`MEM_API_TOKEN` from the environment, falling back to `~/.hermes/.env` and
`/etc/mem/mem.env`. It triggers `systemctl --user start --no-block
mem-git-sync.service` once on the first tool call and after a successful
`memory_add`/`memory_extract` (`MEM_GIT_SYNC=0` disables).

## 5. Day-2 operations

```sh
mem list | mem show PAGE | mem search QUERY | mem add PAGE TEXT
mem organize
systemctl status memory.service
systemctl --user list-timers 'mem-*'
```

Backup is the GitLab mirror: `mem-git-sync.timer` commits and pushes the wiki
every 2 minutes, and the MCP bridge triggers it after writes. There is no
encrypted backup path and no HTTP backup/restore endpoint. For a portable
snapshot outside git, `mem backup --file ARCHIVE.tar.gz` writes a tar.gz of the
wiki; `mem restore --file ARCHIVE.tar.gz --into EMPTY_DIR` extracts it and you
point `MEM_WIKI_DIR` there.

Restore drill:

```sh
git clone <wiki remote> /tmp/wiki-restore
MEM_WIKI_DIR=/tmp/wiki-restore mem list | tail -1
```

## Without systemd

`./deploy/setup.sh --no-systemd` installs the binaries and writes the env file
but installs no units. Run the server yourself:

```sh
set -a; . /etc/mem/mem.env; set +a
mem server
```

or with a process supervisor of your choice (the service is a plain
long-running process; `/health` is the readiness check). `mem-git-sync` and
`mem-health` are plain scripts in the install prefix, so they can be scheduled
with cron or any supervisor:

```cron
*/2 * * * * MEM_WIKI_DIR=$HOME/mem-wiki /usr/local/bin/mem-git-sync
*/2 * * * * /usr/local/bin/mem-health
```

## Agents without vaultctl

`mem-mcp` and `mem-index` read the token from `MEM_API_TOKEN` in the process
environment, then `~/.hermes/.env`, then `/etc/mem/mem.env`. On a no-vaultctl
host the env file holds the token, so MCP configs can start the bridge directly
with no wrapper:

```json
{
  "command": "/usr/local/bin/mem-mcp",
  "env": { "MEM_SOURCE": "dsh" }
}
```

(`mem-mcp` falls back to `/etc/mem/mem.env` when the file is readable by the
user; if it is not, pass the token in the runtime's environment via
`EnvironmentFile` in its service unit or an env file the runtime loads.)

## Uninstall

```sh
sudo systemctl disable --now memory.service mem-organize.timer mem-health.timer
sudo rm -f /etc/systemd/system/memory.service /etc/systemd/system/mem-organize.{service,timer} \
           /etc/systemd/system/mem-health.{service,timer}
systemctl --user disable --now mem-git-sync.timer mem-agents-index.timer
sudo rm -f /usr/local/bin/mem /usr/local/bin/mem-mcp /usr/local/bin/mem-index \
           /usr/local/bin/mem-git-sync /usr/local/bin/mem-health
```

The wiki directory is left in place; it is a normal git repo.
