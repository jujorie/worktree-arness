# Plugins Folder

Plugins installed on this machine, one git clone per plugin, plus one `.<name>.state` file each. Everything here is git-ignored except this README.

A plugin is a git repo that brings its own skills, agents and tools (for example a CLI with its own dependencies) without adding them to arness. Its skills and agents are linked into `skills/` and `agents/`, which are private by default, so they are never committed.

## How it is used

Always through the `plugin-manage` skill. Each change is two steps: a plan that writes nothing, then `apply` with the commit the plan showed. `apply` is kept out of the permission allowlists on purpose, so the agent's own prompt asks you before anything runs.

| Need | Plan | Then |
|---|---|---|
| Install | `plugin-manage add [--ref <tag>] <url|name>` (a name of `PLUGINS.md`, see below): source and commit, description, requirements, provided commands, skills, agents, permission rules, install and uninstall commands | `apply add --commit <full sha> --adopted <0|1> --ref <ref> [--skills ...] [--agents ...] [--replace ...] <url>` (commit and adopted from the plan's `CONFIRM_ADD`, URL and ref from its `SOURCE`, also after `add <name>`; selection: see *Choosing skills and agents*): clones into `plugins/<name>`, links the selected skills and agents, records the state, renders the Claude Code rules, runs `install` |
| Update | `plugin-manage update <name>`: the same, plus the rules that are new | `apply update --commit <sha> --adopted <0|1> --ref <ref> [--skills ...] [--agents ...] [--replace ...] <name>` (from `CONFIRM_UPDATE`) |
| Remove | `plugin-manage remove <name>` | `apply remove <name>`: runs `uninstall`, removes the links, puts back what the plugin replaced, removes the clone, the state and its rules |
| List | `plugin-manage list` | State `OK`, `BROKEN_LINK`, `MODIFIED`, `INSTALL_FAILED` or `UNMANAGED` |
| Restore links | `./setup.sh --provider <p>` | Relinks the installed plugins and renders their rules |

**Official plugins.** `PLUGINS.md` at the arness root lists them: public repos with CI, a protected `main` and version tags. `plugin-manage catalog` prints them (`OFFICIAL <name> <url> <ref> <description>`), and `add <name>` plans one by name, with the URL and tag of its row (`--ref` overrides the tag); `apply add` then takes the URL and ref the plan's `SOURCE` showed, never the name. The plugin's manifest must carry that name (`CATALOG_MISMATCH` otherwise). Being official skips no check: the plan and the confirmation are the same as for any URL.

## Choosing skills and agents

You do not have to install every skill and agent of a plugin: the plugin-manage skill asks which ones, and `apply` takes the answer as `--skills a,b` and `--agents c` (`-` for none). The plan marks each one:

| Plan line | Meaning | Selected by default |
|---|---|---|
| `SKILL <n>` / `AGENT <n>` | Free, or already this plugin's | yes |
| `NEW_SKILL <n>` / `NEW_AGENT <n>` | Update: new in this version | yes |
| `SKIPPED_SKILL <n>` / `SKIPPED_AGENT <n>` | Update: left out at install or at the last update | no |
| `CONFLICT <path> <what>` | The name is taken by something that is not this plugin's | no |

`SELECT skills <a,b|->` and `SELECT agents <a,b|->` print the default, which `apply` takes when `--skills` or `--agents` is not given. A selected name that is taken needs its path in `--replace` (`--replace skills/my-init,agents/my-reviewer.md`), or `apply` stops with `NAME_CONFLICT` and writes nothing. Replacing never deletes anything:

| What takes the name | Replacing it | When the plugin is removed, or stops linking it |
|---|---|---|
| `tracked`: a skill or agent of arness itself | refused (`NOT_REPLACEABLE`) | |
| `local`: a private skill, a file, a link elsewhere | moves it to `plugins/.replaced/<plugin>/` (`BACKUP_EXISTS` when that path is taken) | moved back, unless the path is taken again |
| `plugin:<other>`: another installed plugin's link | takes it out of that plugin's selection (its state lists it in `skipped.skills`) | given back to that plugin |
| `dangling`: a broken link | removes it | nothing to put back |

The plan of `remove`, and of an `update` that no longer links a replacing skill or agent, lists what goes back as `RESTORE <path> <what>` (an update lists the rest as `RESTORE_IF_UNSELECTED`: put back if you leave the replacing one out), and `apply` prints `RESTORED <path>`. Another plugin gets back only an item its installed version still declares. Nothing is put back over a path that is taken again: `apply` prints `RESTORE_SKIPPED <path> taken <backup>`; an update keeps it recorded and tries again on the next update or remove, while a remove leaves the backup where shown.

The state keeps the choice (`skills=` and `agents=` are the selection, `skipped.skills=` and `skipped.agents=` the rest, `replaced=` what was replaced), so `update`, `sync`, `list` and the rendered rules follow it: a skill left out gets no link and no `Skill(<n>)` rule, an update keeps it out (`SKIPPED_SKILL`) and offers only what is new (`NEW_SKILL`). `list` counts skills and agents as linked/selected. A skill that needs another one of its plugin breaks when that one is left out: the plugin's README says which go together.

A plugin installed at a tag (`--ref v1.2.0`) updates to the newest stable version tag (`[v]MAJOR.MINOR.PATCH`; a pre-release only with an explicit `--ref`); one installed at a branch follows that branch.

## What is trusted

`apply` writes `plugins/.<name>.state` from the manifest it has just validated: commit, ref, version, the selected skills and agents and the ones left out, what was replaced, uninstall command and permission rules. Rendering the settings, `sync`, `list` and `remove` read only that file, never the clone as it is now. So editing the clone or running `git pull` in it grants nothing: `list` reports it as `MODIFIED`, and `update` refuses it until it is removed or the change is undone.

## Plugin format

A repo with this layout; only `arness-plugin.conf` is required.

```
my-plugin/
├── arness-plugin.conf
├── README.md
├── skills/<prefix>-<name>/SKILL.md    same rules as arness skills (CODESTYLE.md)
├── agents/<prefix>-<name>.md          frontmatter name: <prefix>-<name>
└── ...                                 its own code, tests and CI
```

`arness-plugin.conf` is one `KEY=value` per line, like `.env`; `#` starts a comment. Unknown keys and repeated single keys are errors, and so is a `KEY=value` line that ends in CRLF. Commit the file with LF line endings. `plugin-manage` checks a plugin out without turning LF into CRLF, whatever `core.autocrlf` and `core.eol` say; Git for Windows turns it by default. Only `eol` attributes in the plugin's own `.gitattributes` still apply, so do not give `arness-plugin.conf` an `eol=crlf`.

```
name=my-plugin
version=0.1.0
prefix=my-
arness=1
description=What the plugin does, one line
skills=my-init my-check
agents=my-reviewer
requires=uv
provides=my-tool
install=uv tool install --force .
uninstall=uv tool uninstall my-plugin
allow.claude=Bash(my-tool *)
allow.opencode=my-tool *
```

| Key | Required | Value |
|---|---|---|
| `name` | yes | Lowercase slug; the folder in `plugins/` |
| `version` | yes | `MAJOR.MINOR.PATCH` |
| `prefix` | yes | Slug ending in `-`; every skill and agent name starts with it, so plugins do not collide |
| `arness` | yes | Plugin contract version, `1` |
| `description` | yes | One line, at most 200 characters |
| `skills` | no | Space-separated names; each has `skills/<n>/SKILL.md` with `name: <n>` |
| `agents` | no | Space-separated names; each has `agents/<n>.md` with `name: <n>` |
| `requires` | no | System commands that must be installed; checked, never installed |
| `provides` | no | Commands the plugin's `install` puts on the `PATH`. On a first install none of them may exist yet, unless adopted (`adopt`); after `install` all of them must |
| `adopt` | no, repeatable | `<command> <path under $HOME>`: where the plugin's `install` puts a command it provides, e.g. `adopt=my-tool .local/share/uv/tools/my-plugin/bin/my-tool`. The path ends in `/<command>` and has a folder named like the plugin (`name`), as uv tool's `<tool dir>/<plugin>/bin/<command>`. A command already on the `PATH` whose link chain goes through that path is the plugin's own, installed by it from another arness or by hand: it is adopted instead of refused. See *Shared commands* |
| `install` / `uninstall` | no | Command run in the plugin folder after add or update / before remove. No time limit |
| `hook.<event>` | no, one per event | Command arness runs in the plugin folder on `<event>`, with the event's arguments appended. See *Hooks* |
| `allow.claude` | no, repeatable | Claude Code rule, rendered into `.claude/settings.json` together with `Skill(<n>)` for each skill. That file is generated: every `apply` renders it again from `providers/claude/settings.json` and the plugin rules, so a line added there by hand is lost (the plan lists it as `DROPPED_SETTING`). Your own rules go in `.claude/settings.local.json` |
| `allow.opencode` | no, repeatable | OpenCode bash rule; printed for you to add to `opencode.json`, which setup never edits |

### Hooks

A hook lets a plugin clean up after itself when arness does something, without arness knowing the plugin. The value is a relative path to an executable file of the plugin (no `..`, no link on the way), then literal arguments (letters, digits and `._/=:@+,-`; no quotes, `$`, `;`, `|` or wildcards): `check` refuses anything else.

| Event | Run by | Arguments appended | A failure |
|---|---|---|---|
| `worktree-remove` | `worktree-clean`, before it removes a worktree | `<repo>/<name>` | keeps the worktree (`hook-failed`) |

```
hook.worktree-remove=skills/my-run/scripts/my-run.sh worktree-remove
```

`plugin-manage.sh run-hook <event> <args>` runs the hook of every installed plugin, from its state, and prints each line the hook prints as `HOOK <name> <line>`; a hook that exits non-zero gives `HOOK_FAILED <name> <code>` and `run-hook` exits 15 after running the rest. The hook of a `MODIFIED` clone is never run (`HOOK_FAILED <name> modified`), nor one whose file is gone (`missing`). A hook prints only what is worth reporting, nothing when it did nothing, and runs with `ARNESS_ROOT` set. The plan shows each hook as `HOOK <event> <command>`.

### Permission rules

A rule is `Bash(<command> [args])` (OpenCode: `<command> [args]`) for a `<command>` listed in `provides`: the plugin's own CLI, which runs the plugin's code anyway. Arguments are literal (no quotes, `$`, `;`, `&`, `|` or wildcards), except a final ` *`: `Bash(my-tool *)`, `Bash(my-tool check *)`.

System commands from `requires` get no rules: `Bash(uv --version)` or `Bash(rm -rf x)` is `BAD_RULE`. The agent asks before running them, as it does for any command.

A command that runs arbitrary code from its arguments is also refused in `provides`: shells, `env`, `sudo`, `xargs`, `git`, `find`, `ssh`, `curl`, `docker`, package managers (`uv`, `npm`, `pip`, `cargo`, `go`...) and interpreters, versioned names included (`python3.12`, `node20`, `gawk`). See `RUNNERS` and `RUNNER_RE` in the script. Other tools (`Read(...)`, `Write(...)`, `WebFetch(...)`) are not accepted at all. Any violation is `BAD_RULE`. The example manifest above is checked by the tests (`plugin-manage.bats`), so it always passes `check`.

### Shared commands

A command such as `uv tool install` puts is installed once per machine, not per arness. When every command in `provides` is already installed at its `adopt` path, `add` adopts them: the plan shows `ADOPT <command> <path>` and `INSTALL_SKIPPED`, `apply` does not run `install`, and the state records `adopted=1`. The plan's confirmation line ends with that decision (`1` adopted, `0` not) and `apply` takes it back as `--adopted`: if the command appeared or went away since the plan, `apply` stops with `ADOPTION_CHANGED` and writes nothing, so what runs is what was shown. Then `remove` does not run `uninstall` (`UNINSTALL_SKIPPED`), so the other arness keeps its command, and `update` does not run `install` while the command is there; once it is gone, `update` installs it and this arness owns it from then on. A plugin this arness installed itself keeps running `install` on every update.

A command is adopted only when its `adopt` path is one of the paths on its link chain, from the one `command -v` finds to the file, not just a link to the same file: commands that share one binary (mise shims) do not match each other. Adopting only some of the provided commands is refused (`BAD_MANIFEST adopt: <a> is adopted but <b> is not installed`): `install` would run over the shared ones and a later `remove` would uninstall them. An empty `$HOME`, or `$HOME` set to `/`, adopts nothing.

Only paths are compared, nothing of the plugin runs before you confirm. A command at any other path is still refused, so `adopt` cannot claim a system command or one under `$HOME` that another tool installed, unless that tool's install folder is named like the plugin: a plugin called `gh` could adopt a `gh` installed in `.../gh/bin/gh`. That is why the plan's `ADOPT` line shows the adopted path, its folders resolved: check that it is where this plugin installs its command before you confirm.

## Providers

| Provider | Skills | Agents | Rules |
|---|---|---|---|
| Claude Code | yes, through `.claude/skills` | yes, through `.claude/agents` | rendered from the state |
| Codex | yes, through `.agents/skills` | no | none |
| OpenCode | yes, through `.agents/skills` | no (it does not read `.claude/agents`) | manual in `opencode.json`: `MANUAL opencode bash <rule>` and `MANUAL opencode skill <name>` lines |

OpenCode's `skills/*/scripts/*.sh` rule runs every script of a plugin skill without asking; the plan lists them as `OPENCODE_AUTO_ALLOW`. The same rule would let OpenCode run `plugin-manage.sh apply` without asking: `providers/opencode/opencode.json` adds an `"ask"` rule for it after that one (the last matching rule wins). An `opencode.json` created before that rule is never updated by setup, so `./setup.sh --provider opencode` warns and every plan prints `OPENCODE_UNGATED` until you add it.

## Rules

- Install, update and remove plugins only with `plugin-manage`, never by hand: it validates the plugin, shows everything it will grant and run, and keeps links, state and rules in sync.
- Do not edit the clones or the state files here; make changes in the plugin's own repo and update.
- A plugin's `install` command runs code from that repo on your machine. Install plugins you trust, from `https://`, `ssh://` or `git@` URLs (plain `http://` is refused), pinned to a tag. A plugin you are writing can be installed from its local repo with a `file://` URL (for example one made with `repo-create --local` in `source/`). Pass the branch as `--ref`, and run `update` after each commit you want to try.
