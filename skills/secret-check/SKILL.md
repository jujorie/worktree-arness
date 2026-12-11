---
name: secret-check
description: >-
  Check a text or files for secrets (private keys, tokens, API keys, passwords, PINs, credentials
  in URLs), the phrases of this machine's denylist (names of people, customers, internal projects)
  and, optionally, IPv4 addresses before they leave this machine: a commit, a PR body or comment, a
  ticket comment, a message to another agent. Reports the rule and line, never the secret. Use
  whenever text is about to be published or shared and may hold a secret, or when the user asks
  to check for secrets, e.g. "revisa que no haya secretos", "check this for tokens",
  "¿se cuela alguna clave?". Fails with SECRET.
allowed-tools: Bash(skills/secret-check/scripts/secret-check.sh *)
---

# secret-check

> Use this skill to check text before it is published. It never prints a secret, and it is a safety net, not a guarantee.

Scans stdin, or the files given, line by line with a fixed set of rules and this machine's denylist (as bytes, even when they are not UTF-8; grep and awk run with `LC_ALL=C`), and prints the rule and the line number of each finding. All the work is done by `scripts/secret-check.sh` (in this skill's folder). It writes nothing but two temporary files, which it removes.

| Rule | Finds |
|---|---|
| `private-key` | `-----BEGIN … PRIVATE KEY-----`, also PGP `PRIVATE KEY BLOCK` |
| `aws-key` | AWS access key ids (`AKIA…`, `ASIA…`) |
| `github-token` | `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_` tokens and `github_pat_` |
| `slack-token` | `xoxb-`, `xoxp-`, `xoxc-`, `xoxd-`, `xoxe-` and the other `xox?-` tokens, and app tokens `xapp-` |
| `google-api-key` | `AIza…` keys |
| `llm-api-key` | `sk-…`, `sk-ant-…`, `sk-proj-…` keys |
| `jwt` | JSON web tokens (`eyJ….eyJ….…`) |
| `bearer-token` | `Bearer <token>` |
| `url-credentials` | `scheme://user:password@host`, also with no user (`redis://:password@host`). Not a credential: a password part that starts with `<`, `$`, `{`, `%` or `*` (`postgres://user:${DB_PASSWORD}@db`, `{password}`, `****`) |
| `assignment` | A key word, an operator and a value of 4 or more characters, with or without quotes (also escaped, `\"`). The long key words `password`, `passwd`, `passphrase`, `secret`, `token`, `private_key`, `api_key`/`apikey` and `access_key` match glued to any prefix (`DB_PASSWORD`, `PGPASSWORD`, `clientSecret`, `this.password`). `pin` and `pass` match only as a word or after `_`, `.` or `-` (`SIM_PIN`, `DB_PASS`), so `spin` and `bypass` stay clean. `pwd` matches except for a path (`PWD=/home/me`). Suffixes: any after `_`, `.` or `-` (`DB_PASSWORD_PROD`, `jwt.secret.key`), or glued from a short list (`secretKey`, `tokenValue`, `passwordHash`). Operators: `:`, `=`, `?=`, `+=`, and `:=`/`=>` only before a quoted value. A value ends at a space, a quote, `&`, `;` or `,`, so each pair of a connection or query string is checked on its own. Not reported: a key that ends in a metadata part (`token_type`, `secret_name`, `api_key_header`, `tokenType`, `TOKEN_EXPIRY_SECONDS`; the list is `A_META` in the script), or a pagination token (`nextPageToken`); a value that starts with `<`, `$`, `{`, `%` or `!` (a placeholder, a variable, a template or a YAML tag); a value that is a plain word (`true`, `required`, `redacted`, `string`, `****`), the key word itself or the key (`this.password = password`); and, when not quoted, a value with `(` or `[` (code such as `getpass.getpass()`, `request.form[...]`, an encrypted `ENC[...]`) |
| `denylist` | A phrase of this machine's denylist, when the file exists (see *Denylist*) |
| `ipv4` | IPv4 addresses, also at the end of a sentence, only with `--ipv4` (for text that people outside this network read). A version with four parts (`1.2.3.4`) looks the same and is flagged; one with five (`1.2.3.4.5`) is not |

