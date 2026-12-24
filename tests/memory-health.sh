#!/usr/bin/env bash
# Checks memory-health.sh (SessionStart agentmemory warning). Own HOME under $TMPDIR; binds
# one local port for the "server up" case, so run it outside a sandbox that blocks binding.
set -u
cd "$(dirname "$0")/.." || exit 1
hook=$(pwd -P)/packages/memory/.apm/hooks/scripts/memory-health.sh
made=$(mktemp -d "${TMPDIR:-/tmp}/base-memory-health.XXXXXX") && [ -n "$made" ] || exit 1
T=$(cd "$made" && pwd -P) || exit 1
srv=""
trap '[ -n "$srv" ] && kill "$srv" 2>/dev/null; rm -rf "${T:?}"' EXIT
fails=0
check() { # name, wanted (silent|warn), env assignments...
  local name=$1 want=$2 out got
  shift 2
  out=$(env "$@" bash "$hook" </dev/null)
  if [ -z "$out" ]; then got=silent
  elif jq -e '.systemMessage and .hookSpecificOutput.additionalContext' >/dev/null <<<"$out"; then got=warn
  else got="bad output: $out"; fi
  if [ "$got" = "$want" ]; then echo "PASS $name"; else echo "FAIL $name -> $got, wanted $want"; fails=$((fails + 1)); fi
}
# A free port that nothing listens on.
closed=$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
mkdir -p "$T/none" "$T/am/.agentmemory"
check "no ~/.agentmemory: silent" silent HOME="$T/none" AGENTMEMORY_URL="http://127.0.0.1:$closed"
check "server down: warns" warn HOME="$T/am" AGENTMEMORY_URL="http://127.0.0.1:$closed"
check "non-local URL: never probed" silent HOME="$T/am" AGENTMEMORY_URL="http://example.invalid:3111"
check "credentials trick: never probed" silent HOME="$T/am" AGENTMEMORY_URL="http://127.0.0.1:1@example.invalid:3111"
check "URL with a path: never probed" silent HOME="$T/am" AGENTMEMORY_URL="http://127.0.0.1:$closed/x"
# A shared server on another machine is probed over HTTPS only.
check "https server down: warns" warn HOME="$T/am" AGENTMEMORY_URL="https://127.0.0.1:$closed"
check "https with credentials: never probed" silent HOME="$T/am" AGENTMEMORY_URL="https://u:p@127.0.0.1:$closed"
check "https with a path: never probed" silent HOME="$T/am" AGENTMEMORY_URL="https://127.0.0.1:$closed/x"
check "https with a query: never probed" silent HOME="$T/am" AGENTMEMORY_URL="https://127.0.0.1:$closed?x=1"
# Without AGENTMEMORY_URL in the environment the hook reads only that line of ~/.agentmemory/.env,
# like agentmemory's own hooks; nothing else from that file reaches the output.
mkdir -p "$T/envfile/.agentmemory"
printf 'ANTHROPIC_API_KEY=sk-ant-not-a-real-key\nAGENTMEMORY_URL="https://127.0.0.1:%s"\n' "$closed" >"$T/envfile/.agentmemory/.env"
env_out=$(env -u AGENTMEMORY_URL HOME="$T/envfile" bash "$hook" </dev/null)
case "$env_out" in
  *sk-ant*|*ANTHROPIC*) echo "FAIL other .env values leaked into the output"; fails=$((fails + 1)) ;;
  *) echo "PASS other .env values stay out of the output" ;;
esac
# A remote server can't be restarted from here, so its warning names no local service.
remote_msg=$(env HOME="$T/am" AGENTMEMORY_URL="https://127.0.0.1:$closed" bash "$hook" </dev/null | jq -r .systemMessage)
case "$remote_msg" in
  *launchctl*|*systemctl*) echo "FAIL remote warning names a local service: $remote_msg"; fails=$((fails + 1)) ;;
  *"Don't restart it yourself"*) echo "PASS remote warning: no local restart command" ;;
  *) echo "FAIL remote warning -> $remote_msg"; fails=$((fails + 1)) ;;
esac
# The restart hint names this OS's service manager.
case "$(uname -s)" in Darwin) want_hint='launchctl kickstart -k gui/$(id -u)/dev.agentmemory' ;; *) want_hint='systemctl --user restart agentmemory' ;; esac
hint_json=$(env HOME="$T/am" AGENTMEMORY_URL="http://127.0.0.1:$closed" bash "$hook" </dev/null)
for field in .systemMessage .hookSpecificOutput.additionalContext; do
  hint_out=$(jq -r "$field" <<<"$hint_json")
  case "$hint_out" in
    *"Don't restart it yourself"*"they can restart it with: $want_hint") echo "PASS $field: no self-restart, hint fits $(uname -s)" ;;
    *) echo "FAIL $field -> $hint_out"; fails=$((fails + 1)) ;;
  esac
