#!/bin/bash
#
# signal-monitoring: simple server monitoring that writes to your messenger.
# https://github.com/jooray/signal-monitoring
#
# There is nothing to edit here. Messengers and checks are set up in
# ~/.signal-monitoring/config.sh, start with a copy of config.example.sh.
#
#   signal-monitoring.sh              run the checks (this goes to cron)
#   signal-monitoring.sh test [text]  send a test message through every messenger

# Some task schedulers (Synology DSM) do not set HOME. An unset HOME makes ~ come from
# the user database.
if [ -z "${HOME}" ]; then
    unset HOME
    HOME=~
fi
export HOME

STATE_DIR="${SIGNAL_MONITORING_DIR:-$HOME/.signal-monitoring}"
CONFIG="${SIGNAL_MONITORING_CONFIG:-$STATE_DIR/config.sh}"

##### DEFAULTS, all of them can be changed in the config

# Which messengers to use, separated by spaces: signal matrix lxmf simplex
# whitenoise, or your own (see notify_* below). Every one of them gets everything.
NOTIFIERS=""

NOTIFY_ATTEMPTS=3        # tries per messenger and message
NOTIFY_RETRY_DELAY=20    # seconds between them
NOTIFY_TIMEOUT=60        # seconds before a messenger that hangs is killed
LXMF_TIMEOUT=300         # the same for LXMF, finding a way through the mesh takes time

REMIND_MINUTES=60            # repeat the message this often while a check is failing
UNKNOWN_ALERT_MINUTES=180    # a check that cannot find out: say so after this long
UNKNOWN_REMIND_MINUTES=1440  # and repeat it this often
CHECK_TIMEOUT=240            # seconds before a check that hangs is killed

SIMPLEX_WAIT=10
WHITENOISE_COMMAND="wn-msg"

export LC_ALL="en_US.UTF-8" # This makes emojis work - an UTF-8 locale

##### MESSENGERS
#
# notify_NAME gets the text as its only argument and returns 0 if it was sent.
# Define your own in the config and add NAME to NOTIFIERS.
# MESSAGE_ID is a UUID that stays the same when a message is sent again, for
# messengers that can recognize a duplicate.

function notify_signal {
    limited "$NOTIFY_TIMEOUT" signal-cli -a "${SIGNAL_USER}" send "${NOTIFY_NUMBER}" -m "$1"
}

function notify_matrix {
    # It reads stdin and would wait forever if it was left open, see deliver
    limited "$NOTIFY_TIMEOUT" "${MATRIX_COMMANDER:-matrix-commander}" --log-level ERROR -m "$1"
}

function notify_lxmf {
    printf '%s\n' "$1" | limited "$LXMF_TIMEOUT" LXMF-NotifyBot.py "${LXMF_DESTINATION}" "${LXMF_NAME}" "${LXMF_PROPAGATION}"
}

function notify_simplex {
    limited "$NOTIFY_TIMEOUT" simplex-chat -e "${SIMPLEX_DESTINATION} $1" -t "${SIMPLEX_WAIT}"
}

function notify_whitenoise {
    limited "$NOTIFY_TIMEOUT" "${WHITENOISE_COMMAND}" ${MESSAGE_ID:+--idempotency-key "$MESSAGE_ID"} "$1"
}

##### ENGINE

function log {
    echo "$(date "+%Y-%m-%d %H:%M:%S:") $1" >>"$STATE_DIR/log"
}

# arguments: seconds command arguments
# Runs a command with a time limit. Functions and systems without timeout(1) go without.
function limited {
    local seconds="$1"
    shift
    if [ "$(type -t "$1")" = "file" ] && command -v timeout >/dev/null 2>&1; then
        timeout -k 5 "$seconds" "$@"
    else
        "$@"
    fi
}

function new_uuid {
    cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen 2>/dev/null
}

