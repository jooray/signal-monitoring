#!/bin/bash
# Tests of the engine with fake messengers and checks. No network, nothing is sent.
cd "$(dirname "$0")" || exit 1
SCRIPT="$PWD/signal-monitoring.sh"
export WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK" SIGNAL_MONITORING_DIR="$WORK/state"
mkdir "$SIGNAL_MONITORING_DIR"
failures=0

# argument: contents of the checks function, $2 = more configuration
function run {
    cat >"$WORK/state/config.sh" <<CONF
NOTIFIERS="one two"
NOTIFY_RETRY_DELAY=0
function notify_one { echo "\$1" >>"\$WORK/one"; }
function notify_two { echo "\$1" >>"\$WORK/two"; }
$2
function checks {
$1
}
CONF
    : >"$WORK/one"
    : >"$WORK/two"
    bash "$SCRIPT"
}

function expect { # description expected actual
    if [ "$2" = "$3" ]; then
        echo "ok    $1"
    else
        echo "FAIL  $1: expected '$2', got '$3'"
        failures=$((failures + 1))
    fi
}
# The first three words of every message, or of every line of it
function sent { awk '{printf "%s|", $1 (NF > 1 ? " " $2 " " $3 : "")}' "$WORK/${1:-one}"; }
function age { touch -t 202001010000 "$WORK/state/$1"; }

run 'check_script svc true'
expect "a passing check is silent" "" "$(sent)"

run 'attempts 3 0 check_script svc false'
expect "a failure is reported once after all the attempts" "❌ svc DOWN:|" "$(sent)"
expect "every messenger gets it" "$(sent)" "$(sent two)"

run 'check_script svc false'
expect "a repeated failure is silent" "" "$(sent)"

run 'check_script svc sh -c "exit 75"'
expect "not knowing does not end a failure" "" "$(sent)"

age svc-error
run 'check_script svc false'
expect "a reminder comes after REMIND_MINUTES" "❌ svc DOWN:|" "$(sent)"

run 'check_script svc true'
expect "recovery is reported" "✅ svc UP:|" "$(sent)"
run 'check_script svc true'
expect "recovery is reported once" "" "$(sent)"

run 'attempts 2 0 check_script rpc sh -c "exit 75"'
expect "exit code 75 is silent" "" "$(sent)"
echo $(($(date +%s) - 4 * 3600)) >"$WORK/state/rpc-unknown"
run 'attempts 2 0 check_script rpc sh -c "exit 75"'
expect "exit code 75 for hours is reported" "❓ rpc: the|" "$(sent)"
run 'check_script rpc sh -c "exit 75"'
expect "and it is reported once" "" "$(sent)"
run 'check_script rpc true'
expect "recovery from it is reported" "✅ rpc UP:|" "$(sent)"
run 'check_script rpc sh -c "exit 75"'
run 'check_script rpc true'
expect "a short outage leaves no trace" "" "$(sent)$(ls "$WORK/state" | grep rpc)"

run 'check_script svc false' 'function notify_one { return 1; }'
expect "a broken messenger does not stop the other one" "❌ svc DOWN:|" "$(sent two)"
run 'check_script svc true'
run 'check_script svc false' 'function notify_one { return 1; }; function notify_two { return 1; }'
run 'check_script svc false'
expect "a message nobody got is sent on the next run" "❌ svc DOWN:|" "$(sent)"
run 'check_script svc true'

run 'check_script svc false' 'function notify_one { echo "$MESSAGE_ID" >>"$WORK/one"; [ $(wc -l <"$WORK/one") -ge 3 ]; }'
expect "retries keep the same message id" "3 1" "$(wc -l <"$WORK/one" | tr -d ' ') $(sort -u "$WORK/one" | grep -c -- -)"
run 'check_script svc true'

run 'for i in 1 2 3; do in_background check_script "p$i" false; done' \
    'function notify_one { echo start >>"$WORK/one"; sleep 0.3; echo stop >>"$WORK/one"; }'
if command -v flock >/dev/null 2>&1; then
    expect "one messenger sends one message at a time" "start|stop|start|stop|start|stop|" "$(sent)"
fi

run 'in_background check_script slow sleep 2; check_script fast sh -c "date +%s >$WORK/fast"; date +%s >$WORK/checked'
expect "a slow check does not hold up the others" "yes" "$([ $(($(date +%s) - $(cat "$WORK/fast"))) -ge 1 ] && echo yes)"

if command -v timeout >/dev/null 2>&1; then
    run 'check_script hangs sleep 30' 'CHECK_TIMEOUT=1'
    expect "a check that hangs is killed" "❌ hangs DOWN:|" "$(sent)"
fi

expect "test says how each messenger did" "one: sent|two: sent|" "$(bash "$SCRIPT" test hello | tr '\n' '|')"
sed -i.bak 's/^NOTIFIERS=.*/NOTIFIERS="one pigeon"/' "$WORK/state/config.sh"
bash "$SCRIPT" 2>/dev/null
expect "an unknown messenger is an error" "1" "$?"

# Without HOME it has to find the real home directory. Only the part before MAIN is run.
real_home=$(env -u HOME bash -c 'echo ~')
expect "it works without HOME" "$real_home/.signal-monitoring" \
    "$(env -u HOME -u SIGNAL_MONITORING_DIR SIGNAL_MONITORING_CONFIG=/nonexistent bash -c \
        "source <(sed '/^##### MAIN/,\$d' '$SCRIPT'); echo \$STATE_DIR")"

[ "$failures" = 0 ] && echo "All passed" || { echo "$failures failed"; exit 1; }
