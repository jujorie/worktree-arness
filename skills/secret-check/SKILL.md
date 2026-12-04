---
name: secret-check
description: >-
  Check a text or files for secrets (private keys, tokens, API keys, passwords, PINs, credentials
  in URLs) and, optionally, IPv4 addresses before they leave this machine: a commit, a PR body or
  comment, a ticket comment, a message to another agent. Reports the rule and line, never the
  secret. Use whenever text is about to be published or shared and may hold a secret, or when the
  user asks to check for secrets, e.g. "revisa que no haya secretos", "check this for tokens",
  "¿se cuela alguna clave?". Fails with SECRET.
allowed-tools: Bash(skills/secret-check/scripts/secret-check.sh *)
---

# secret-check

> Use this skill to check text before it is published. It never prints a secret, and it is a safety net, not a guarantee.

Scans stdin, or the files given, line by line with a fixed set of rules (as bytes, even when they are not UTF-8, and with the same result in every locale), and prints the rule and the line number of each finding. All the work is done by `scripts/secret-check.sh` (in this skill's folder). It reads nothing else and writes nothing.

| Rule | Finds |
|---|---|
| `private-key` | `-----BEGIN … PRIVATE KEY-----`, also PGP `PRIVATE KEY BLOCK` |
| `aws-key` | AWS access key ids (`AKIA…`, `ASIA…`) |
| `github-token` | `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_` tokens and `github_pat_` |
| `slack-token` | `xoxb-`, `xoxp-` and the other `xox?-` tokens, and app tokens `xapp-` |
| `google-api-key` | `AIza…` keys |
| `llm-api-key` | `sk-…`, `sk-ant-…`, `sk-proj-…` keys |
| `jwt` | JSON web tokens (`eyJ….eyJ….…`) |
| `bearer-token` | `Bearer <token>` |
| `url-credentials` | `scheme://user:password@host`, also with no user (`redis://:password@host`) |
| `assignment` | A key word, an operator and a value of 4 or more characters, with or without quotes (also escaped, `\"`). Operators: `:`, `=`, `?=`, `+=`, and `:=`/`=>` only before a quoted value (`token := lexer.Next()` is code). The words: `password`, `passwd`, `passphrase`, `secret`, `token`, `api_key`/`apikey`, `access_key`, also glued to a prefix (`DB_PASSWORD`, `PGPASSWORD`, `clientSecret`, `authToken`); `pin` and `pass`, only as a word or after `_`/`-` (`SIM_PIN`, `DB_PASS`), so `spin` and `bypass` stay clean; `pwd`, except for a path (`PWD=/home/me`). Any suffix is allowed (`SECRET_KEY_BASE`, `DB_PASSWORD_PROD`, `API_TOKEN_DEV`), except one that names metadata: `_type`, `_count`, `_limit`, `_name`, `_ref`, `_header`, `_policy`, `_url`, `_file`, `_path`, `_expiry`, `_ttl`, `_timeout`, `_length`, `_size`, `_prefix`, `_format`, `_mode`, `_scope`, `_endpoint`, `_enabled`, `_required`, `_rotation`, `_version`, `_kind`, `_label`, `_field`, `_param`, `_algorithm`, `_hint`, `_min`, `_max`, `_env`, `_location`, `_provider`, `_source` (the full list is `ASSIGNMENT_SKIP_KEY` in the script). Not a secret: a value that starts with `<` or `$` (a placeholder or a variable: `<token>`, `$API_KEY`, `${DB_PASSWORD}`), or one that is only `true`, `false`, `null`, `none`, `yes`, `required`, `optional`, `enabled`, `disabled`, `redacted`, `hidden`, `masked`, `changeme`, `xxxx`, `****` or `....` |
| `ipv4` | IPv4 addresses, also at the end of a sentence, only with `--ipv4` (for text that people outside this network read). A version with four parts (`1.2.3.4`) looks the same and is flagged; one with five (`1.2.3.4.5`) is not |

## Procedure

1. Check the exact text that will be published, from the repo root. Write it to a file with the file-writing tool, pass that file, and publish that same file (`gh pr create --body-file <file>`, a comment file):
   ```bash
   skills/secret-check/scripts/secret-check.sh [--ipv4] <file>...        # also <(cmd); -- before a name that starts with -
   ```
   Always use a file for text you did not write yourself (a comment, a quoted message, a log).
   - **Heredoc:** only for your own short text. Give it a delimiter that cannot appear in the text, check first that no line of the text is that delimiter, and quote the delimiter so the shell expands nothing (`<<'SECRET_CHECK_END_7f3a'`). A line equal to the delimiter would end the heredoc early, and what follows would run as commands.
   - **Never double quotes:** never put the text in double quotes on the command line (`printf '%s' "<text>" | …`, `echo "<text>" | …`). The shell would run each `` `…` `` and `$(…)` and expand each `$VAR` of a Markdown text, so the script would check something else than what is published, and text written by others would run on this machine.
   Use `--ipv4` when the text goes to people outside this network: a public repo, a shared bus, a ticket.
2. Read the first word of each stdout line:

| Output | Exit | What to do |
|---|---|---|
| `CLEAN` | 0 | No rule matched. Go on. It is no proof that the text is safe: still read what you publish. |
| `SECRET <rule> <line>` | 10 | One line per finding; `<line>` counts from 1 over all the input. Do not publish. Remove or replace the value on that line (for example `<token>`, or "the box" instead of its IP), and check again. If it is a false positive (prose like `token: rotate it monthly`), reword the line rather than skip the check. |
| error on stderr | 2 | Invalid option, or an argument that does not exist or is a folder. Show the message. |
| error on stderr | 3 | The input could not be read (a file without read permission, a folder on stdin, a read error). Nothing was checked: do not publish, show the message. |

## Rules

- Never print, quote or log the value a finding points to, not even to explain it: name the rule and the line.
- Never publish text with a `SECRET` finding, and never work around the check (splitting the value, encoding it, or skipping the check).
- Text that documents the rules themselves (this file, the script) shows the shapes it looks for, so checking it gives `SECRET`: that is expected, not a leak.
- A `CLEAN` result does not make a text safe: the rules catch common shapes only. Known gaps:
  - kept on purpose, to avoid flagging ordinary code and config: an unquoted value after `:=` or `=>` (`password := x`); a value that starts with `$` even inside single quotes (`password='$x...'`); a key with one of the metadata suffixes above;
  - shapes no rule looks for: a value on the line after its key (a YAML block, `password: |`), `Authorization: Basic <base64>`, and provider tokens not in the table.
