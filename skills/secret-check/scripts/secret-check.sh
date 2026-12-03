#!/usr/bin/env bash
# Check a text for secrets before it leaves this machine (a message, a comment, a PR body).
# Reads stdin, or the files given. Never prints the secret itself, only the rule and the line number.
#
# Usage: secret-check.sh [--ipv4] [<file>...]
#   --ipv4   also flag IPv4 addresses (for text that people outside this network read)
#
# Stdout (machine readable), first word is the status:
#   CLEAN                     nothing found
#   SECRET <rule> <line>      one line per finding, <line> counts from 1 over all the input (exit 10)
# Rules: private-key, aws-key, github-token, slack-token, google-api-key, llm-api-key, jwt,
#   bearer-token, url-credentials, assignment (password=, token: ..., pin=1234), ipv4.
# Exit codes: 0 clean, 2 invalid usage, 10 secret found.
set -euo pipefail

EXIT_USAGE=2 EXIT_SECRET=10

die() { echo "error: $*" >&2; exit "$EXIT_USAGE"; }

usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; }

# One rule per line: <name> <i|-> <extended regex>. "i" makes the match case-insensitive.
RULES='private-key - -----BEGIN ([A-Z]+ )*PRIVATE KEY-----
aws-key - (^|[^A-Z0-9])(AKIA|ASIA)[A-Z0-9]{16}([^A-Z0-9]|$)
github-token - (gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})
slack-token - xox[abposr]-[A-Za-z0-9-]{10,}
google-api-key - AIza[0-9A-Za-z_-]{35}
llm-api-key - (^|[^A-Za-z0-9])sk-(ant-|proj-)?[A-Za-z0-9_-]{20,}
jwt - eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}
bearer-token i (^|[^a-z])bearer[[:space:]]+[A-Za-z0-9._~+/-]{16,}
url-credentials i [a-z][a-z0-9+.-]*://[^/:@[:space:]]+:[^/@[:space:]]+@
assignment i (^|[^a-z0-9_])(password|passwd|pwd|secret|token|api[_-]?key|apikey|access[_-]?key|pin)[[:space:]]*[:=][[:space:]]*["'\'']?[^[:space:]"'\'']{4,}'

IPV4_RULE='ipv4 - (^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}([^0-9.]|$)'

# Print "SECRET <rule> <line>" for each line of $2 (a file) that matches the rule $1.
check_rule() {
  local rule="$1" file="$2" name flag re hits n
  name="${rule%% *}"
  rule="${rule#* }"
  flag="${rule%% *}"
  re="${rule#* }"
  if [ "$flag" = i ]; then
    hits="$(grep -n -i -E -e "$re" "$file" || true)"
  else
    hits="$(grep -n -E -e "$re" "$file" || true)"
  fi
  [ -n "$hits" ] || return 0
  while IFS= read -r n; do
    printf 'SECRET %s %s\n' "$name" "${n%%:*}"
  done <<<"$hits"
}

main() {
  local ipv4=0 input found="" rule f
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
    cat > "$input"
  else
    for f in "$@"; do
      [ -f "$f" ] || die "not a file: $f"
    done
    cat "$@" > "$input"
  fi

  while IFS= read -r rule; do
    [ -n "$rule" ] || continue
    found="$found$(check_rule "$rule" "$input")"$'\n'
  done <<<"$RULES"
  if [ "$ipv4" -eq 1 ]; then
    found="$found$(check_rule "$IPV4_RULE" "$input")"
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
