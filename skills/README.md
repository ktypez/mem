# Agent skills

This repository ships a portable `mem-service-ops` skill in the [Agent Skills format](https://agentskills.io/specification). The instructions are tool-neutral and work with compatible agent runtimes; the MCP bridge in `mem-mcp/` is optional.

## Install

Copy `skills/devops/mem-service-ops/SKILL.md` into the runtime's skill directory:

- Codex / OpenCode: `~/.agents/skills/mem-service-ops/`
- Claude Code: `~/.claude/skills/mem-service-ops/`
- Hermes: `$HERMES_HOME/skills/devops/mem-service-ops/`

Start a new agent session if its skill list was already loaded.

## Contents

- `skills/devops/mem-service-ops/SKILL.md` — service operations workflow and safety rules.

## Use with another agent

- Agent Skills compatibility loads instructions; it does not install/configure/authenticate mem.
- Use direct REST or a native integration when available. Use MCP only if the runtime supports or requires MCP.
- The Blood MCP bridge (`mem-mcp/`) reads `MEM_SERVICE_URL`, `MEM_SOURCE`, and `MEM_API_TOKEN` from its process environment (falling back to `~/.hermes/.env` / `/etc/mem/mem.env`).
- `MEM_SOURCE` is an asserted identity, not authentication. Shared API-token auth does not independently verify the identity header.