# arguments: messenger text
# Sends through one messenger, with retries. One message at a time: simplex-chat, for
# example, loses messages when two copies of it share the database.
function deliver {
    local name="$1" text="$2" attempt output
    (
        if command -v flock >/dev/null 2>&1; then flock -w 300 9; fi
        for attempt in $(seq 1 "${NOTIFY_ATTEMPTS}"); do
            if output=$("notify_${name}" "${text}" 2>&1 </dev/null 9>&-); then
                log "sent through ${name}"
                exit 0
            fi
            log "sending through ${name} failed (attempt ${attempt}): ${output}"
            if [ "${attempt}" != "${NOTIFY_ATTEMPTS}" ]; then sleep "${NOTIFY_RETRY_DELAY}"; fi
        done
        exit 1
    ) 9>"$STATE_DIR/notify-${name}.lock"
}

# arguments: text
# Sends to all the messengers at once. Returns 0 if at least one of them worked.
function notify {
    local text="$1" name pids="" pid result=1 MESSAGE_ID
    MESSAGE_ID=$(new_uuid)
    log "Sending notification ${text}"
    for name in ${NOTIFIERS}; do
        deliver "${name}" "${text}" &
        pids="${pids} $!"
    done
    for pid in ${pids}; do
        if wait "${pid}"; then result=0; fi
    done
    return ${result}
}

# arguments: file minutes
function younger_than {
    [ -n "$(find "$1" -mmin "-$2" 2>/dev/null)" ]
}

# notify_on_failures=0 means that attempts will try again, so do not say anything yet
notify_on_failures=1

# arguments: check_name description
function check_passed {
    local check_name="$1" description="$2"
    log "check_passed ${check_name} ${description}"

    if [ -f "${check_name}-error" ] || [ -f "${check_name}-unknown-notified" ]; then
        # If nobody could be told, keep the file and try again on the next run
        notify "✅ ${description}" && rm -f "${check_name}-error" "${check_name}-unknown-notified"
    fi
    rm -f "${check_name}-unknown"
    return 0
}

# arguments: check_name description
function check_failed {
    local check_name="$1" description="$2"
    log "check_failed ${check_name} ${description}"
    rm -f "${check_name}-unknown" "${check_name}-unknown-notified"

    if [ -s "${check_name}-error" ] && younger_than "${check_name}-error" "${REMIND_MINUTES}"; then
        return 1 # already told
    fi
    if [ "${notify_on_failures}" != 1 ]; then
        log "check_failed notification not sent, will retry first"
        return 1
    fi
    # Written first, so that the next run knows about it even if sending is slow.
    # If nobody could be told, forget it and try again on the next run.
    echo "${description}" >"${check_name}-error"
    notify "❌ ${description}" || rm -f "${check_name}-error"
    return 1
}

# arguments: check_name description
# The check could not find out. That says nothing about the service, so an earlier
# failure stays as it was, and there is a message only if this goes on for too long.
function check_unknown {
    local check_name="$1" description="$2" since minutes
    log "check_unknown ${check_name} ${description}"

    if [ ! -s "${check_name}-unknown" ]; then date +%s >"${check_name}-unknown"; fi
    since=$(cat "${check_name}-unknown")
    minutes=$((($(date +%s) - since) / 60))

    if [ "${notify_on_failures}" = 1 ] && [ "${minutes}" -ge "${UNKNOWN_ALERT_MINUTES}" ] &&
        ! younger_than "${check_name}-unknown-notified" "${UNKNOWN_REMIND_MINUTES}"; then
        notify "❓ ${check_name}: the check has not worked for $((minutes / 60)) h $((minutes % 60)) min, the state is unknown. ${description}" &&
            echo "${description}" >"${check_name}-unknown-notified"
    fi
    return 1
}

# arguments: number_of_attempts sleep_time check check_arguments
# example: attempts 3 60 check_ping my-first.server.com
function attempts {
    local number_of_attempts="$1" sleep_time="$2" attempt
    shift 2

    for attempt in $(seq 1 "${number_of_attempts}"); do
        if [ "${attempt}" = "${number_of_attempts}" ]; then
            notify_on_failures=1
        else
            notify_on_failures=0
        fi

        if "$@"; then
            notify_on_failures=1
            return 0
        fi
        if [ "${notify_on_failures}" != 1 ]; then
            log "Will retry in ${sleep_time}s"
            sleep "${sleep_time}"
        fi
    done
    return 1
}

# arguments: check check_arguments
# Runs a check without holding up the ones after it.
# example: in_background attempts 3 60 check_ping my-first.server.com
function in_background {
    "$@" &
}

