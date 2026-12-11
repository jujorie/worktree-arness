#!/usr/bin/env bats
# Unit tests for skills/secret-check/scripts/secret-check.sh.
# Every fake secret is built at run time (split words, repeated characters), so this file holds
# none: scanning it with secret-check gives CLEAN (last test).

SKILL_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
SCRIPT="$SKILL_DIR/scripts/secret-check.sh"

# Split so that no line of this file is a secret by itself.
PW="pass""word"
VAL="hunter""22"
KV_SAMPLE="$PW=$VAL"
IP="192.168.1"".20"
IP_END="10.0.0"".1"

# Each test gets an arness root with no denylist, so this machine's own list never changes a result.
setup() {
  TMP="$(mktemp -d)"
  export ARNESS_ROOT="$TMP/root"
  unset SECRET_CHECK_DENYLIST
}
teardown() { rm -rf "$TMP"; }

# check <text> [options]: run the script with <text> on stdin.
check() {
  local text="$1"
  shift
  run bash -c 'printf "%s\n" "$1" | "$0" "${@:2}"' "$SCRIPT" "$text" "$@"
}

rep() { printf "%${2}s" "" | tr ' ' "$1"; }

# deny <line>...: write the denylist of the test root.
deny() {
  mkdir -p "$ARNESS_ROOT/config/.secret-check"
  printf '%s\n' "$@" > "$ARNESS_ROOT/config/.secret-check/denylist.txt"
}

# A UTF-8 locale this machine has (en_US.UTF-8 or C.UTF-8), or empty.
utf8_locale() {
  locale -a 2>/dev/null | awk 'tolower($0) ~ /^(en_us|c)\.utf-?8$/ { print; exit }'
}

@test "plain text is CLEAN" {
  check "the token is ready and the password policy changed"
  [ "$status" -eq 0 ]
  [ "$output" = CLEAN ]
}

