# arness

Shared agent configuration (skills, agents, instructions) for Claude Code, Codex and OpenCode.

## Setup

Works on macOS and Linux/WSL. On WSL, keep the repo in the Linux filesystem (`~/src/...`), not under `/mnt/c`.
On Windows, run it from Git Bash: the links are directory junctions (no Developer Mode or admin needed) and the rendered paths are `C:/...`, so native Windows tools understand them.

```bash
./setup.sh --provider claude          # required; or codex, opencode
./setup.sh --provider claude,codex    # comma list
./setup.sh --provider all             # every provider
./setup.sh --provider auto            # only providers whose CLI is installed
./setup.sh --help
```

Setup is idempotent: run it again after pulling or moving the repo. It never overwrites real files; it warns and skips.

Generated files (git-ignored, do not edit): `.claude/settings.json`, `.claude/skills`, `.claude/agents`, `.agents/skills`, `CLAUDE.md`.
Edit the sources instead: `skills/`, `agents/`, `AGENTS.md`, `providers/*/`.
Personal Claude settings go in `.claude/settings.local.json`.

## Memory

Agent memory is personal, so `.memory/` is git-ignored: it lives inside the repo folder but is never committed or shared.
Claude Code writes there automatically (`autoMemoryDirectory` in `providers/claude/settings.json`). Codex and OpenCode have no equivalent that can be redirected here.
To share or migrate memory, copy the folder by hand (`cp -R .memory /path/to/other/clone/`).

## Layout

| Path | Purpose |
|---|---|
| `skills/`, `agents/`, `AGENTS.md` | Shared content, single source of truth |
| `providers/` | One folder per provider (`claude`, `codex`, `opencode`) with its settings and `setup.sh`; see `providers/README.md` |
| `skills/<name>/` | A skill: `SKILL.md`, its `scripts/` (all scripts the skill needs) and `tests/` (bats) |
| `source/` | Repo clones, origin of the worktrees (git-ignored; see `source/README.md`) |
| `worktrees/` | One worktree per task, `worktrees/<repo>/<name>` (git-ignored; see `worktrees/README.md`) |
| `config/` | Local files copied into each new worktree, plus an optional `install.sh` (git-ignored; see `config/README.md`) |
| `plugins/` | Plugins installed on this machine: git repos that bring their own skills, agents and tools, linked into `skills/` and `agents/` (git-ignored; see `plugins/README.md`) |
| `scripts/lib.sh` | Helpers (`link`, `copy_once`, `render`) sourced by setup scripts |
| `tmp/` | Not in the repo (git-ignored), created by the scripts when needed: logs such as the `install.sh` output of `worktree-config` |
| `.env` | Local settings shared by skills, `KEY=value` per line (git-ignored). Scripts read it without sourcing it; a variable set in the terminal wins |

Settings templates use `{{$ARNESS_ROOT}}`, replaced with the absolute repo path at setup time.

## Skills

| Skill | Purpose |
|---|---|
| `repo-clone` | Clone a repo URL into `source/`; asks before overwriting or offers a copy under another name |
| `repo-create` | Create a new GitHub repo with `gh` (private by default, with a README) and clone it into `source/`; `--local` makes a local-only repo instead (no GitHub) and `--publish` later creates its GitHub repo and pushes it; shows the plan and asks before creating |
| `worktree-create` | Create a worktree in `worktrees/<repo>/<name>` from a repo in `source/`; confirms the base branch; `--detach` checks out an existing branch as it is (e.g. a release); fails with `NO_SOURCE` / `NO_NAME` |
| `worktree-config` | Copy `config/<repo>/` into an existing worktree and run its `install.sh` there; `worktree-create` runs it automatically |
| `worktree-clean` | List worktrees with merged status and remove the ones you pick (`all` = merged only) |
| `learnings-save` | Review the conversation for what was learned and save each item where it belongs (memory, `CODESTYLE.md`, a skill, a README); use before clearing the context |
| `plugin-manage` | Add, update, remove and list plugins in `plugins/`, by URL or by name from the official ones in `PLUGINS.md`; shows each plugin's permission rules and install command and asks before running them; lets you pick which of its skills and agents to install, and whether to replace one with the same name |
| `secret-check` | Check a text or files for secrets (keys, tokens, passwords, PINs, credentials in URLs), the phrases of a local denylist (`config/.secret-check/denylist.txt`) and, with `--ipv4`, IP addresses before publishing them; reports the rule and line, never the secret |

Rules for new skills: scripts go in `skills/<name>/scripts/`, tests in `skills/<name>/tests/`, and `name` in `SKILL.md` must equal the folder name.

## Tests (only needed if you change the scripts)

Not required to use the repo. If you modify `setup.sh`, `scripts/`, any `providers/*/setup.sh` or a skill's scripts, install the tools and run the suite:

```bash
brew install bats-core shellcheck uv         # macOS
sudo apt install bats shellcheck             # Ubuntu / WSL, then uv: https://docs.astral.sh/uv/getting-started/installation/
./scripts/test.sh
```

`uvx` (part of uv) is required: `scripts/test.sh` fails with `missing: uvx` without it. The suite runs the
[Agent Skills](https://agentskills.io/specification) reference validator, at the version `tests/repo.bats`
pins (`uvx --from skills-ref==0.1.1 agentskills validate <skill>`), on every shared skill, so each
`SKILL.md` frontmatter is valid YAML with a valid `name` and `description` for any provider.

CI runs the same suite on Ubuntu and macOS (`.github/workflows/test.yml`). Git Bash on Windows is best effort: CI does not run there, and in Git Bash `./scripts/test.sh` still fails the symlink tests (Windows symlinks) and some tests in `tests/` and `plugin-manage`, as on `main`.
Scripts must stay portable: bash 3.2 (macOS default) compatible, no GNU-only flags (`sed -i`, `readlink -f`, `mapfile`...). The tests check this.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the workflow, branch and commit names, and [CODESTYLE.md](CODESTYLE.md) for the code conventions. `main` is protected: changes go through a pull request.

## License

[MIT](LICENSE)