##### CHECKS

# argument: hostname
function check_ping {
    local server="$1"
    if limited 60 ping -c 5 -q "$server" >/dev/null 2>&1; then
        check_passed "${server}-ping" "${server} ping is up"
    else
        check_failed "${server}-ping" "${server} ping is not responding"
    fi
}

# arguments: check_name url content_to_look_for
# Wants HTTP 200 and the text. The text alone is not enough, an error page or an
# old copy from a cache can contain it too.
function check_url {
    local check_name="$1" url="$2" content_to_look_for="$3" response code body
    response=$(curl -sL --max-time 25 -w '\n%{http_code}' "${url}" 2>/dev/null)
    code="${response##*$'\n'}"
    body="${response%$'\n'*}"

    if [ "${code}" != "200" ]; then
        check_failed "${check_name}-url" "${check_name} DOWN: ${url} returned HTTP ${code}"
    elif grep -q -- "${content_to_look_for}" <<<"${body}"; then
        check_passed "${check_name}-url" "${check_name} UP: ${url} returns 200 and contains ${content_to_look_for}"
    else
        check_failed "${check_name}-url" "${check_name} DOWN: ${url} does not contain ${content_to_look_for}"
    fi
}

# arguments: check_name command arguments
# Exit code 0 = passed, 75 = could not find out (EX_TEMPFAIL), anything else = failed.
# warning: no sanitization
function check_script {
    local check_name="$1" output code
    shift
    output=$(limited "${CHECK_TIMEOUT}" "$@" 2>&1 </dev/null)
    code=$?
    case ${code} in
    0) check_passed "${check_name}" "${check_name} UP: ${output}" ;;
    75) check_unknown "${check_name}" "${output}" ;;
    124 | 137) check_failed "${check_name}" "${check_name} DOWN: did not finish in ${CHECK_TIMEOUT}s ${output}" ;;
    *) check_failed "${check_name}" "${check_name} DOWN: ${output}" ;;
    esac
}

# arguments: username hostname port
function check_ssh {
    local username="$1" hostname="$2" port="${3:-22}" status name
    name="${username}-${hostname}-${port}-ssh"
    status=$(limited 60 ssh -o BatchMode=yes -o ConnectTimeout=5 "${username}@${hostname}" -p "${port}" echo ssh_connection_ok 2>&1 </dev/null)

    if [[ "${status}" == "ssh_connection_ok" ]]; then
        check_passed "${name}" "${username}@${hostname}:${port} SSH is up"
    elif [[ "${status}" == *"Permission denied"* ]]; then
        check_failed "${name}" "${username}@${hostname}:${port} SSH returned permission denied: ${status}"
    else
        check_failed "${name}" "${username}@${hostname}:${port} SSH is down: ${status}"
    fi
}

##### MAIN

mkdir -p "$STATE_DIR" && cd "$STATE_DIR" || exit 1

if [ ! -r "${CONFIG}" ]; then
    echo "No config found at ${CONFIG}, copy config.example.sh there and edit it." >&2
    exit 1
fi
. "${CONFIG}"

if [ -z "${NOTIFIERS}" ]; then
    echo "NOTIFIERS is empty in ${CONFIG}, there is nowhere to send messages." >&2
    exit 1
fi
for name in ${NOTIFIERS}; do
    if [ "$(type -t "notify_${name}")" != "function" ]; then
        echo "Unknown messenger ${name} in NOTIFIERS: there is no function notify_${name}." >&2
        exit 1
    fi
done

case "${1:-run}" in
run)
    if [ "$(type -t checks)" != "function" ]; then
        echo "There is no function called checks in ${CONFIG}." >&2
        exit 1
    fi
    checks
    wait
    ;;
test)
    shift
    MESSAGE_ID=$(new_uuid)
    failed=0
    for name in ${NOTIFIERS}; do
        if deliver "${name}" "${*:-✅ Test message from $(uname -n), notifications work 👌}"; then
            echo "${name}: sent"
        else
            echo "${name}: FAILED, see ${STATE_DIR}/log"
            failed=1
        fi
    done
    exit ${failed}
    ;;
*)
    echo "Usage: $0 [run | test [text]]" >&2
    exit 2
    ;;
esac
