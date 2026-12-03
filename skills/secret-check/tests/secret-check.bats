#!/usr/bin/env bats
# Unit tests for skills/secret-check/scripts/secret-check.sh.
# The fake secrets are built at run time so this file holds none that a scanner would flag.

SKILL_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
SCRIPT="$SKILL_DIR/scripts/secret-check.sh"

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
  cases="private-key|-----BEGIN RSA PRIVATE KEY-----
aws-key|key AKIA$(rep A 16) here
github-token|ghp_$(rep a 36)
github-token|github_pat_$(rep b 22)
slack-token|xoxb-$(rep 1 12)
google-api-key|AIza$(rep c 35)
llm-api-key|sk-ant-$(rep d 24)
jwt|eyJ$(rep e 10).eyJ$(rep f 10).$(rep g 10)
bearer-token|Authorization: Bearer $(rep h 20)
url-credentials|https://user:pass@example.com/repo
assignment|password=hunter22
assignment|API_KEY: abcd1234
assignment|pin = 1234"
  while IFS='|' read -r rule text; do
    check "$text"
    [ "$status" -eq 10 ] || { echo "missed $rule: $text"; false; }
    [[ "$output" == "SECRET $rule 1"* ]] || { echo "$rule gave: $output"; false; }
  done <<<"$cases"
}

@test "the secret itself is never printed" {
  check "password=hunter22"
  [[ "$output" != *hunter22* ]] || false
}

@test "the line number counts over the whole input" {
  check "$(printf 'one\ntwo\npassword=hunter22')"
  [ "$output" = "SECRET assignment 3" ]
}

@test "IPv4 is flagged only with --ipv4" {
  check "box at 192.168.1.20 today"
  [ "$output" = CLEAN ]
  check "box at 192.168.1.20 today" --ipv4
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET ipv4 1" ]
}

@test "a version number is not an IPv4" {
  check "release 1.2.3.4.5 and v10.0.1" --ipv4
  [ "$output" = CLEAN ]
}

@test "files are read in place of stdin" {
  printf 'clean\n' > "$TMP/a"
  printf 'token: abcdef12\n' > "$TMP/b"
  run "$SCRIPT" "$TMP/a" "$TMP/b"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 2" ]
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
  printf 'password=hunter22\n' >> "$TMP/big"
  run "$SCRIPT" "$TMP/big"
  [ "$status" -eq 10 ]
  [ "$output" = "SECRET assignment 5001" ]
}