@test "each rule finds its secret" {
  local cases
  cases="private-key|-----BEGIN RSA PRIVATE ""KEY-----
aws-key|key AKIA$(rep A 16) here
github-token|ghp_$(rep a 36)
github-token|github_pat_$(rep b 22)
slack-token|xoxb-$(rep 1 12)
google-api-key|AIza$(rep c 35)
llm-api-key|sk-ant-$(rep d 24)
jwt|eyJ$(rep e 10).eyJ$(rep f 10).$(rep g 10)
bearer-token|Authorization: Bearer $(rep h 20)
url-credentials|$(printf '%s:%s%s:%s@%s' https // user pass example.com/repo)
assignment|$KV_SAMPLE
assignment|API_""KEY: abcd1234
assignment|pi""n = 1234"
  while IFS='|' read -r rule text; do
    check "$text"
    [ "$status" -eq 10 ] || { echo "missed $rule: $text"; false; }
    [ "$output" = "SECRET $rule 1" ] || { echo "$rule gave: $output"; false; }
  done <<<"$cases"
}

@test "rules find the other real-world shapes they claim to cover" {
  local cases
  cases="private-key|-----BEGIN PGP PRIVATE ""KEY BLOCK-----
aws-key|key ASIA$(rep B 16) here
github-token|gho_$(rep c 36)
github-token|ghs_$(rep d 36)
slack-token|xa""pp-1-A0123456789-0123456789012-abcdef
url-credentials|$(printf '%s:%s:%s@%s' redis // "$VAL" localhost:6379/0)
assignment|$PW := \"$VAL\"
assignment|'$PW' => '$VAL',
assignment|DB_$PW ?= $VAL
assignment|DB_$PW += $VAL
assignment|$PW=p\\\$ssw0rd!
assignment|{\"$PW\": \"@$VAL\"}
slack-token|xo""xe-1-abcdefghijkl
slack-token|xo""xc-1234567890-abcdefghij
slack-token|xo""xd-abcdefghijklmnop
assignment|SECR""ET_KEY = 'django-insecure-abcdef123456'
assignment|SECR""ET_KEY_BASE=abcdef1234567890
assignment|TOK""EN_VALUE: abcd1234
assignment|${PW}_HASH=abcd1234
assignment|secr""et_salt: abcd1234
assignment|SECR""ET_ACCESS=abcd1234
assignment|secr""et-private: abcd1234
assignment|DB_${PW}_PROD=$VAL
assignment|DB_${PW}_1=$VAL
assignment|API_TOK""EN_DEV=abcd1234
assignment|GITHUB_TOK""EN_RO=abcd1234
assignment|VAULT_SECR""ET_ID=abcd1234
assignment|DB_PA""SS=$VAL
assignment|SMTP_PA""SS: abcd1234
assignment|pass""phrase: correct horse
assignment|{\\\"$PW\\\": \\\"$VAL\\\"}"
  while IFS='|' read -r rule text; do
    check "$text"
    [ "$status" -eq 10 ] || { echo "missed $rule: $text"; false; }
    [ "$output" = "SECRET $rule 1" ] || { echo "$rule gave: $output for $text"; false; }
  done <<<"$cases"
}

@test "a path in PWD or OLDPWD is not a password" {
  check "PWD=/home/me/project"
  [ "$output" = CLEAN ]
  check "OLDPWD=/tmp and PWD=~/src"
  [ "$output" = CLEAN ]
}

@test "assignment finds prefixed variables and quoted keys" {
  local text
  for text in "DB_$PW=$VAL" "export GITHUB_TOK""EN=abcd1234" "AWS_SECRET_ACCESS_""KEY=abcd1234" \
              "{\"$PW\": \"$VAL\"}" "{'api_""key':'abcd1234'}" "CLIENT-SECR""ET: abcd1234"; do
    check "$text"
    [ "$status" -eq 10 ] || { echo "missed: $text"; false; }
    [ "$output" = "SECRET assignment 1" ] || { echo "$text gave: $output"; false; }
  done
}

@test "assignment finds keys glued to a prefix, in camelCase or in capitals" {
  local text
  for text in "{\"clientSecr""et\": \"s3cr3tvalue\"}" "const dbPass""word = \"$VAL\"" "authTok""en: abcd1234" \
              "refreshTok""en=abcd1234" "db_Pass""word=$VAL" "PGPASS""WORD=$VAL" "DBPass""word=$VAL" \
              "dbpass""word=$VAL" "MYSQLP""WD=$VAL" "SIM_PI""N=1234"; do
    check "$text"
    [ "$status" -eq 10 ] || { echo "missed: $text"; false; }
    [ "$output" = "SECRET assignment 1" ] || { echo "$text gave: $output"; false; }
  done
}

@test "a word that only ends or starts like a key is not an assignment" {
  check "spin = 1234 and topin=5678"
  [ "$output" = CLEAN ]
  check "secretary: Janet, tokens: 12345, passwords: abcd1234"
  [ "$output" = CLEAN ]
}

@test "common code and config with key words in them is not an assignment" {
  local text
  for text in "ids.map(token => token.id)" "token := lexer.Next()" "token_type: bearer" "token_count: 4096" \
              "token-limit: 1000" "secret-name: db-creds" "secret_ref: vault-path" \
              "api_key_header: X-Api-Key" "${PW}_policy: strict"; do
    check "$text"
    [ "$output" = CLEAN ] || { echo "flagged: $text ($output)"; false; }
  done
}

@test "a key whose suffix names metadata is not a secret" {
  local sfx
  for sfx in type count limit name ref header policy url uri file path dir expiry expires ttl timeout \
             length size prefix format mode scope endpoint enabled required rotation version kind label \
             field param algorithm hint min max env location provider source; do
    check "tok""en_$sfx: abcd1234"
    [ "$output" = CLEAN ] || { echo "flagged token_$sfx ($output)"; false; }
  done
}

@test "a value that is a plain word, not a secret, is skipped, and bypass is not pass" {
  local v
  for v in true false null none required optional enabled disabled REDACTED hidden masked changeme \
           xxxx '****' '....'; do
    check "$PW: $v"
    [ "$output" = CLEAN ] || { echo "flagged value $v ($output)"; false; }
    check "$PW: \"$v\","
    [ "$output" = CLEAN ] || { echo "flagged quoted value $v ($output)"; false; }
  done
  check "bypa""ss=1234 and pa""ss: true"
  [ "$output" = CLEAN ]
}

@test "the skips look at the key and the whole value, not inside the value" {
  local text
  for text in "$PW=Summer_min=2024" "tok""en=abc-env:x" "secr""et=a_name+b" "$PW=xxxxy1" "$PW: true1"; do
    check "$text"
    [ "$status" -eq 10 ] || { echo "skipped: $text ($output)"; false; }
    [ "$output" = "SECRET assignment 1" ] || { echo "$text gave: $output"; false; }
  done
}

@test "each pair of a connection or query string is checked on its own" {
  local text
  for text in "Server=db;Database=app;User Id=sa;$PW=$VAL;Encrypt=True;" "jdbc:postgresql://db/app?user=bob&$PW=$VAL&ssl=true" \
              "https://api.example.com/v1?access_tok""en=abcd1234efgh&debug=true" "$PW=$VAL,user_name=bob" \
              "secret_name=db,$PW=$VAL" "tok""en_type=bearer;tok""en=abcd1234" "secret_ref=x&secr""et=abcd1234"; do
    check "$text"
    [ "$status" -eq 10 ] || { echo "missed: $text ($output)"; false; }
    [ "$output" = "SECRET assignment 1" ] || { echo "$text gave: $output"; false; }
  done
}

@test "a line is reported when any of its matches is a secret" {
  check "tok""en_type: bearer, tok""en: abcd1234"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 1" ]
}

@test "a placeholder or a variable is not a secret, so the advice to write <token> works" {
  local text
  for text in "GITHUB_TOK""EN=<token>" "$PW: <$PW>" 'export API_KE''Y=$API_KEY' "$PW=\${DB_PASSWORD}"; do
    check "$text"
    [ "$output" = CLEAN ] || { echo "flagged: $text ($output)"; false; }
  done
}

@test "a line with two keys is one finding" {
  check "$KV_SAMPLE dbPass""word=$VAL"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 1" ]
}

@test "suffixes after a dot or glued, and every key word, are found" {
  local text
  for text in "secr""etKey: abcd1234" "jwtSecr""etKey: abcd1234" "SECR""ETKEY=abcd1234" "secr""et.key=abcd1234" \
              "jwt.secr""et.key: abcd1234" "$PW.prod=$VAL" "${PW}Hash: abcd1234" "tok""enValue=abcd1234" \
              "apiTok""enProd=abcd1234" "MYSQL_P""WD_PROD=$VAL" "MYSQL_P""WD := \"$VAL\"" "private_k""ey=abcd1234" \
              "privateK""ey: abcd1234" "pass""wd: $VAL" "apik""ey=abcd1234" "access_k""ey=abcd1234" \
              "x.authTok""en: abcd1234"; do
    check "$text"
    [ "$status" -eq 10 ] || { echo "missed: $text ($output)"; false; }
    [ "$output" = "SECRET assignment 1" ] || { echo "$text gave: $output"; false; }
  done
}

@test "a value of 3 characters is too short" {
  check "$PW: abc"
  [ "$output" = CLEAN ]
}

@test "every metadata part of the skip list is skipped, also quoted, glued and followed by more" {
  local list part
  list="$(sed -n "s/^A_META='(\(.*\))'$/\1/p" "$SCRIPT" | tr '|' ' ')"
  [ -n "$list" ] || { echo "A_META not found in the script"; false; }
  for part in $list; do
    check "tok""en_$part: abcd1234"
    [ "$output" = CLEAN ] || { echo "flagged token_$part ($output)"; false; }
  done
  for text in "\"tok""en_type\": \"bearer\"" "tok""enType: bearer" "TOK""EN_EXPIRY_SECONDS=3600" "access_tok""en_lifetime: 3600" \
              "pa""ss_rate: 0.95" "tok""en_type_v2: bearer" "API_TOK""EN_DEV_URL=https://example.com" \
              "next_page_tok""en: abcd1234" "nextPageTok""en: \"CAoQAA\"" "page_tok""en=abcd1234"; do
    check "$text"
    [ "$output" = CLEAN ] || { echo "flagged: $text ($output)"; false; }
  done
}

@test "code that uses a key word is not an assignment" {
  local text
  for text in "$PW: string;" "tok""en: string | null;" "readonly apiK""ey: string," \
              "def login($PW: str, tok""en: Optional[str] = None):" "tok""en: String!" "this.$PW = $PW;" \
              "self.tok""en = tok""en" "$PW = request.form['$PW']" "$PW = getpass.getpass()" \
              "const tok""en = await getToken();" "tok""en = jwt.encode(payload, key)" \
              "${PW}_hash = bcrypt.hashpw(pw, salt)" "$PW: !vault |" "$PW: ENC[AES256_GCM,data:abc]" \
              "$PW={$PW}" "$PW=%($PW)s" "$PW: {{$PW}}"; do
    check "$text"
    [ "$output" = CLEAN ] || { echo "flagged: $text ($output)"; false; }
  done
}

@test "a placeholder in a URL is not a credential" {
  local text
  for text in "$(printf '%s:%s%s:<%s>@db/app' postgres // user "$PW")" "$(printf '%s:%s%s:${DB_%s}@db/app' postgres // user PASSWORD)" \
              "$(printf '%s:%s${DB_USER}:${DB_%s}@db:5432/app' postgres // PASSWORD)" "$(printf '%s:%s%s:****@db/app' postgres // user)" \
              "$(printf '%s:%s{user}:{%s}@{host}/{db}' postgres // "$PW")" "$(printf '%s:%s${user}:${pass}@${host}' mongodb //)"; do
    check "$text"
    [ "$output" = CLEAN ] || { echo "flagged: $text ($output)"; false; }
  done
}

@test "near misses of the provider rules are not secrets" {
  local text
  for text in "-----BEGIN PRIVATE ""KEY BLOB-----" "XAKIA$(rep A 16)" "AKIA$(rep A 15)" "AKIA$(rep A 17)" "ghp_$(rep a 35)" \
              "github_pat_$(rep b 21)" "xoxb-$(rep 1 9)" "AIza$(rep c 34)" "mask-$(rep d 24)" "sk-$(rep d 19)" \
              "eyJ$(rep e 7).eyJ$(rep f 10).$(rep g 10)" "unbearer $(rep h 20)" "Bearer $(rep h 15)"; do
    check "$text"
    [ "$output" = CLEAN ] || { echo "flagged: $text ($output)"; false; }
  done
  check "-----BEGIN DSA ENCRYPTED PRIVATE ""KEY-----"
  [ "$output" = "SECRET private-key 1" ]
  check "x-sk-$(rep d 20)"
  [ "$output" = "SECRET llm-api-key 1" ]
}

@test "- reads stdin among the files" {
  printf 'one\n' > "$TMP/a"
  run bash -c 'printf "%s\n" "$1" | "$0" "$2" -' "$SCRIPT" "$KV_SAMPLE" "$TMP/a"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 2" ]
}

@test "the secret itself is never printed" {
  check "$KV_SAMPLE"
  [[ "$output" != *"$VAL"* ]] || false
}

@test "the line number counts over the whole input" {
  check "$(printf 'one\ntwo\n%s' "$KV_SAMPLE")"
  [ "$output" = "SECRET assignment 3" ]
}

@test "IPv4 is flagged only with --ipv4" {
  check "box at $IP today"
  [ "$output" = CLEAN ]
  check "box at $IP today" --ipv4
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET ipv4 1" ]
}

@test "an IPv4 at the end of a sentence is flagged" {
  check "the server is $IP_END." --ipv4
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET ipv4 1" ]
}

@test "a version number is not an IPv4" {
  check "release 1.2.3.4.5 and v10.0.1" --ipv4
  [ "$output" = CLEAN ]
}

@test "files are read in place of stdin" {
  printf 'clean\n' > "$TMP/a"
  printf 'tok%s: abcdef12\n' en > "$TMP/b"
  run "$SCRIPT" "$TMP/a" "$TMP/b"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 2" ]
}

@test "a file with no final newline does not join the next one" {
  printf 'end' > "$TMP/a"
  printf '%s\n' "$KV_SAMPLE" > "$TMP/b"
  run "$SCRIPT" "$TMP/a" "$TMP/b"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 2" ]
}

@test "a file ending in a NUL byte does not join the next one" {
  printf 'end\000' > "$TMP/a"
  printf '%s\n' "$KV_SAMPLE" > "$TMP/b"
  run "$SCRIPT" "$TMP/a" "$TMP/b"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 2" ]
}

@test "an empty file in the middle does not shift the line numbers" {
  printf 'one\n' > "$TMP/a"
  : > "$TMP/empty"
  printf '%s\n' "$KV_SAMPLE" > "$TMP/b"
  run "$SCRIPT" "$TMP/a" "$TMP/empty" "$TMP/b"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 2" ]
}

@test "piped inputs with no final newline do not join" {
  run bash -c 'printf "ENDX" | "$0" /dev/stdin <(printf "%s\n" "$1")' "$SCRIPT" "AKIA$(rep A 16)"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET aws-key 2" ]
  printf 'x AKIA%s\n' "$(rep A 16)" > "$TMP/aws"
  run bash -c '"$0" <(printf END) "$1"' "$SCRIPT" "$TMP/aws"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET aws-key 2" ]
}

@test "input from a process substitution is read" {
  run bash -c '"$0" <(printf "%s\n" "$1")' "$SCRIPT" "$KV_SAMPLE"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 1" ]
}

@test "a folder on stdin or as an argument is an error, never CLEAN" {
  run bash -c '"$0" < "$1"' "$SCRIPT" "$TMP"
  [ "$status" -eq 3 ]
  [[ "$output" == *"cannot read stdin"* ]] || false
  run "$SCRIPT" "$TMP"
  [ "$status" -eq 2 ]
}

@test "a grep that fails only on the ipv4 rule is a read error, not CLEAN" {
  local bin="$TMP/bin" real
  real="$(command -v grep)"
  mkdir -p "$bin"
  printf '#!/bin/sh\ncase "$*" in *"{1,3}"*) exit 2 ;; esac\nexec %s "$@"\n' "$real" > "$bin/grep"
  chmod +x "$bin/grep"
  PATH="$bin:$PATH" check "nothing to see" --ipv4
  [ "$status" -eq 3 ]
  PATH="$bin:$PATH" check "nothing to see"
  [ "$output" = CLEAN ]
}

@test "-h prints the usage, and -- lets a file start with a dash" {
  run "$SCRIPT" -h
  [ "$status" -eq 0 ]
  [[ "$output" == "Check a text for secrets"* ]] || false
  printf '%s\n' "$KV_SAMPLE" > "$TMP/-dash"
  run bash -c 'cd "$1" && "$0" -- -dash' "$SCRIPT" "$TMP"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 1" ]
}

@test "a failing read of an input is a read error, not CLEAN" {
  local bin="$TMP/bin" real
  real="$(command -v cat)"
  mkdir -p "$bin"
  printf '#!/bin/sh\ncase "$1" in /dev/stdin) exit 1 ;; esac\nexec %s "$@"\n' "$real" > "$bin/cat"
  chmod +x "$bin/cat"
  run bash -c 'printf "%s\n" "$1" | PATH="$2:$PATH" "$0" -' "$SCRIPT" "$KV_SAMPLE" "$bin"
  [ "$status" -eq 3 ]
  [[ "$output" == *"cannot read /dev/stdin"* ]] || false
}

@test "a failing grep is a read error, not CLEAN" {
  local bin="$TMP/bin"
  mkdir -p "$bin"
  printf '#!/bin/sh\nexit 2\n' > "$bin/grep"
  chmod +x "$bin/grep"
  PATH="$bin:$PATH" check "$KV_SAMPLE"
  [ "$status" -eq 3 ]
  [[ "$output" == *"grep failed (2)"* ]] || false
  [[ "$output" != *CLEAN* ]] || false
}

@test "input with bytes that are not UTF-8 is still scanned as text" {
  printf 'caf\351 %s\n\000 tail\n' "$KV_SAMPLE" > "$TMP/bin"
  local loc
  loc="$(utf8_locale)"
  [ -n "$loc" ] || skip "no UTF-8 locale on this machine"
  LC_ALL="$loc" run "$SCRIPT" "$TMP/bin"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 1" ]
}

@test "an unreadable file is a read error" {
  printf '%s\n' "$KV_SAMPLE" > "$TMP/locked"
  chmod 000 "$TMP/locked"
  if [ -r "$TMP/locked" ]; then skip "running as a user who can read any file (root)"; fi
  run "$SCRIPT" "$TMP/locked"
  chmod 600 "$TMP/locked"
  [ "$status" -eq 3 ]
  [[ "$output" == *"cannot read"* ]] || false
}

@test "a missing file or an unknown option is a usage error" {
  run "$SCRIPT" "$TMP/none"
  [ "$status" -eq 2 ]
  run "$SCRIPT" --nope
  [ "$status" -eq 2 ]
}

@test "big input on stdin does not break the pipe" {
  local i
  for i in $(seq 1 5000); do printf 'line %s of plain text to pass the pipe buffer\n' "$i"; done > "$TMP/big"
  printf '%s\n' "$KV_SAMPLE" >> "$TMP/big"
  run bash -c 'cat "$1" | "$0"' "$SCRIPT" "$TMP/big"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 5001" ]
}

@test "denylist: no file, no rule" {
  check "Acme Corp signed with Jane Roe"
  [ "$status" -eq 0 ]
  [ "$output" = CLEAN ]
}

@test "denylist: a phrase of the root's list is found, and never printed" {
  deny "Jane Roe" "acme"
  check "hello
signed by Jane Roe
plain line
the ACME team"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET denylist 2
SECRET denylist 4" ]
  [[ "$output" != *Jane* ]] || false
  [[ "$output" != *ACME* ]] || false
}

@test "denylist: SECRET_CHECK_DENYLIST wins over the root's list" {
  deny "acme"
  printf 'globex\n' > "$TMP/mine.txt"
  SECRET_CHECK_DENYLIST="$TMP/mine.txt" check "acme and globex"
  [ "$status" -eq 10 ]
  SECRET_CHECK_DENYLIST="$TMP/mine.txt" check "only acme"
  [ "$status" -eq 0 ]
  [ "$output" = CLEAN ]
}

@test "denylist: a SECRET_CHECK_DENYLIST that names no file is a usage error, checked before reading" {
  SECRET_CHECK_DENYLIST="$TMP/none.txt" run "$SCRIPT" "$TMP/also-none"
  [ "$status" -eq 2 ]
  [[ "$output" == *"SECRET_CHECK_DENYLIST names no file"* ]] || false
  [[ "$output" != *SECRET\ denylist* ]] || false
}

@test "denylist: a folder or an unreadable file is a read error, nothing checked" {
  mkdir -p "$ARNESS_ROOT/config/.secret-check/denylist.txt"
  check "anything"
  [ "$status" -eq 3 ]
  [[ "$output" == *"cannot read the denylist"* ]] || false
  rmdir "$ARNESS_ROOT/config/.secret-check/denylist.txt"
  deny "acme"
  chmod 000 "$ARNESS_ROOT/config/.secret-check/denylist.txt"
  if [ -r "$ARNESS_ROOT/config/.secret-check/denylist.txt" ]; then skip "running as root"; fi
  check "acme"
  chmod 600 "$ARNESS_ROOT/config/.secret-check/denylist.txt"
  [ "$status" -eq 3 ]
  [ "${lines[0]}" != CLEAN ]
}

@test "denylist: whole words only, with phrase edges that are not word characters" {
  deny "acme" "Mart" "a.b" "c++" "x_y"
  local cases
  cases="10|acme.
10|(acme)
10|ACME's
0|acmecorp
0|myacme
0|acme_corp
0|Martínez
0|Martí
10|Mart-x
0|axb
10|a.b
10|use c++ now
10|c++11
0|x_yz
10|x_y"
  while IFS='|' read -r want text; do
    check "$text"
    [ "$status" -eq "$want" ] || { echo "want $want for: $text, got $status $output"; false; }
  done <<<"$cases"
}

@test "denylist: case of ASCII letters and runs of white space do not matter" {
  deny "  jane   ROE  " "José"
  check "JANE	 roe"
  [ "$status" -eq 10 ]
  check "jane
roe"
  [ "$status" -eq 0 ]
  check "josé"
  [ "$status" -eq 10 ]
}

@test "denylist: comments, empty lines and CRLF line ends of the list" {
  printf '# a comment with acme\r\n\r\n   \r\nglobex\r\n' > "$TMP/crlf.txt"
  SECRET_CHECK_DENYLIST="$TMP/crlf.txt" check "# a comment with acme"
  [ "$status" -eq 0 ]
  SECRET_CHECK_DENYLIST="$TMP/crlf.txt" check "globex"
  [ "$status" -eq 10 ]
  printf '# only comments\n\n' > "$TMP/empty.txt"
  SECRET_CHECK_DENYLIST="$TMP/empty.txt" check "globex"
  [ "$status" -eq 0 ]
  [ "$output" = CLEAN ]
}

@test "denylist: one line per finding over several files, after the other rules" {
  deny "acme" "globex"
  printf 'acme and globex\nplain\n' > "$TMP/one"
  printf 'x\n%s globex\n' "$KV_SAMPLE" > "$TMP/two"
  run "$SCRIPT" "$TMP/one" "$TMP/two"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 4
SECRET denylist 1
SECRET denylist 4" ]
}

@test "denylist: with --ipv4 both rules report" {
  deny "acme"
  check "acme at $IP" --ipv4
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET ipv4 1
SECRET denylist 1" ]
}

@test "denylist: a NUL byte or a non-UTF-8 byte does not hide a phrase" {
  deny "acme"
  printf 'x\000acme\ncaf\351 acme\n' > "$TMP/bin"
  run "$SCRIPT" "$TMP/bin"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET denylist 1
SECRET denylist 2" ]
}

@test "denylist: the same result in a UTF-8 locale" {
  local loc
  loc="$(utf8_locale)"
  [ -n "$loc" ] || skip "no UTF-8 locale on this machine"
  deny "Mart" "acme"
  printf 'Martínez\nACME\n' > "$TMP/u"
  LC_ALL="$loc" run "$SCRIPT" "$TMP/u"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET denylist 2" ]
}

@test "denylist: the root is found from the script's own path, also through a link" {
  unset ARNESS_ROOT
  local root="$TMP/arness"
  mkdir -p "$root/skills/secret-check/scripts" "$root/config/.secret-check" "$root/.claude"
  cp "$SCRIPT" "$root/skills/secret-check/scripts/"
  ln -s ../skills "$root/.claude/skills"
  printf 'acme\n' > "$root/config/.secret-check/denylist.txt"
  run bash -c 'printf "acme\n" | "$0"' "$root/skills/secret-check/scripts/secret-check.sh"
  [ "$status" -eq 10 ]
  run bash -c 'printf "acme\n" | "$0"' "$root/.claude/skills/secret-check/scripts/secret-check.sh"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET denylist 1" ]
}

@test "denylist: Unicode spaces, quotes, dashes and a BOM count as spaces" {
  deny "acme" "Jane Roe"
  local t
  for t in 'ACME\342\200\231s' '\342\200\234acme\342\200\235' '\302\253acme\302\273' '\342\200\224acme' \
           'Jane\302\240Roe' 'Jane\342\200\257Roe' '\357\273\277acme'; do
    printf "$t\n" > "$TMP/u"
    run "$SCRIPT" "$TMP/u"
    [ "$status" -eq 10 ] || { echo "missed: $t"; false; }
  done
  printf '\357\273\277globex\nother\n' > "$TMP/bom.txt"
  SECRET_CHECK_DENYLIST="$TMP/bom.txt" check "globex"
  [ "$status" -eq 10 ]
}

@test "denylist: ASCII and Unicode quotes and dashes are the same phrase" {
  printf '%s\n' "O'Brien" 'Jean-Luc' 'Ann`s' 'Big "Co"' > "$TMP/q.txt"
  printf 'Mc\342\200\231Kay\nAl\342\200\224Bo\n' >> "$TMP/q.txt"
  local t
  for t in 'O\342\200\231Brien' 'o\342\200\230brien' "O'Brien" 'O brien' 'Jean\342\200\220Luc' 'Jean\342\200\223Luc' \
           'jean-luc' 'jean luc' "ann's" 'Ann\342\200\231s' 'big \342\200\234co\342\200\235' "big 'co'" "big co" \
           "McKay's McKay Mc'Kay" 'Al-Bo' 'al bo'; do
    printf "$t\n" > "$TMP/u"
    SECRET_CHECK_DENYLIST="$TMP/q.txt" run "$SCRIPT" "$TMP/u"
    [ "$status" -eq 10 ] || { echo "missed: $t"; false; }
  done
  for t in "OBrien" "JeanLuc" "xjean-luc" "jean-lucx" "AlBo"; do
    printf '%s\n' "$t" > "$TMP/u"
    SECRET_CHECK_DENYLIST="$TMP/q.txt" run "$SCRIPT" "$TMP/u"
    [ "$status" -eq 0 ] || { echo "false hit: $t"; false; }
  done
}

@test "denylist: phrases with regex characters match literally, overlapping ones too" {
  deny ".net" "ab ab" 'a\b' "^x" "[y]" "c++" "acme" "éclair" "  Jane   Roe  "
  local cases
  cases='10|asp.net
0|aspxnet
0|asp.netx
0|xc++
10|x [acme] y
0|xéclair
10|éclair
10|(Jane Roe)
10|xab ab ab
10|x a\b y
0|x ab y
10|z ^x z
10|q[y]q
0|qyq'
  while IFS='|' read -r want text; do
    check "$text"
    [ "$status" -eq "$want" ] || { echo "want $want for: $text, got $status $output"; false; }
  done <<<"$cases"
}

@test "denylist: a broken link, a pipe or a device as the list is a read error" {
  ln -s "$TMP/none" "$TMP/broken"
  SECRET_CHECK_DENYLIST="$TMP/broken" check "x"
  [ "$status" -eq 3 ]
  mkdir -p "$ARNESS_ROOT/config/.secret-check"
  ln -s "$TMP/none" "$ARNESS_ROOT/config/.secret-check/denylist.txt"
  check "x"
  [ "$status" -eq 3 ]
  mkfifo "$TMP/fifo"
  SECRET_CHECK_DENYLIST="$TMP/fifo" check "x"
  [ "$status" -eq 3 ]
  local dev=/dev/stdin
  SECRET_CHECK_DENYLIST="$dev" check "x"
  [ "$status" -eq 3 ]
}

@test "denylist: an empty SECRET_CHECK_DENYLIST uses the root's list, --no-denylist skips any" {
  deny "acme"
  SECRET_CHECK_DENYLIST="" check "acme"
  [ "$status" -eq 10 ]
  check "acme" --no-denylist
  [ "$status" -eq 0 ]
  [ "$output" = CLEAN ]
  SECRET_CHECK_DENYLIST="$TMP/none.txt" check "acme" --no-denylist
  [ "$status" -eq 0 ]
  check "$KV_SAMPLE acme" --no-denylist
  [ "$output" = "SECRET assignment 1" ]
}

@test "denylist: a relative list path and CDPATH do not lose the list" {
  unset ARNESS_ROOT
  local root="$TMP/arness"
  mkdir -p "$root/skills/secret-check/scripts" "$root/config/.secret-check"
  cp "$SCRIPT" "$root/skills/secret-check/scripts/"
  printf 'acme\n' > "$root/config/.secret-check/denylist.txt"
  run bash -c 'cd "$0" && printf "acme\n" | CDPATH=.:/tmp bash skills/secret-check/scripts/secret-check.sh' "$root"
  [ "$status" -eq 10 ]
  printf 'globex\n' > "$TMP/-"
  run bash -c 'cd "$0" && printf "globex\n" | SECRET_CHECK_DENYLIST="$2" "$1"' "$TMP" "$SCRIPT" -
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET denylist 1" ]
}

@test "denylist: a long line and a long list stay fast" {
  local start=$SECONDS
  awk 'BEGIN { for (i = 0; i < 20000; i++) printf "acmex "; print "acme" }' > "$TMP/long"
  awk 'BEGIN { for (i = 0; i < 300; i++) print "name" i " surname" i; print "acme" }' > "$TMP/many.txt"
  SECRET_CHECK_DENYLIST="$TMP/many.txt" run "$SCRIPT" "$TMP/long"
  [ "$status" -eq 10 ]
  awk 'BEGIN { for (i = 0; i < 3000; i++) print "plain line " i; print "x name299 surname299" }' > "$TMP/txt"
  SECRET_CHECK_DENYLIST="$TMP/many.txt" run "$SCRIPT" "$TMP/txt"
  [ "$output" = "SECRET denylist 3001" ]
  [ $((SECONDS - start)) -lt 30 ] || { echo "took $((SECONDS - start)) s"; false; }
}

@test "denylist: a list with no phrase reads all the input, so a big one is CLEAN, not a broken pipe" {
  printf '# only comments\n\n' > "$TMP/empty.txt"
  awk 'BEGIN { for (i = 0; i < 20000; i++) print "plain line " i }' > "$TMP/big"
  SECRET_CHECK_DENYLIST="$TMP/empty.txt" run "$SCRIPT" "$TMP/big"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = CLEAN ]
}

@test "denylist: a line that two kinds of phrase match is reported once" {
  deny "acme" "c++" ".net"
  check "acme c++ .net"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET denylist 1" ]
}

@test "denylist: awk failing is a read error, never CLEAN" {
  deny "acme"
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\nexit 2\n' > "$TMP/bin/awk"
  chmod +x "$TMP/bin/awk"
  PATH="$TMP/bin:$PATH" check "plain text"
  [ "$status" -eq 3 ]
  [[ "$output" == *"could not be read"* ]] || false
}

@test "this test file holds no secret of its own" {
  run "$SCRIPT" --ipv4 "$BATS_TEST_FILENAME"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}
