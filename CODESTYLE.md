# Code style

Naming and conventions used across the repo. When in doubt, copy the nearest existing file.

## Shell scripts

- `#!/usr/bin/env bash` and `set -euo pipefail`. Bash only: no `sh`, and no Perl or Python in scripts.
- Portable to **bash 3.2 (macOS) and Linux/WSL**: no `mapfile`, `readlink -f`, `sed -i`, associative arrays, `${var,,}`, or GNU-only flags. Use the plain POSIX form of `sed`, `find`, `cp`, `sort`.
- shellcheck clean. A `# shellcheck disable=...` needs a reason on the same line.
- Quote every expansion. Use `[ ]` for tests, `[[ ]]` only for pattern or regex matching. Under `set -e`, write `if cmd; then ...` instead of `cmd && other` when the left side may fail.
- Wrap logic in `main()`, and run it only when executed, so tests can source the file:
  ```bash
  if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main "$@"
  fi
  ```

### Names

| What | Convention | Example |
|---|---|---|
| Script file | `kebab-case.sh`, named like its skill | `worktree-create.sh` |
| Function | `snake_case`, verb first | `resolve_base`, `check_dest` |
| Local variable | `lowercase`, declared with `local` | `local repo="$1"` |
| Constant, global, exported variable | `UPPER_SNAKE_CASE` | `EXIT_USAGE`, `NO_FETCH`, `ARNESS_ROOT` |
| Exit code | named constant `EXIT_<NAME>`, never a bare number | `exit "$EXIT_NO_SOURCE"` |
| Status word (stdout) | `UPPER_SNAKE_CASE`, first word of the line | `CREATED`, `NOT_MERGED` |

### Script contract

- **Header comment** at the top: purpose, `Usage:`, every stdout status with its meaning, and the exit codes. `-h` prints it.
- **stdout is machine readable**: one status word first, then arguments. Anything for humans, warnings and errors go to **stderr** (`error: ...`, `warning: ...`).
- Scripts do the deterministic work. A `SKILL.md` only decides what to ask and what to run next from the status.
- Never prompt from a script. Ask through a status (`CHOOSE_SOURCE`, `CONFIRM_BRANCH`) and let the skill ask.
- Be safe by default: validate every name or path that comes from outside, never write outside the folder the script owns, never overwrite or delete without an explicit option, and say what was skipped.
- Network is explicit and bounded: set `GIT_TERMINAL_PROMPT=0`, fetch only what is needed, and offer `--no-fetch`.

### Pitfalls

Each of these has broken a script here that looked fine.

