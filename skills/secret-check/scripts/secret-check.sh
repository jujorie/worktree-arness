#!/usr/bin/env bash
# Check a text for secrets before it leaves this machine (a message, a comment, a PR body).
# Reads stdin, or the files given. Never prints the secret itself, only the rule and the line number.
#
# Usage: secret-check.sh [--ipv4] [--] [<file>...]   (a file may also be <(cmd) or /dev/stdin)
#   --ipv4   also flag IPv4 addresses (for text that people outside this network read)
#
# Stdout (machine readable), first word is the status:
#   CLEAN                     nothing found
#   SECRET <rule> <line>      one line per finding, <line> counts from 1 over all the input (exit 10)
# Rules: private-key, aws-key, github-token, slack-token, google-api-key, llm-api-key, jwt,
#   bearer-token, url-credentials, assignment (password=, DB_PASSWORD=, "token": ..., authToken:,
#   SECRET_KEY =, password :=, pin=1234), ipv4.
# Matching does not depend on the locale: grep runs with LC_ALL=C, on the input as bytes.
# Exit codes: 0 clean, 2 invalid usage, 3 the input could not be read, 10 secret found.
set -euo pipefail

EXIT_USAGE=2 EXIT_ERROR=3 EXIT_SECRET=10

die() { echo "error: $*" >&2; exit "$EXIT_USAGE"; }

usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; }

# One rule per line: <name> <i|-> <extended regex>. "i" makes the match case-insensitive.
# assignment: a key word, maybe with suffixes (SECRET_KEY_BASE, DB_PASSWORD_PROD, API_TOKEN_DEV),
# then an operator (: = ?= +=, or := => before a quoted value, so `token := lexer.Next()` and
# `token => token.id` are code) and a value of 4+ characters; quotes, also escaped (\"), may wrap
# the key and the value; a value ends at a space, a quote, "&", ";" or ",", so each pair of a query
# string or a connection string is checked on its own. A value that starts with "<" or "$" is a placeholder or a variable
# (<token>, $API_KEY, ${DB_PASSWORD}), not a secret. Each match then goes through
# ASSIGNMENT_SKIP_KEY and ASSIGNMENT_SKIP_VALUE below. The long key words match glued to any prefix (DB_PASSWORD, PGPASSWORD,
# clientSecret, authToken). "pin" needs a word start or a "_"/"-" prefix (SIM_PIN), because glued
# it ends common words (spin, topin). "pwd" with a value that starts with "/" or "~" is a path
# (PWD=/home/me, OLDPWD=/tmp), not a password.
RULES='private-key - -----BEGIN ([A-Z]+ )*PRIVATE KEY( BLOCK)?-----
aws-key - (^|[^A-Z0-9])(AKIA|ASIA)[A-Z0-9]{16}([^A-Z0-9]|$)
github-token - (gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})
slack-token - (xox[abposre]|xapp)-[A-Za-z0-9-]{10,}
google-api-key - AIza[0-9A-Za-z_-]{35}
llm-api-key - (^|[^A-Za-z0-9])sk-(ant-|proj-)?[A-Za-z0-9_-]{20,}
jwt - eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}
bearer-token i (^|[^a-z])bearer[[:space:]]+[A-Za-z0-9._~+/-]{16,}
url-credentials i [a-z][a-z0-9+.-]*://[^/:@[:space:]]*:[^/@[:space:]]+@
assignment i ((password|passwd|passphrase|secret|token|api[_-]?key|access[_-]?key|(^|[^a-z0-9])([a-z0-9]+[_-])*(pin|pass))([_-][a-z0-9]+)*(\\?["'\'']?[[:space:]]*([?+]?=|:)[[:space:]]*\\?["'\'']?|\\?["'\'']?[[:space:]]*(:=|=>)[[:space:]]*\\?["'\''])[^[:space:]"'\''=><$&;,][^[:space:]"'\''&;,]{3,}|pwd(\\?["'\'']?[[:space:]]*([?+]?=|:)[[:space:]]*\\?["'\'']?|\\?["'\'']?[[:space:]]*(:=|=>)[[:space:]]*\\?["'\''])[^/~[:space:]"'\''=><$&;,][^[:space:]"'\''&;,]{3,})'

# A match of assignment is not a secret when its key (the match up to the first character that is
# not a letter, a digit, "_" or "-") ends in a suffix that names metadata
# (token_type, secret_name, password_policy, api_key_header; not _id: a Vault secret_id is a
# credential), or when its whole value is a word
# that is not a secret (true, required, redacted, ****). Both are checked in lowercase; the key skip
# looks at the key only and the value skip at the whole value only, so values like Summer_min=2024
# or abc-env:x are still secrets.
ASSIGNMENT_SKIP_KEY='[_-](type|types|count|limit|name|names|ref|refs|header|policy|url|uri|file|path|dir|expiry|expires|expiration|ttl|timeout|length|len|size|prefix|suffix|format|mode|scope|scopes|endpoint|enabled|disabled|required|rotation|version|kind|label|field|param|algorithm|alg|hint|min|max|env|location|provider|source)$'
ASSIGNMENT_SKIP_VALUE='^(true|false|null|none|nil|yes|no|on|off|required|optional|enabled|disabled|redacted|hidden|masked|changeme|x+|\*+|\.+)$'