## Denylist

Names have no shape a rule can find: a person, a customer, an internal project. List them, one phrase per line, in `config/.secret-check/denylist.txt` of the arness root (git-ignored like all of `config/`), or in the file `SECRET_CHECK_DENYLIST` names (when it is empty, the root's file is used). The root is `ARNESS_ROOT`, or else three folders up from the script, following links of folders (`.claude/skills`), not a link to the script file itself.

- When the file does not exist there is no `denylist` rule, silently: also when the root is not found. A `SECRET_CHECK_DENYLIST` that names no file is an error (exit 2), and a list that is not a readable regular file (a folder, a pipe, a broken link) is a read error (exit 3).
- `--no-denylist` skips the rule, for text that never leaves this machine.

```text
# Empty lines and lines that start with # are skipped.
Jane Roe
Acme
```

- Matched whole-word: `Acme` finds `ACME's`, `ACME’s`, `(acme)` and `«acme»`, not `Acmecorp` or `myacme`. A phrase that starts or ends with something other than a letter, a digit or `_` (`.net`, `c++`) has no word edge there.
- Common Unicode spaces, quotes, dashes and the BOM count as a space (no-break and thin spaces, `‘’“”«»`, `–—`, `…`; the list is `U` in the script), and so do their ASCII forms `'`, `"`, `` ` `` and `-`: the phrase `O'Brien` finds `O’Brien` and `O Brien`, and `Jean-Luc` finds `Jean–Luc` and `Jean Luc`. Every other non-ASCII byte counts as a letter, so `Mart` does not find `Martínez`.
- Case is ignored for ASCII letters only: list each form with other letters (`José` and `JOSÉ`).
- Runs of white space count as one space, in the list and in the text; a phrase split across two lines is not found.
- The list itself is private: never publish it, copy it into committed files or print a phrase it finds.

## Procedure

1. Check the exact text that will be published, from the repo root. Write it to a file with the file-writing tool, pass that file, and publish that same file (`gh pr create --body-file <file>`, a comment file):
   ```bash
   skills/secret-check/scripts/secret-check.sh [--ipv4] [--no-denylist] <file>...   # also <(cmd), or - for stdin; -- before a name that starts with -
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
| error on stderr | 2 | Invalid option, an argument that does not exist or is a folder, or a `SECRET_CHECK_DENYLIST` that names no file. Show the message. |
| error on stderr | 3 | The input could not be read (a file without read permission, a folder on stdin, a read error), or the denylist is not a readable regular file. Nothing was checked: do not publish, show the message. |

## Rules

- Never print, quote or log the value a finding points to, not even to explain it: name the rule and the line.
- Never publish text with a `SECRET` finding, and never work around the check (splitting the value, encoding it, or skipping the check).
- Text that documents the rules themselves (this file, the script) shows the shapes it looks for, so checking it gives `SECRET`: that is expected, not a leak.
- A `CLEAN` result does not make a text safe: the rules catch common shapes only. Known gaps:
  - kept on purpose, to avoid flagging ordinary code and config: an unquoted value after `:=` or `=>` (`password := x`); a value that starts with `$`, `{` or `%`, even inside single quotes; an unquoted value with `(` or `[`; a key with a metadata part, or a pagination token;
  - a quoted value whose first word has fewer than 4 characters (`passphrase: "the quick brown fox"`);
  - a denylist phrase in another form than the one listed: other case of a non-ASCII letter, a decomposed accent (`e` plus a combining mark), a synonym, a nickname, split across lines or by a character that is not white space, a quote or a dash (`Jane_Roe`, `Jane.Roe`), or next to non-ASCII punctuation not in the script's `U` list;
  - shapes no rule looks for: a secret with no operator (`--password x`, `mysql -px`, `requirepass x`, `.netrc`, `define('DB_PASSWORD', 'x')`, XML elements and attributes), a value on the line after its key (a YAML block, `password: |`), `Authorization: Basic <base64>` or `Token <x>`, a base64 `"auth"` of a Docker `config.json`, IPv4 inside a host name (`ip-10-0-0-1`), and provider tokens not in the table.