| Pitfall | Do instead |
|---|---|
| `cmd \| head -n N` or `cmd \| grep -q x` under `pipefail`: both stop reading early, so once the output exceeds the pipe buffer (64 KB), `cmd` dies with SIGPIPE (exit 141). As an `if` condition, the pipeline is then false even though `grep` found the line. Small test data hides it. | `cmd \| awk 'NR <= N'` (awk reads all its input). For a check, capture the output and use a here-string: `out="$(cmd)"`, then `grep -q x <<<"$out"`. Test with big data too. |
| A function that prints a status and exits, called as `x="$(f)"`: the status stays in `x` and the `exit` only leaves the subshell. | `x="$(f)" \|\| rc=$?`, then print `$x` and `exit "$rc"`. |
| `v="…$([ "$a" = b ] && echo y)…"`: when the test is false the assignment returns 1 and `set -e` stops the script. | Compute the piece with an `if` before the assignment. |
| A `case … esac` inside `$(…)`: bash 3.2 cannot parse it (`bash -n` does not notice). | Move the `case` into a function and call it. |
| `"$name»"` or any non-ASCII character right after a variable: its bytes are taken as part of the name. | `"${name}»"`. |
| `jq --args a b 'filter' file`: the positional arguments come after the filter, so `a` becomes the filter. | `--argjson ids "$(printf '%s\n' "$@" \| jq -R . \| jq -s .)"`. |
| `IFS=$'\t' read -r a b c` on a row with an empty field: a tab is IFS white space, like a space, so consecutive tabs count as one separator and leading or trailing ones are dropped. The empty field disappears and the next ones shift left (`$'x\t\ty'` gives `b=y`, `c=`). Data with no empty field hides it. | Never write an empty field in a tab-separated row that `read` parses: write a placeholder such as `-`. Or parse it with `awk -F'\t'`, which keeps empty fields. |
| `awk -v re='\('`: `-v` processes the backslashes away. | `RE='\(' awk '$0 ~ ENVIRON["RE"]'`. |
| Alternation with backslash-pipe in a basic `sed` regex: BSD `sed` does not support it. | `sed -E` (extended regex), where alternation is a plain pipe inside a group. |
| `sed 's/[áé]/x/'`: in the C locale a multibyte class matches single bytes. | One literal substitution per character (`s/á/a/g; s/é/e/g`). |
| `cmd > f.tmp && mv f.tmp f`: when `cmd` fails, `f.tmp` is left behind. | `trap 'rm -f "$tmp"' EXIT`, or remove it in the failure branch. |
| Judging a bats run by `bats … \| tail -n N`: a `not ok` above the last lines goes unseen and the run looks green. | `bats … \| grep -c '^not ok'` (must be 0), or read the exit code. |
| Comparing a path built in the shell with one git prints, in Git Bash on Windows: git gives `C:/Users/...` with the casing on disk, the shell gives `/c/Users/...` with the casing it was typed with, so the same folder does not match. | Convert with `cygpath -m` before comparing: it fixes the drive form, not the casing, so a path typed with other casing still does not match. Treat no match as not found, and act (remove, write) only after an exact match, on git's path or on the one that matched it. |
| Parsing a date with BSD `date -j -f` (macOS) when the format has fewer fields than a full time, such as `%Y-%m-%dT%H:%MZ`: the missing fields (here the seconds) are filled from the current time, so the same input gives a different epoch on every call. A check like "ends within an hour" then passes or fails depending on the second it runs. | Give every field: parse `"${t%Z}:00"` with `%Y-%m-%dT%H:%M:%S`. GNU `date -d` (the Linux fallback) sets missing fields to 0. |
| `# shellcheck source=<path>` with a relative path: shellcheck resolves it from the directory it is **run from**, not from the script. Run from another folder (CI, the repo root, a list of scripts), it reports SC1091 `Not following` and stops checking the sourced file, while a run from the script's own folder passes. | `# shellcheck source=SCRIPTDIR/<path>`: `SCRIPTDIR` is the folder of the script being checked, so the result does not depend on where shellcheck runs. |
| A range in a shell pattern, a `case` or a glob in `[[ $x == … ]]`, such as `*[!a-z0-9]*` to refuse anything but lowercase: before bash 5.0 (macOS `/bin/bash` is 3.2) with a UTF-8 locale such as `en_US.UTF-8`, the range follows the locale's collation. `[a-z]` then also matches `A` to `Y` and accented letters (`é`), and `[0-9a-f]` matches `A` to `E`, so `UPPER` passes a lowercase check. Under `C` or `C.UTF-8` it works, which hides it. Digits alone (`[0-9]`) are safe. | List the characters one by one: `*[!abcdefghijklmnopqrstuvwxyz0123456789]*`. Test it with `LC_ALL=en_US.UTF-8 /bin/bash <script>`. `tests/repo.bats` refuses a letter range in a negated bracket of a shared script. A regex in `[[ =~ ]]` or `grep` is not affected. |
| `$(tail -c 1 "$f")` to see whether a file ends in a newline: command substitution drops a NUL byte, so a file that ends in a NUL looks like it ends in a newline. | Count the newline instead, for a non-empty file: `[ -s "$f" ] && [ "$(tail -c 1 "$f" \| wc -l \| tr -d ' ')" -eq 0 ]` means no final newline (an empty file has none and needs none). |
| Reading an input twice when it may be a pipe (`<(cmd)`, `/dev/stdin`, `-`): after `cat "$f"`, a second `tail "$f"` reads an empty pipe. `[ -s "$f" ]` is no help either: on Linux it is false for a pipe even before any read (its size is 0), on macOS it changes once the pipe is read. | Copy it once to a temp file (`cat "$f" > "$tmp"`) and read or test the copy. |
| A file name that starts with `-` passed to `cat`, `tail`, `wc` or `grep`: the tool takes it as an option (`cat -dash` fails). | Prefix a relative name with `./`, keeping a lone `-` if it means stdin: `case "$f" in -) ;; -*) f="./$f" ;; esac`. Or put `--` before the names (`cat -- "$f"`), which BSD and GNU tools accept. |
| Deleting a dir that may hold junctions, in Git Bash on Windows (npm makes one in `node_modules` per workspace package, and Git Bash sees it as a symlink): `rm -rf <junction>/`, with a trailing slash, empties its target. Git for Windows 2.54+ leaves junctions when it deletes a dir: `git worktree remove` keeps them and the dirs above them, and still exits 0. | `rm -rf "$dir"` with no trailing slash: it deletes a junction, not what it points to. After git removes a dir, check that it is gone. In a test, make a junction with `cmd //c mklink //J "$(cygpath -w <link>)" "$(cygpath -w <target>)"`: `ln -s` may copy the dir, and `mklink /D` needs a privilege. |

