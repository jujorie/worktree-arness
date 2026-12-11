#!/usr/bin/env bash
# Check a text for secrets before it leaves this machine (a message, a comment, a PR body).
# Reads stdin, or the files given. Never prints the secret itself, only the rule and the line number.
#
# Usage: secret-check.sh [--ipv4] [--no-denylist] [--] [<file>...]
#   <file> may also be <(cmd), /dev/stdin or -, for stdin. A name that starts with "-" goes after --.
#   --ipv4          also flag IPv4 addresses (for text that people outside this network read)
#   --no-denylist   skip the denylist (for text that never leaves this machine)
#
# Stdout (machine readable), first word is the status:
#   CLEAN                     nothing found
#   SECRET <rule> <line>      one line per finding, <line> counts from 1 over all the input (exit 10)
# Rules: private-key, aws-key, github-token, slack-token, google-api-key, llm-api-key, jwt,
#   bearer-token, url-credentials, assignment (password=, DB_PASSWORD=, "token": "...", authToken:,
#   SECRET_KEY =, password := "...", pin=1234), ipv4, denylist.
# denylist: a line with a phrase of this machine's denylist (names of people, customers or internal
#   projects), unless --no-denylist. The list is the file $SECRET_CHECK_DENYLIST names, or else
#   config/.secret-check/denylist.txt of the arness root ($ARNESS_ROOT, or three folders up from
#   this script); when that file does not exist there is no list. One phrase per line; empty lines
#   and lines that start with # are skipped. Matched whole-word, ignoring the case of ASCII letters,
#   runs of white space and common Unicode and ASCII spaces, quotes and dashes. The phrase is never
#   printed.
# Matching does not depend on the locale: grep and awk run with LC_ALL=C, on the input as bytes.
# Exit codes: 0 clean, 2 invalid usage (also a $SECRET_CHECK_DENYLIST that names no file),
#   3 the input or the denylist could not be read (a denylist that is not a readable regular
#   file, a broken link included), 10 secret found.
set -euo pipefail

EXIT_USAGE=2 EXIT_ERROR=3 EXIT_SECRET=10

die() { echo "error: $*" >&2; exit "$EXIT_USAGE"; }

usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; }

# One rule per line: <name> <i|-> <extended regex>. "i" makes the match case-insensitive.
# shellcheck disable=SC2016 # literal regexes: ${ and $ are characters here, never expanded
RULES='private-key - -----BEGIN ([A-Z]+ )*PRIVATE KEY( BLOCK)?-----
aws-key - (^|[^A-Z0-9])(AKIA|ASIA)[A-Z0-9]{16}([^A-Z0-9]|$)
github-token - (gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})
slack-token - (xox[a-z]|xapp)-[A-Za-z0-9-]{10,}
google-api-key - AIza[0-9A-Za-z_-]{35}
llm-api-key - (^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}
jwt - eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}
bearer-token i (^|[^a-z])bearer[[:space:]]+[A-Za-z0-9._~+/-]{16,}
url-credentials i [a-z][a-z0-9+.-]*://[^/:@[:space:]]*:[^/@[:space:]<${%*][^/@[:space:]]*@'

# assignment: a key word, maybe with suffixes, an operator and a value of 4 or more characters.
# - Key words: the long ones match glued to any prefix (DB_PASSWORD, PGPASSWORD, clientSecret),
#   and the match starts at the start of that name, so the skips below see the whole key;
#   "pin" and "pass" need a word start or a "_" "." "-" prefix, because glued they end common
#   words (spin, bypass); "pwd" with a value that starts with "/" or "~" is a path (PWD=/home/me).
# - Suffixes: any after "_" "." or "-" (DB_PASSWORD_PROD, jwt.secret.key), or a glued one from a
#   short list (secretKey, tokenValue, passwordHash).
# - Operators: : = ?= +=, and := => only before a quoted value (token := lexer.Next() is code).
# - Value: quotes, also escaped (\"), may wrap the key and the value. A value ends at a space, a
#   quote, "&", ";" or ",", so each pair of a query or connection string is checked on its own. A
#   value that starts with < $ { % or ! is a placeholder, a variable, a template or a YAML tag.
A_Q='\\?["'"'"']?'
A_QR='\\?["'"'"']'
A_OPS='('"$A_Q"'[[:space:]]*([?+]?=|:)[[:space:]]*'"$A_Q"'|'"$A_Q"'[[:space:]]*(:=|=>)[[:space:]]*'"$A_QR"')'
A_END='[:space:]"'"'"'&;,'
A_VAL='[^'"$A_END"'=><$!{%]['"^$A_END"']{3,}'
A_PWD_VAL='[^'"$A_END"'=><$!{%/~]['"^$A_END"']{3,}'
A_SUFFIX='([_.-][a-z0-9]+|key|keys|value|hash|salt|base|prod|dev|test)*'
A_WORDS='([a-z0-9_.-]*(password|passwd|passphrase|secret|token|private[_.-]?key|api[_.-]?key|access[_.-]?key)|(^|[^a-z0-9])([a-z0-9]+[_.-])*(pin|pass))'
RULES="$RULES
assignment i ($A_WORDS$A_SUFFIX$A_OPS$A_VAL|pwd$A_SUFFIX$A_OPS$A_PWD_VAL)"