# The last octet may be followed by a full stop that ends a sentence, not by one that starts a fifth part.
IPV4_RULE='ipv4 - (^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}([^0-9.]|\.([^0-9]|$)|$)'

# Print "SECRET <rule> <line>" for each line of $2 (a file) that matches the rule $1.
check_rule() {
  local rule="$1" file="$2" name flag re hits n rc=0
  local -a opts=(-n -a -E)
  name="${rule%% *}"
  rule="${rule#* }"
  flag="${rule%% *}"
  re="${rule#* }"
  if [ "$flag" = i ]; then opts+=(-i); fi
  # -a: an input with a NUL byte or invalid UTF-8 is still read as text, or grep would print
  # nothing (GNU) or "Binary file ... matches" (BSD). LC_ALL=C: the same ranges and -i in every
  # locale. Exit 1 is no match; 2 is a read error.
  # assignment: every match of a line (-o), so a line is reported if any of its matches survives
  # the skips.
  if [ "$name" = assignment ]; then opts+=(-o); fi
  hits="$(LC_ALL=C grep "${opts[@]}" -e "$re" "$file")" || rc=$?
  if [ "$rc" -gt 1 ]; then
    echo "error: grep failed ($rc) on the input" >&2
    exit "$EXIT_ERROR"
  fi
  [ -n "$hits" ] || return 0
  if [ "$name" = assignment ]; then
    hits="$(SKIP_KEY="$ASSIGNMENT_SKIP_KEY" SKIP_VALUE="$ASSIGNMENT_SKIP_VALUE" LC_ALL=C awk '
      { n = $0; sub(/:.*/, "", n); m = tolower(substr($0, length(n) + 2))
        sub(/^[^a-z0-9]+/, "", m)
        # key: the leading name; v: what follows the operator, without quotes or a final , or ;
        k = m; sub(/[^a-z0-9_-].*$/, "", k)
        v = substr(m, length(k) + 1)
        sub(/^[[:space:]]*\\?["\047]?[[:space:]]*([?+]?=|:=|=>|:)[[:space:]]*\\?["\047]?/, "", v)
        sub(/\\?["\047]?[,;]?$/, "", v) }
      k ~ ENVIRON["SKIP_KEY"] || v ~ ENVIRON["SKIP_VALUE"] { next }
      !seen[n]++ { print n }' <<<"$hits")"
    [ -n "$hits" ] || return 0
  fi
  while IFS= read -r n; do
    printf 'SECRET %s %s\n' "$name" "${n%%:*}"
  done <<<"$hits"
}

main() {
  local ipv4=0 input one found="" rule f part
  while [ $# -gt 0 ]; do
    case "$1" in
      --ipv4) ipv4=1; shift ;;
      -h|--help) usage; exit 0 ;;
      --) shift; break ;;
      -?*) die "unknown option: $1" ;;
      *) break ;;
    esac
  done

  input="$(mktemp)"
  # shellcheck disable=SC2064 # expand now: $input is local and gone when the trap runs
  trap "rm -f '$input'" EXIT
  if [ $# -eq 0 ]; then
    if ! cat > "$input"; then
      echo "error: cannot read stdin" >&2
      exit "$EXIT_ERROR"
    fi
  else
    for f in "$@"; do
      # A regular file, or anything else readable that is not a folder (<(cmd), /dev/stdin).
      if [ ! -e "$f" ] || [ -d "$f" ]; then die "not a file: $f"; fi
      if [ ! -r "$f" ]; then
        echo "error: cannot read $f" >&2
        exit "$EXIT_ERROR"
      fi
    done
    # Each file ends in a newline, so the last line of one never joins the first of the next.
    # wc -l counts the newline in the last byte (0 or 1); $(tail -c 1) would drop a final NUL.
    # Each input is copied once (a pipe can only be read once) to $one, whose last byte then says
    # whether a newline is missing.
    one="$(mktemp)"
    # shellcheck disable=SC2064 # expand now: both files are local and gone when the trap runs
    trap "rm -f '$input' '$one'" EXIT
    : > "$input"
    for f in "$@"; do
      # A name that starts with "-" would be read as an option by cat.
      case "$f" in -*) f="./$f" ;; esac
      cat "$f" > "$one"
      cat "$one" >> "$input"
      if [ -s "$one" ] && [ "$(tail -c 1 "$one" | wc -l | tr -d ' ')" -eq 0 ]; then echo >> "$input"; fi
    done
  fi

  # check_rule runs in a subshell: its exit on a read error only leaves that subshell. set -e would
  # stop on the failed assignment too; the explicit exit keeps its code (3) visible here.
  while IFS= read -r rule; do
    [ -n "$rule" ] || continue
    part="$(check_rule "$rule" "$input")" || exit "$?"
    found="$found$part"$'\n'
  done <<<"$RULES"
  if [ "$ipv4" -eq 1 ]; then
    part="$(check_rule "$IPV4_RULE" "$input")" || exit "$?"
    found="$found$part"
  fi

  found="$(printf '%s\n' "$found" | awk 'NF')"
  if [ -z "$found" ]; then
    echo CLEAN
    return 0
  fi
  printf '%s\n' "$found"
  exit "$EXIT_SECRET"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