## Skills

- Folder `skills/<name>/`, `<name>` in `kebab-case`, `<noun>-<verb>` (`repo-clone`, `worktree-create`). It must equal `name` in `SKILL.md`.
- Layout: `SKILL.md`, `scripts/` (everything the skill runs) and `tests/` (bats).
- `SKILL.md` frontmatter: `name`, `description` (what it does and **when to use it**, one sentence or two) and, if it has a script, `allowed-tools` with that script's exact command.
- Write `description` as a folded block, `description: >-` and then lines indented by two spaces: any text, `: ` included, stays valid YAML. A one-line value with `: ` inside is invalid YAML: a strict parser rejects it, and a provider that cannot parse the frontmatter may load the skill with no fields (Claude Code's docs say so). `./scripts/test.sh` checks every shared skill with the [Agent Skills](https://agentskills.io/specification) validator.
- Body: what it does, `## Procedure` (a table of status → action) and `## Rules` (what the agent must never do).
- Use the same words for the same thing: **worktree**, **source**, **base branch**, **slug** (`<repo>/<name>`).

### Continuous improvement

A skill that opts in improves with use: when it learns something, it updates itself, in the moment, before going on with the task. It opts in with a `## Findings` section in its `SKILL.md` (see *Index* below).

A skill meant to work outside this repo does not point here: its `## Findings` carries the triggers, the admission test, its own destinations and the rules below. Nothing it needs should live outside its folder.

**Triggers.**
- The user corrects the skill's result or states a preference about it.
- A failure of its own costs a retry (script, tool, environment).
- A review comment, or a confirmed finding, that the skill should have caught.

**Admission.** Before saving anything, ask: *would this change what the skill does on another task (another ticket, worktree or repo)?* If not, it is context of this incident. It goes in the PR body or in `.memory/`, not in the skill.

**Destination.** The first row that fits:

| The finding is… | Change in the skill |
|---|---|
| checkable deterministically (a grep, a git or gh query) | a check in its `scripts/`, with a bats test that reproduces the case (fails before the fix, passes after) |
| a gap in the procedure (a missing status, question or stop) | that step or status-table row of the `SKILL.md` |
| a pattern or trap with no step yet | an entry in `references/findings.md` and a line in the `## Findings` index |
| knowledge about the environment or the domain the skill already keeps in a reference (an app map, setup, troubleshooting) | that reference file, plus a line in the index if it is new |
| already covered | only add the origin to the existing entry; do not duplicate it |

An entry moves up into a step of the `SKILL.md` when it is seen to be general, not because it has repeated.

**Index.** `## Findings` in the `SKILL.md` says to follow this section, and lists one line per entry: `- <when it applies>: [<title>](references/findings.md#<anchor>)`. The agent always reads the index, which is cheap, and opens an entry only when it applies to the task. Each entry in `references/findings.md` is a `### <title>` heading followed by what happens, what to do and its origin.

**Rules.**
- Edit only inside the skill's own folder. `AGENTS.md`, `CODESTYLE.md`, `CONTRIBUTING.md` and the configuration only change by proposing it to the user.
- Only add or strengthen. Removing or loosening an entry (for example, one that gives false positives) is proposed to the user.
- Every entry cites its origin: `PR #<n>`, or `session <YYYY-MM-DD>` when there is no PR. Write down the pattern only: no ticket IDs or people's names in the rule (they may appear as an example).
- A private skill is edited directly. In a shared skill, the change stays in the working tree and the user is asked whether to open a branch and PR.
- When the task ends, say what the skill learned and where it was saved.

## Tests (bats)

- One file per script: `skills/<name>/tests/<script>.bats`. Repo-wide checks live in `tests/`.
- Test names are lowercase sentences that state the behavior: `@test "remove skips DIRTY without --force"`.
- Each test builds its own world in `mktemp -d` (`ARNESS_ROOT`, throwaway git repos) and removes it in `teardown`. No real network, no real remotes, no writes outside the temp dir.
- Cover the failure paths and the unsafe inputs, not only the happy path.
- On macOS, also run them with the system bash 3.2, which `#!/usr/bin/env bash` skips when a newer bash is installed: `PATH=/bin:/usr/bin:$PATH ./scripts/test.sh`.
- In bash 3.2 a failing `[[ ]]` or `(( ))` that is not the last command of a test does not stop it, and neither does a bare `! cmd` or a list of checks joined with `&&` in any bash, so the test passes: end the line with `|| false` (`[[ "$output" == *x* ]] || false`, `! grep -q x f || false`, `[ "$status" -eq 4 ] && [ "$output" = x ] || false`), or use `run` and check `$status`. The rule, checked by `tests/repo.bats`: a line that starts with `[`, `[[`, `((` or `!` is an assertion and must end with `|| false` (or a `|| { …; false; }` block; `return N` / `exit N` with N > 0 also count), with only checks (`[`, `[[`, `((`, `!`) joined by `||` before it and no `;` outside quotes and checks, except a lone `[ ]` with no `&&` or `;`, alone or with each `||` followed by `[ ]`, `skip`, `return`, `continue` or `exit`; write control flow as `if`.
- `run` turns errexit off for the command it runs (`set +eET`, bats 1.x). A function of a sourced script called as `run my_func` therefore never stops at a failing command under the script's `set -e`, and a test of a fix that only matters under `set -e` (an `|| true` that keeps a failure from ending the script) passes with or without the fix. Test such a case through the whole script (`run "$S" <command>`), or call the function in a new bash that sources the script with its own options: `run bash -c 'source "$1"; my_func' _ "$S"`.
- Helper functions are `snake_case` and go at the top of the file, or in `tests/helpers.bash` when shared.

## Docs and examples

- English, short, with tables for mappings. Every top-level folder has a `README.md` that says what goes there and how it is used.
- Examples use generic names: `my-repo`, `PROJ-123`, `feat/PROJ-123`. Never real company, customer or internal project names, personal paths or secrets.
- Code identifiers and commands go in backticks; paths are relative to the repo root.

## Commits and branches

See [CONTRIBUTING.md](CONTRIBUTING.md).