# A match of assignment is not a secret when, in lowercase:
# - its key (the leading name, up to the first character that is not a letter, a digit, "_" "."
#   or "-") ends in a part that names metadata, maybe followed by more parts (token_type,
#   secret_name, api_key_header, tokenType, TOKEN_EXPIRY_SECONDS); not _id: a Vault secret_id is a
#   credential. Or it is a pagination token (nextPageToken, page_token).
# - its whole value is a word that is not a secret (true, required, redacted, string, ****), or
#   the key or its last part (this.password = password, self.token = token), or, when not quoted, code: a call or an
#   index (getpass.getpass(), request.form[, ENC[...]).
# The key skips look at the key only and the value skips at the whole value only, so values like
# Summer_min=2024 or abc-env:x are still secrets.
A_META='(type|types|count|limit|name|names|ref|refs|header|policy|url|uri|file|path|dir|expiry|expires|expiration|lifetime|ttl|timeout|seconds|secs|ms|minutes|hours|days|rate|length|len|size|prefix|suffix|format|mode|scope|scopes|endpoint|enabled|disabled|required|rotation|version|kind|label|field|param|algorithm|alg|hint|min|max|env|location|provider|source)'
ASSIGNMENT_SKIP_KEY='((password|passwd|passphrase|secret|token|key|pass|pin|pwd)[_.-]?'"$A_META"'([_.-][a-z0-9]+)*|[_.-]'"$A_META"')$|(next|prev|previous|page|continuation|cursor|sync|resume)[_.-]?(page[_.-]?)?token$'
ASSIGNMENT_SKIP_VALUE='^(true|false|null|none|required|optional|enabled|disabled|redacted|hidden|masked|changeme|string|number|integer|float|double|bool|boolean|bytes|object|unknown|undefined|void|await|x+|\*+|\.+)$'

# The last octet may be followed by a full stop that ends a sentence, not by one that starts a
# fifth part.
IPV4_RULE='ipv4 - (^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}([^0-9.]|\.([^0-9]|$)|$)'

# The denylist file: $SECRET_CHECK_DENYLIST, or else config/.secret-check/denylist.txt of the root.
denylist_path() {
  local root="${ARNESS_ROOT:-}"
  if [ -n "${SECRET_CHECK_DENYLIST:-}" ]; then
    printf '%s\n' "$SECRET_CHECK_DENYLIST"
    return 0
  fi
  if [ -z "$root" ]; then
    # <root>/skills/secret-check/scripts -> <root>. -P follows the links of .claude/skills and
    # .agents/skills to the real folder.
    # CDPATH would make cd print the folder too.
    root="$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
  fi
  printf '%s\n' "$root/config/.secret-check/denylist.txt"
}

# Exit unless the denylist $1 is a regular file that can be read: a folder, a pipe or a broken
# link is a list the user meant to have, so it is an error, not "no list".
check_denylist_file() {
  local list="$1"
  if [ ! -f "$list" ] || [ ! -r "$list" ]; then
    echo "error: cannot read the denylist $list: it must be a readable file" >&2
    exit "$EXIT_ERROR"
  fi
}

