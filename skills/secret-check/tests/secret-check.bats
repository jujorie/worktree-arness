#!/usr/bin/env bats
# Unit tests for skills/secret-check/scripts/secret-check.sh.
# Every fake secret is built at run time (split words, repeated characters), so this file holds
# none: scanning it with secret-check gives CLEAN (last test).

SKILL_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
SCRIPT="$SKILL_DIR/scripts/secret-check.sh"

# Split so that no line of this file is a secret by itself.
PW="pass""word"
VAL="hunter""22"
SECRET_KV="$PW=$VAL"
IP="192.168.1"".20"
IP_END="10.0.0"".1"

setup() { TMP="$(mktemp -d)"; }
teardown() { rm -rf "$TMP"; }

# check <text> [options]: run the script with <text> on stdin.
check() {
  local text="$1"
  shift
  run bash -c 'printf "%s\n" "$1" | "$0" "${@:2}"' "$SCRIPT" "$text" "$@"
}

rep() { printf "%${2}s" "" | tr ' ' "$1"; }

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
assignment|$SECRET_KV
assignment|API_""KEY: abcd1234
assignment|pi""n = 1234"
  while IFS='|' read -r rule text; do
    check "$text"
    [ "$status" -eq 10 ] || { echo "missed $rule: $text"; false; }
    [[ "$output" == "SECRET $rule 1"* ]] || { echo "$rule gave: $output"; false; }
  done <<<"$cases"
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

@test "assignment finds camelCase keys, and reports a line once" {
  local text
  for text in "{\"clientSecr""et\": \"s3cr3tvalue\"}" "const dbPass""word = \"$VAL\"" "authTok""en: abcd1234" \
              "refreshTok""en=abcd1234" "db_Pass""word=$VAL"; do
    check "$text"
    [ "$status" -eq 10 ] || { echo "missed: $text"; false; }
    [ "$output" = "SECRET assignment 1" ] || { echo "$text gave: $output"; false; }
  done
}

@test "a word that only ends like a key is not an assignment" {
  check "spin = 1234 and topin=5678"
  [ "$output" = CLEAN ]
}

@test "the secret itself is never printed" {
  check "$SECRET_KV"
  [[ "$output" != *"$VAL"* ]] || false
}

@test "the line number counts over the whole input" {
  check "$(printf 'one\ntwo\n%s' "$SECRET_KV")"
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
  printf '%s\n' "$SECRET_KV" > "$TMP/b"
  run "$SCRIPT" "$TMP/a" "$TMP/b"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 2" ]
}

@test "input with bytes that are not UTF-8 is still scanned as text" {
  printf 'caf\351 %s\n\000 tail\n' "$SECRET_KV" > "$TMP/bin"
  LC_ALL=en_US.UTF-8 run "$SCRIPT" "$TMP/bin"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 1" ]
}

@test "an unreadable file is a read error" {
  printf '%s\n' "$SECRET_KV" > "$TMP/locked"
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

@test "big input does not break the pipe" {
  local i
  for i in $(seq 1 5000); do printf 'line %s of plain text to pass the pipe buffer\n' "$i"; done > "$TMP/big"
  printf '%s\n' "$SECRET_KV" >> "$TMP/big"
  run "$SCRIPT" "$TMP/big"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 5001" ]
}

@test "this test file holds no secret of its own" {
  run "$SCRIPT" --ipv4 "$BATS_TEST_FILENAME"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}
