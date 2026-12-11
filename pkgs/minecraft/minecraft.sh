# `minecraft` — start, stop and inspect the Paper server this machine runs.
#
# The server is a system unit (`minecraft-server`) running as the unprivileged
# `minecraft` user, so starting and stopping it needs root. modules/minecraft.nix
# grants wheel members NOPASSWD sudo for exactly `systemctl start|stop|restart`
# on that one unit, which is why these subcommands do not prompt. If that rule
# ever stops matching, sudo falls back to asking for the password and everything
# below still works — it just costs a prompt.
set -euo pipefail

: "${MINECRAFT_UNIT:?MINECRAFT_UNIT is not set}"
: "${MINECRAFT_PORT:?MINECRAFT_PORT is not set}"
: "${MINECRAFT_IDLE_AFTER:?MINECRAFT_IDLE_AFTER is not set}"

state_dir="/run/${MINECRAFT_UNIT}-idle"

# systemctl as root. The sudoers rule matches the command line verbatim, so
# nothing else may be appended to these arguments.
ctl() {
  if (( EUID == 0 )); then
    systemctl "$@"
  else
    sudo /run/current-system/sw/bin/systemctl "$@"
  fi
}

# A player is "online" when a TCP connection to the game port is established:
# the client keeps it for the whole session, and server-list pings are UDP, so
# they never count here. Both helpers tolerate a failing `ss` (and `set -e`:
# a failed command substitution would otherwise end the script mid-report).
online_players() {
  local n
  n=$(ss -Htn state established "( sport = :${MINECRAFT_PORT} )" 2>/dev/null | wc -l) || n=0
  printf '%s\n' "$n"
}

port_listening() {
  local out
  out=$(ss -Hltn "( sport = :${MINECRAFT_PORT} )" 2>/dev/null) || return 1
  [[ -n $out ]]
}

usage() {
  cat <<EOF
minecraft — the Paper server on this machine (${MINECRAFT_UNIT})

  minecraft on             start it, wait until port ${MINECRAFT_PORT} answers
  minecraft off            stop it (Paper saves the world first)
  minecraft restart        stop, then start
  minecraft status         state, uptime, players, memory, idle timer
  minecraft logs [-n N]    recent log lines; -f follows
  minecraft idle-check     internal: stop after ${MINECRAFT_IDLE_AFTER} idle minutes
EOF
}

cmd_on() {
  if systemctl is-active --quiet "$MINECRAFT_UNIT"; then
    echo "already running ($(online_players) player(s) online)"
    return 0
  fi

  ctl start "$MINECRAFT_UNIT"

  # Paper binds the port only once the world is loaded, so wait for it instead
  # of handing back a server the client cannot join yet.
  local waited=0
  while (( waited < 90 )); do
    if port_listening; then
      echo "ready — port ${MINECRAFT_PORT} is listening after ${waited}s"
      return 0
    fi
    sleep 1
    waited=$((waited + 1))
  done

  echo "not listening on ${MINECRAFT_PORT} after ${waited}s — last log lines:" >&2
  journalctl -u "$MINECRAFT_UNIT" -n 20 --no-pager -o cat >&2 || true
  return 1
}

cmd_off() {
  if ! systemctl is-active --quiet "$MINECRAFT_UNIT"; then
    echo "already stopped"
    return 0
  fi

  ctl stop "$MINECRAFT_UNIT"
  echo "stopped — world saved"
}

cmd_restart() {
  ctl restart "$MINECRAFT_UNIT"
  cmd_on
}

cmd_status() {
  local state since players mem
  state=$(systemctl is-active "$MINECRAFT_UNIT" 2>/dev/null || true)
  since=$(systemctl show -p ActiveEnterTimestamp --value "$MINECRAFT_UNIT" 2>/dev/null) || since=""
  players=$(online_players)
  mem=$(systemctl show -p MemoryCurrent --value "$MINECRAFT_UNIT" 2>/dev/null) || mem=""

  echo "server:   ${state}"
  if [[ -n $since && $since != "" ]]; then
    echo "up since: ${since}"
  fi
  echo "players:  ${players}"
  if port_listening; then
    echo "port:     ${MINECRAFT_PORT} listening"
  else
    echo "port:     ${MINECRAFT_PORT} not listening"
  fi
  if [[ -n $mem && $mem != 0 ]]; then
    echo "memory:   $(( mem / 1024 / 1024 )) MiB"
  fi
  if systemctl is-enabled --quiet minecraft-server-idle.timer 2>/dev/null; then
    echo "idle:     stops after ${MINECRAFT_IDLE_AFTER} min without players"
  else
    echo "idle:     off"
  fi
}

cmd_logs() {
  local lines=40 follow=0
  while (($#)); do
    case $1 in
      -n) lines=$2; shift 2 ;;
      -f | --follow) follow=1; shift ;;
      -h | --help) usage; return 0 ;;
      *)
        echo "minecraft logs: unknown option '$1'" >&2
        usage >&2
        return 2
        ;;
    esac
  done

  if (( follow )); then
    journalctl -u "$MINECRAFT_UNIT" -f -n "$lines"
  else
    journalctl -u "$MINECRAFT_UNIT" -n "$lines" --no-pager
  fi
}

# Runs from minecraft-server-idle.timer. The idle clock is keyed to the unit's
# InvocationID, so a fresh start always gets a full grace period before it can
# be stopped again — starting a server to play never races the timer.
cmd_idle_check() {
  if ! systemctl is-active --quiet "$MINECRAFT_UNIT"; then
    rm -rf "$state_dir"
    return 0
  fi

  local invocation
  invocation=$(systemctl show -p InvocationID --value "$MINECRAFT_UNIT" 2>/dev/null) || invocation=""
  mkdir -p "$state_dir"

  if [[ ! -f $state_dir/last-active || $(<"$state_dir/invocation") != "$invocation" ]]; then
    date +%s >"$state_dir/last-active"
    printf '%s' "$invocation" >"$state_dir/invocation"
    return 0
  fi

  if (( $(online_players) > 0 )); then
    date +%s >"$state_dir/last-active"
    return 0
  fi

  local last idle
  last=$(<"$state_dir/last-active")
  idle=$(( $(date +%s) - last ))
  if (( idle >= MINECRAFT_IDLE_AFTER * 60 )); then
    echo "no players for $(( idle / 60 )) min — stopping ${MINECRAFT_UNIT}"
    systemctl stop "$MINECRAFT_UNIT"
    rm -rf "$state_dir"
  fi
}

case ${1:-} in
  on) cmd_on ;;
  off) cmd_off ;;
  restart) cmd_restart ;;
  status) cmd_status ;;
  logs) shift; cmd_logs "$@" ;;
  idle-check) cmd_idle_check ;;
  -h | --help | help | "") usage ;;
  *)
    echo "minecraft: unknown command '${1}'" >&2
    usage >&2
    exit 2
    ;;
esac