# Print "SECRET denylist <line>" for each line of $2 (a file) with a phrase of the denylist $1.
# Both are normalized first: common Unicode spaces, quotes, dashes and the BOM become a space
# (UTF-8 bytes, listed in U), and so do their ASCII forms (' " ` -), so "O'Brien" and "O’Brien"
# are the same phrase. ASCII letters go to lowercase, and runs of white space become one space.
# A phrase matches whole-word: when it starts (ends) with a letter, a digit or "_", the character
# before (after) it must be an ASCII character that is none of them. Other non-ASCII bytes count
# as letters, so "Mart" never matches inside "Martínez". The phrases go into four regexes, by the
# kind of their two edges, so each line costs four matches however long it is.
# NUL bytes become spaces first, because some awks end a line at a NUL.
check_denylist() {
  local list="$1" file="$2" hits rc=0
  hits="$(LC_ALL=C tr '\000' ' ' < "$file" | LIST="$list" LC_ALL=C awk '
    function norm(s,   i) {
      for (i = 1; i <= nu; i++) if (index(s, U[i])) gsub(U[i], " ", s)
      s = tolower(s); gsub(/[[:space:]\047"`-]+/, " ", s); return s
    }
    function word(c) { return c ~ /[a-z0-9_]/ || c > "\177" }
    # The phrase as a regex that matches it literally.
    function lit(p,   i, c, o) {
      o = ""
      for (i = 1; i <= length(p); i++) {
        c = substr(p, i, 1)
        if (word(c) || c == " ") o = o c
        else if (c == "\\") o = o "\\\\"
        else if (c == "^") o = o "\\^"
        else o = o "[" c "]"
      }
      return o
    }
    BEGIN {
      nu = split("\357\273\277 \302\240 \302\241 \302\253 \302\267 \302\273 \302\277 " \
        "\342\200\200 \342\200\201 \342\200\202 \342\200\203 \342\200\204 \342\200\205 " \
        "\342\200\206 \342\200\207 \342\200\210 \342\200\211 \342\200\212 \342\200\213 " \
        "\342\200\214 \342\200\215 \342\200\220 \342\200\221 \342\200\222 \342\200\223 " \
        "\342\200\224 \342\200\225 \342\200\230 \342\200\231 \342\200\232 \342\200\233 " \
        "\342\200\234 \342\200\235 \342\200\236 \342\200\237 \342\200\242 \342\200\246 " \
        "\342\200\250 \342\200\251 \342\200\257 \342\200\271 \342\200\272 \342\201\237 " \
        "\342\201\240 \343\200\200", U, " ")
      # NW: one ASCII character that is not a letter, a digit or "_". "]" goes first, and "\",
      # "^" and "-" last, so each is literal in the bracket.
      nw = "]"
      for (i = 1; i < 128; i++) {
        c = sprintf("%c", i)
        if (!word(c) && c != "]" && c != "\\" && c != "^" && c != "-") nw = nw c
      }
      nw = "[" nw "\\\\^-]"
      while ((r = (getline p < ENVIRON["LIST"])) > 0) {
        p = norm(p); sub(/^ /, "", p); sub(/ $/, "", p)
        if (p == "" || substr(p, 1, 1) == "#") continue
        k = (word(substr(p, 1, 1)) ? "w" : "n") (word(substr(p, length(p), 1)) ? "w" : "n")
        alt[k] = alt[k] (alt[k] == "" ? "" : "|") lit(p)
      }
      # Read error: the shell checked the list is readable, so only a race gets here.
      if (r < 0) exit 3
      close(ENVIRON["LIST"])
      if (alt["ww"] != "") re[++nre] = nw "(" alt["ww"] ")" nw
      if (alt["wn"] != "") re[++nre] = nw "(" alt["wn"] ")"
      if (alt["nw"] != "") re[++nre] = "(" alt["nw"] ")" nw
      if (alt["nn"] != "") re[++nre] = "(" alt["nn"] ")"
    }
    # With no phrase, awk still reads all its input: exiting early would kill tr with SIGPIPE.
    # The spaces around the line give a phrase at its start or end a non-word neighbour.
    nre == 0 { next }
    { l = " " norm($0) " "
      for (i = 1; i <= nre; i++) if (l ~ re[i]) { print NR; next } }')" || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "error: the denylist or the input could not be read ($rc)" >&2
    exit "$EXIT_ERROR"
  fi
  [ -n "$hits" ] || return 0
  while IFS= read -r n; do
    printf 'SECRET denylist %s\n' "$n"
  done <<<"$hits"
}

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
        # k: the key; q: the value is quoted; v: the value, without a final \ ! or ?
        k = m; sub(/[^a-z0-9_.-].*$/, "", k)
        v = substr(m, length(k) + 1)
        q = v ~ /^[[:space:]]*\\?["\047]?[[:space:]]*([?+]?=|:=|=>|:)[[:space:]]*\\?["\047]/
        sub(/^[[:space:]]*\\?["\047]?[[:space:]]*([?+]?=|:=|=>|:)[[:space:]]*\\?["\047]?/, "", v)
        sub(/\\$/, "", v); sub(/[!?]$/, "", v)
        w = k; sub(/^.*[_.-]/, "", w) }
      k ~ ENVIRON["SKIP_KEY"] || v ~ ENVIRON["SKIP_VALUE"] || v == k || v == w { next }
      !q && v ~ /[(\[]/ { next }
      !seen[n]++ { print n }' <<<"$hits")"
    [ -n "$hits" ] || return 0
  fi
  while IFS= read -r n; do
    printf 'SECRET %s %s\n' "$name" "${n%%:*}"
  done <<<"$hits"
}

main() {
  local ipv4=0 deny=1 input one found="" rule f part denylist=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --ipv4) ipv4=1; shift ;;
      --no-denylist) deny=0; shift ;;
      -h|--help) usage; exit 0 ;;
      --) shift; break ;;
      -?*) die "unknown option: $1" ;;
      *) break ;;
    esac
  done

  # The denylist is optional: no file, no rule. One named on purpose must exist.
  if [ "$deny" -eq 1 ]; then
    denylist="$(denylist_path)"
    case "$denylist" in /*) ;; *) denylist="./$denylist" ;; esac
    if [ -n "${SECRET_CHECK_DENYLIST:-}" ] && [ ! -e "$denylist" ] && [ ! -L "$denylist" ]; then
      die "SECRET_CHECK_DENYLIST names no file: $denylist"
    fi
    if [ -e "$denylist" ] || [ -L "$denylist" ]; then
      check_denylist_file "$denylist"
    else
      denylist=""
    fi
  fi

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
      if [ "$f" = - ]; then continue; fi
      # A regular file, or anything else readable that is not a folder (<(cmd), /dev/stdin).
      if [ ! -e "$f" ] || [ -d "$f" ]; then die "not a file: $f"; fi
      if [ ! -r "$f" ]; then
        echo "error: cannot read $f" >&2
        exit "$EXIT_ERROR"
      fi
    done
    # Each input ends in a newline, so the last line of one never joins the first of the next. It
    # is copied once (a pipe can only be read once) to $one, whose last byte then says whether a
    # newline is missing: wc -l counts it (0 or 1); $(tail -c 1) would drop a final NUL.
    one="$(mktemp)"
    # shellcheck disable=SC2064 # expand now: both files are local and gone when the trap runs
    trap "rm -f '$input' '$one'" EXIT
    : > "$input"
    for f in "$@"; do
      # "-" is stdin; another name that starts with "-" would be read as an option by cat.
      case "$f" in -) f=/dev/stdin ;; -*) f="./$f" ;; esac
      if ! cat "$f" > "$one"; then
        echo "error: cannot read $f" >&2
        exit "$EXIT_ERROR"
      fi
      cat "$one" >> "$input"
      if [ -s "$one" ] && [ "$(tail -c 1 "$one" | wc -l | tr -d ' ')" -eq 0 ]; then echo >> "$input"; fi
    done
  fi

  # check_rule runs in a subshell: its exit on a read error only leaves that subshell. set -e would
  # stop on the failed assignment too; the explicit exit keeps its code (3) visible here.
  while IFS= read -r rule; do
    part="$(check_rule "$rule" "$input")" || exit "$?"
    found="$found$part"$'\n'
  done <<<"$RULES"
  if [ "$ipv4" -eq 1 ]; then
    part="$(check_rule "$IPV4_RULE" "$input")" || exit "$?"
    found="$found$part"$'\n'
  fi
  if [ -n "$denylist" ]; then
    part="$(check_denylist "$denylist" "$input")" || exit "$?"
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
