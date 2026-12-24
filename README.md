# signal-monitoring

This program is for simple server monitoring and notifications to one or more messengers: Signal (signal-cli), [White Noise](https://www.whitenoise.chat/), [SimpleX](https://github.com/simplex-chat/simplex-chat/blob/stable/docs/CLI.md), [Matrix](https://github.com/8go/matrix-commander), LXMF ([Reticulum mesh network](https://reticulum.network/)), or any other you can send to from a command line.

<!-- jooray-links:start -->
### More from me

**Related projects**

- [signal-summarizer](https://github.com/jooray/signal-summarizer): AI summaries of Signal groups, runnable locally
- [signal-message-processor](https://github.com/jooray/signal-message-processor): process Signal group messages and attachments
- [simple-signal-rest-send](https://github.com/jooray/simple-signal-rest-send): a simple REST API for sending Signal notifications
- [ha-simplex](https://github.com/jooray/ha-simplex): SimpleX notifications for Home Assistant
- [simplex-ws-docker](https://github.com/jooray/simplex-ws-docker): Docker image for the SimpleX chat WebSocket bot interface

**Full project showcase:** [Signal Monitoring in my project showcase](https://juraj.bednar.io/showcase/#MSG-03), or [all my projects](https://juraj.bednar.io/showcase/).

I write about building things on [my blog](https://juraj.bednar.io/en/blog-en/). I also wrote a cypherpunk novel, [Tamers of Entropy](https://tamersofentropy.net/), and there is a [trailer](https://tamersofentropy.net/#trailer).
<!-- jooray-links:end -->

Its goal is to be able to run on supersimple servers, like NAS, raspberry pi,
home routers, etc. It needs bash and, for web checks, curl.

It only speaks when something changes: ❌ when a check starts failing, a reminder every
hour while it is still failing, and ✅ when it works again.

## Setup

```
git clone https://github.com/jooray/signal-monitoring
mkdir -p ~/.signal-monitoring
cp signal-monitoring/config.example.sh ~/.signal-monitoring/config.sh
```

1. Install and set up at least one messenger: [signal-cli](https://github.com/AsamK/signal-cli)
   or one of those [described below](#messengers).
2. In `~/.signal-monitoring/config.sh`, put the messengers on the `NOTIFIERS` list and fill
   in who should get the messages. The checks are at the end of the file.
3. Send a test message. It says how each messenger did:

```
./signal-monitoring.sh test
```

There is nothing to edit in `signal-monitoring.sh`, so upgrading is just `git pull` or
replacing the file. If you want the config somewhere else, set `SIGNAL_MONITORING_CONFIG`.
The state and the `log` are in `~/.signal-monitoring`.

### Upgrading from the version with everything in one file

Older versions had the settings at the top of the script and the checks at the bottom. Move
your settings (`SIGNAL_USER`, `SIMPLEX_DESTINATION`...) to the config and your checks into
its `checks` function, they work the same way. Instead of commenting lines in the
`notify` function, use `NOTIFIERS`. `check_url` now uses curl instead of wget and also
wants HTTP status 200, because an error page can contain the text you are looking for.

## Checks

**check_ping** takes one argument, which is the name of the server

**check_url** takes three arguments: "check identificator" (can be anything recognizable
that can be a part of filename, such as hostname), URL and string to look for on the web page.
Beware of caches: some of them serve an old copy of the page when the application behind
them is down. Check a page that is never cached, such as a login form.

**check_ssh** takes three arguments: username, hostname a optional port (otherwise it's 22).
Make sure that ssh key authentication is working, because it does not simply check for open
port, but if the authentication succeeds. It only needs to be able to run echo command, or
you can configure the shell to just print "ssh_connection_ok" on stdout. It does not need
to be able to execute any other commands.

**check_script** takes a check identificator as the first parameter and the rest are
executed (warning, no sanity checking, we expect no user input coming to this):

| Exit code | Meaning |
|---|---|
| 0 | it passed |
| 75 | the script could not find out, nothing is known |
| anything else | it failed |

Use 75 (`EX_TEMPFAIL`) when the thing you are asking is broken, not the thing you are
watching. A public API that has an outage or a rate limit is a good example. You will not be
woken up because of it, the check simply runs again next time. You get a ❓ message only if
it goes on for `UNKNOWN_ALERT_MINUTES` (3 hours), so a check cannot die silently. If the
check was failing before, it stays failing.
[AAVE_Account_Health_Factor](https://github.com/jooray/AAVE_Account_Health_Factor) works
like this.

You can also write your own check as a function in the config. Call
`check_passed name text`, `check_failed name text` or `check_unknown name text` at the end.

**attempts** tries a check more times before notifying. Good for checks that sometimes fail,
but it is not a big deal, if it works in a few seconds/minutes. attempts tries number_of_attempts
times, with sleep_between_attempts seconds between intervals (these are the first two arguments)
and the rest is just a normal check call.

**in_background** runs a check without holding up the ones after it. `attempts 3 60` takes
over two minutes if the server is down, and everything below it would wait. Put it first:
`in_background attempts 3 60 check_ping my-first.server.com`.

## Cron

Run it from cron or task scheduler of your OS. Please refer to the documentation
of your OS. For example every 30 minutes, and a test message once a month, so you know that
silence means that everything works:

```
0,30 * * * * /path/to/signal-monitoring.sh >/dev/null 2>&1
0 7 14 * * /path/to/signal-monitoring.sh test >/dev/null 2>&1
```

Cron has a very short `PATH`. If a messenger works from the shell and not from cron, set
`PATH` in the config.

## Messengers

`NOTIFIERS` is a list, every message goes to all the messengers on it:

```
NOTIFIERS="whitenoise simplex"
```

Use at least two that do not depend on each other. Any of them can have an outage, log you
out or ask for a CAPTCHA, and that is not when you want to miss a message about your
server. If sending fails, it is
tried again three times, and one broken messenger does not stop the others. If none of
them works, the message is sent on the next run. Failures are in `~/.signal-monitoring/log`.

| Name | Program | Settings |
|---|---|---|
| `signal` | [signal-cli](https://github.com/AsamK/signal-cli) | `SIGNAL_USER`, `NOTIFY_NUMBER` |
| `whitenoise` | [wn-notify](https://github.com/jooray/wn-notify) | `WHITENOISE_COMMAND` (optional) |
| `simplex` | [simplex-chat](https://github.com/simplex-chat/simplex-chat/blob/stable/docs/CLI.md) | `SIMPLEX_DESTINATION`, `SIMPLEX_WAIT` |
| `matrix` | [matrix-commander](https://github.com/8go/matrix-commander) | `MATRIX_COMMANDER` (optional) |
| `lxmf` | [lxmf-message](https://github.com/jooray/lxmf-message) | `LXMF_DESTINATION`, `LXMF_NAME`, `LXMF_PROPAGATION` |

### Adding your own messenger

Write a function called `notify_` and a name in the config, and put the name on the list. It
gets the text as `$1` and returns 0 if the message was sent:

```
NOTIFIERS="simplex ntfy"

function notify_ntfy {
    curl -fsS --max-time 30 -d "$1" https://ntfy.sh/my-secret-topic
}
```

`$MESSAGE_ID` is a UUID that stays the same when the same message is tried again, for
services that can recognize duplicates.

You can also replace a function that is already there. If the messenger does not run on the
monitoring server, send through another machine that has it:

```
function notify_whitenoise {
    printf '%s' "$1" | ssh -o BatchMode=yes me@other-server .local/bin/wn-stdin
}
```

Choose a machine that you are not monitoring, or you will not hear that it is down.

### signal-cli

If this script is the only thing that uses the account, add
`signal-cli -a "$SIGNAL_USER" receive` to the end of the `checks` function. It downloads all
messages for this instance and drops them, to ease up storage requirements for signal
servers and make sure that it does not store too much (encrypted) messages for you.

### White Noise

[White Noise](https://www.whitenoise.chat/) is an end-to-end encrypted messenger that works
over Nostr relays, so there is no phone number and no single server. Messages are sent with
`wn-msg` from [wn-notify](https://github.com/jooray/wn-notify), which needs a running
`wn-agent` with its own identity. Its readme says how to set it up. Try it with:

```
wn-msg "Hello from White Noise"
```

wn-msg is usually in `~/.local/bin`, which cron does not have in `PATH`:

```
WHITENOISE_COMMAND="$HOME/.local/bin/wn-msg"
```

### Matrix

I added Matrix protocol support, because Signal now sometimes asks for
CAPTCHAs and I would really like to get notifications even if Signal descides
it wants to ask for CAPTCHA.

Install [matrix-commander](https://github.com/8go/matrix-commander) using python. Login
with 

```
matrix-commander --login password # password is a string, not your password
```

It will ask you for the device name, I use server name, so I know where the notification
came from.

It will also ask you for the room name, it is best if it already created and has both
this user and the user that needs to access the messages in the room already.

Then verify your device keys with other device (such element):

```
matrix-commander --verify emoji
```

After you are done, move config and store to correct directories:

```
mkdir -p ~/.local/share/matrix-commander/ ~/.config/matrix-commander/
mv store ~/.local/share/matrix-commander/
mv credentials.json ~/.config/matrix-commander/
```

Try sending a message:

```
matrix-commander -m "Hello from Matrix commander"
```

The message will go to the default room you configured in the first place.

If you are done, make sure matrix-commander is in the path for the script, or set
`MATRIX_COMMANDER`, and add `matrix` to `NOTIFIERS`.

### LXMF / Reticulum / Sideband

Reticulum is immensly cool. It is a mesh network that is medium agnostic, encrypted
by default. The reason I am using it is that I want to be able to receive a notification
even if my internet connection is down. The network will find a way, for example through
LoRA. If my phone is online and I have more than one interface, it will find a way to deliver
the message to my phone by itself. So this is the most resilient way to deliver the
message that should work regardless on how the infrastructure works. If you are on home
wifi, it will even deliver it locally if autointerface is configured in reticulum.

It works by using [my command-line LXMF notify bot](https://github.com/jooray/lxmf-message).

You need to install and configure [Sideband](https://github.com/markqvist/Sideband) on your phone,
get the address. You can also use a propagation node, where the message is stored if you are not
online.

### simplex-chat

SimpleX is another cool messenger. You can run your own server, it is not
dependant on single infrastructure provider, anyone can run a node, but it is
highly secure.

We can use [command-line version](https://github.com/simplex-chat/simplex-chat/blob/stable/docs/CLI.md).
After installation, you need to choose a display name and connect to a user or group
that should receive notifications. Use the /c command to connect to a user, or the /g
command to connect to a group. After you are connected, write the nickname or group name
into the configuration file, prefixing it with @ for users or # for groups:

```
SIMPLEX_DESTINATION="@nickname"  # for users
```
or
```
SIMPLEX_DESTINATION="#groupname"  # for groups
```

If something does not work, the command that should work for sending to a user is:

```
simplex-chat -e '@nickname This is a test' -t 10
```

For sending to a group, use:

```
simplex-chat -e '#groupname This is a test' -t 10
```

## Why this project

I wanted to be able to perform a simple monitoring for my hosted server from
my home NAS. Signal is what I read, so e-mail notifications won't do it,
I don't read e-mail that often.

The script sends one notification per hour, if the service is consistently down.
When it goes up again, it sends up notification.

## Tests

`./tests.sh` tests the engine with fake messengers and checks. It does not send anything.

## If you liked this script, donate

If you like this script, [support me by sending a small donation](https://juraj.bednar.io/en/support-me/)