done
check "proxy in the environment is ignored" warn HOME="$T/am" AGENTMEMORY_URL="http://127.0.0.1:$closed" http_proxy=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9
# What curl is actually asked to do: a stub on PATH records its arguments and fails like a
# down server. A valid https URL gets exactly one call to /agentmemory/health with a 2 s limit
# and no credentials; rejected URLs and a FIFO at .env never reach curl.
mkdir -p "$T/bin"
cat >"$T/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$CURL_LOG"
printf '%s\n' --- >>"$CURL_LOG"
printf 000
STUB
chmod +x "$T/bin/curl"
calls() { # url -> number of curl calls the hook makes
  : >"$T/curl.log"
  env PATH="$T/bin:$PATH" CURL_LOG="$T/curl.log" HOME="$T/am" AGENTMEMORY_URL="$1" bash "$hook" </dev/null >/dev/null
  grep -c '^---$' "$T/curl.log"
}
expect_calls() { # name, wanted count, url
  local got
  got=$(calls "$3")
  if [ "$got" = "$2" ]; then echo "PASS $1"; else echo "FAIL $1 -> $got curl calls, wanted $2"; fails=$((fails + 1)); fi
}
expect_calls "https: one probe" 1 "https://memory.example.test:3111"
args=$(cat "$T/curl.log")
case "$args" in
  *-u*|*--user*|*uthorization*|*Bearer*) echo "FAIL https probe sends credentials: $args"; fails=$((fails + 1)) ;;
  *) echo "PASS https probe sends no credentials" ;;
esac
if grep -qx 'https://memory.example.test:3111/agentmemory/health' "$T/curl.log" && grep -A1 -x -- '--max-time' "$T/curl.log" | grep -qx 2; then
  echo "PASS https probe: health endpoint, 2 s limit"
else
  echo "FAIL https probe arguments: $args"; fails=$((fails + 1))
fi
expect_calls "https IPv6 literal: probed" 1 "https://[fd7a:115c:a1e0::1]:3111"
expect_calls "loopback: 1 s limit" 1 "http://127.0.0.1:$closed"
grep -A1 -x -- '--max-time' "$T/curl.log" | grep -qx 1 && echo "PASS loopback probe keeps 1 s" || { echo "FAIL loopback limit"; fails=$((fails + 1)); }
for bad in "https://u:p@memory.example.test" "https://memory.example.test/x" "https://memory.example.test?x=1" "http://memory.example.test:3111" "ftp://memory.example.test"; do
  expect_calls "rejected, never probed: $bad" 0 "$bad"
done
mkdir -p "$T/fifo/.agentmemory" && mkfifo "$T/fifo/.agentmemory/.env"
: >"$T/curl.log"
start=$SECONDS
env -u AGENTMEMORY_URL PATH="$T/bin:$PATH" CURL_LOG="$T/curl.log" HOME="$T/fifo" bash "$hook" </dev/null >/dev/null &
hookpid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$hookpid" 2>/dev/null || break; perl -e 'select(undef,undef,undef,0.2)'; done
if kill -0 "$hookpid" 2>/dev/null; then kill "$hookpid"; echo "FAIL FIFO at .env blocks the hook"; fails=$((fails + 1)); else echo "PASS FIFO at .env is skipped ($((SECONDS - start)) s)"; fi
# Server up, answering 401 like agentmemory without the secret.
python3 -I -c '
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(401); self.end_headers()
    def log_message(self, *a): pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
print(s.server_address[1], flush=True)
s.serve_forever()
' >"$T/port" &
srv=$!
disown "$srv"
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$T/port" ] && break; perl -e 'select(undef,undef,undef,0.2)'; done
if [ -s "$T/port" ]; then echo "PASS test server started"; else echo "FAIL test server never started"; fails=$((fails + 1)); fi
check "server up (401): silent" silent HOME="$T/am" AGENTMEMORY_URL="http://127.0.0.1:$(cat "$T/port")"
check "environment wins over ~/.agentmemory/.env" silent HOME="$T/envfile" AGENTMEMORY_URL="http://127.0.0.1:$(cat "$T/port")"
# .env names the running server while the default port has nothing: silence proves it was read.
mkdir -p "$T/envup/.agentmemory"
printf 'AGENTMEMORY_URL=http://127.0.0.1:%s\n' "$(cat "$T/port")" >"$T/envup/.agentmemory/.env"
check "URL from ~/.agentmemory/.env: probed" silent -u AGENTMEMORY_URL HOME="$T/envup"
echo; if [ "$fails" -eq 0 ]; then echo "all passed"; else echo "$fails failed"; fi
[ "$fails" -eq 0 ]
