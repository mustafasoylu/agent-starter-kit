#!/usr/bin/env bash
# SessionStart: warn when agentmemory is installed but its server doesn't answer, because
# its hooks fail silently and memory capture and recall would stop unnoticed.
# Silent when ~/.agentmemory doesn't exist (machines or users without agentmemory) and when
# the server answers with any HTTP status (401 without the secret still means it's up).
# Never sends the secret, never starts anything, never fails the session. It warns again
# after compaction or resume on purpose: the agent's earlier context is gone by then.
[ -d "$HOME/.agentmemory" ] || exit 0
# The server URL comes from the environment or, like agentmemory's own hooks, from the
# AGENTMEMORY_URL line of ~/.agentmemory/.env. Only that line is read from the file.
url=${AGENTMEMORY_URL:-}
# A regular file only: a FIFO there would block the hook before curl's timeout applies.
# Line-based like agentmemory's own .env parser, so both read the same URL.
if [ -z "$url" ] && [ -f "$HOME/.agentmemory/.env" ] && [ -r "$HOME/.agentmemory/.env" ]; then
  url=$(sed -n 's/^[[:space:]]*AGENTMEMORY_URL[[:space:]]*=[[:space:]]*//p' "$HOME/.agentmemory/.env" | tail -n 1)
  url=${url%"${url##*[![:space:]]}"}
  url=${url#[\"\']}
  url=${url%[\"\']}
fi
url=${url:-http://127.0.0.1:3111}
# Probe only a plain loopback http URL, or an https URL for a shared server on another
# machine. Never a URL with credentials, a path or a query.
if [[ "$url" =~ ^http://(127\.0\.0\.1|localhost|\[::1\]):[0-9]{1,5}/?$ ]]; then
  remote=no
  wait=1
elif [[ "$url" =~ ^https://([A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]+\])(:[0-9]{1,5})?/?$ ]]; then
  remote=yes
  wait=2 # TLS over the network; still inside the hook's 3 s timeout
else
  exit 0
fi
# -q: ignore ~/.curlrc; --noproxy: never route through a proxy from the environment.
code=$(curl -q -s -o /dev/null --noproxy '*' --max-time "$wait" -w '%{http_code}' \
  "${url%/}/agentmemory/health" 2>/dev/null)
[ -n "$code" ] && [ "$code" != 000 ] && exit 0
if [ "$remote" = yes ]; then
  # The server runs on another machine, so there is no local service to name.
  msg="agentmemory is installed but the shared server at $url isn't answering (that machine may be off or off the network), so memory recall is off this session. Don't restart it yourself: tell the user."
else
  # The restart command matches the service set up on each OS (LaunchAgent on macOS, systemd
  # user unit on Linux). It's for the user: the agent reports, it doesn't restart services.
  if [ "$(uname -s)" = Darwin ]; then
    restart='launchctl kickstart -k gui/$(id -u)/dev.agentmemory'
  else
    restart='systemctl --user restart agentmemory'
  fi
  msg="agentmemory is installed but not answering at $url, so memory capture and recall are off this session. Don't restart it yourself: tell the user; they can restart it with: $restart"
fi
jq -cn --arg m "$msg" '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $m}}'
exit 0
