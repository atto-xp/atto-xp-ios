#!/usr/bin/env bash
# The to-do app keeps its list from one start to the next, also when iOS ends it in the middle
# of a change, and it never writes over a file that it can't read.
# Needs a booted simulator, AXP_SIM_UDID, and the app that build-sim.sh built: its .app folder.
set -euo pipefail
device="${AXP_SIM_UDID:?}" bundle="${1:?usage: todo_save_test.sh APP_FOLDER}" app=org.attoxp.todo
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xcrun simctl uninstall "$device" "$app"
xcrun simctl install "$device" "$bundle"
file="$(xcrun simctl get_app_container "$device" "$app" data)/Library/Application Support/todos.txt"
fail() { echo "TODO_SAVE_TEST FAIL: $*" >&2; cat "$file" >&2; exit 1; }
start() { # the number of a script in the app's smoke.c
  SIMCTL_CHILD_AXP_SMOKE="$1" xcrun simctl launch --terminate-running-process --console-pty "$device" "$app" > "$out/log" 2>&1 &
}
passes() {
  start "$1"
  for _ in $(seq 1 600); do grep -q AXP_SMOKE "$out/log" && break; sleep 0.2; done
  echo "start $1: $(grep AXP_SMOKE "$out/log" || echo no result)"
  grep -q 'AXP_SMOKE PASS' "$out/log" || fail "start $1"
  xcrun simctl terminate "$device" "$app" 2>/dev/null || true
}
file_is() { printf "$1" | cmp - "$file" || fail "wrong file"; }

passes 1
passes 2
passes 3
file_is 'to-dos 1\n1\tMilk 牛\n0\tEggs\n'

# While the first script adds one to-do after another, the file is always a whole list.
rm "$file"
start 1
for _ in $(seq 1 600); do [ "$(grep -c More "$file" 2>/dev/null)" -ge 5 ] 2>/dev/null && break; sleep 0.05; done
xcrun simctl terminate "$device" "$app"
echo "ended with $(grep -c More "$file") added"
[ "$(head -1 "$file")" = 'to-dos 1' ] && [ "$(grep -c More "$file")" -ge 5 ] || fail "not saved"
! tail -n +2 "$file" | grep -qvE "^[01]$(printf '\t')(Last|More)$" || fail "half a to-do"

echo 'not a list' > "$file"
passes 4
file_is 'not a list\n'
echo 'TODO_SAVE_TEST PASS'
