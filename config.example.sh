# Configuration of signal-monitoring. Copy it to ~/.signal-monitoring/config.sh and edit.
# It is a normal bash script, so quote values that have spaces in them.

# If you need to add something to path:
#PATH=$PATH:/path/to/java/bin:/path/to/signal-cli/bin
# In some cases signal-cli needs an explicit JAVA_HOME:
#export JAVA_HOME=/var/packages/Java8/target/j2sdk-image/jre

##### MESSENGERS

# Everything goes to all the messengers on this list. Two are better than one, if one of
# them has an outage or logs you out, you still get the message.
# Available: signal matrix lxmf simplex whitenoise
NOTIFIERS="signal simplex"

### signal
# the sending account and the recipient, phone numbers in international format
SIGNAL_USER="+1123123123123"
NOTIFY_NUMBER="+132132132132"

### simplex
# Someone or a group you are already connected to, @ for users and # for groups
SIMPLEX_DESTINATION="@nickname"
# How long to wait for the message to reach the relay, in seconds.
# See https://github.com/simplex-chat/simplex-chat/issues/5196
SIMPLEX_WAIT=10

### whitenoise
# If wn-msg is not in PATH:
#WHITENOISE_COMMAND="$HOME/.local/bin/wn-msg"

### matrix
# If matrix-commander is not in PATH:
#MATRIX_COMMANDER="$HOME/.venvs/matrix-commander/bin/matrix-commander"

### lxmf (Reticulum, Sideband)
LXMF_DESTINATION="12312312312312312312312312312312"
LXMF_NAME="LXMF bot signal-monitoring"
# propagation node (optional)
LXMF_PROPAGATION="32112312312312312312312312312312"

### Your own messenger
# Write a function called notify_NAME that gets the text as $1 and returns 0 if it was
# sent, and add NAME to NOTIFIERS. For example https://ntfy.sh:
#function notify_ntfy {
#    curl -fsS --max-time 30 -d "$1" https://ntfy.sh/my-secret-topic
#}

##### TIMING (these are the defaults)

#REMIND_MINUTES=60           # repeat the message this often while a check is failing
#UNKNOWN_ALERT_MINUTES=180   # a check that cannot find out: say so after this long
#CHECK_TIMEOUT=240           # seconds before a check_script that hangs is killed
#NOTIFY_TIMEOUT=60           # seconds before a messenger that hangs is killed
#LXMF_TIMEOUT=300            # the same for lxmf, which can take minutes

##### CHECKS

function checks {
    check_ping my-first.server.com
    attempts 3 60 check_ping my-second.server.com

    check_url my-first.server.com "https://my-first.server.com/url/index.html" "Welcome to My First Server"
    # in_background: the checks below do not wait until this one runs out of attempts
    in_background attempts 2 30 check_url my-third.server.com "https://my-third.server.com/index.html" "Welcome to My Third Server"

    check_ssh "johnpb27" "my-ssh.server.com" 22

    check_script "alliswell" /usr/local/bin/is-all-well

    # Downloads and drops all the messages of the sending account. Leave it here only if
    # nothing else uses signal-cli with that account, see readme.
    #signal-cli -a "$SIGNAL_USER" receive >/dev/null 2>&1
}
