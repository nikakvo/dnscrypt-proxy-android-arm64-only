#!/system/bin/sh
# service.sh - dnscrypt-proxy watchdog (SukiSU / KernelSU / Magisk)
# arm64-only module
#
# Owns the daemon: starts it, checks it, restarts it, keeps the iptables
# rules in place, and publishes what it sees to $HEALTH_FILE for ctl.sh
# and the WebUI. Anything that wants the daemon restarted stops it and
# lets this loop bring it back, so there is only ever one owner.

MODDIR=${0%/*}

if [ ! -f "$MODDIR/sh/common.sh" ]; then
  echo "$(date '+%Y-%m-%d %H:%M:%S') [ERROR] sh/common.sh missing - the module is incomplete, reflash it" >> /data/adb/dnscrypt-proxy/logs/dnscrypt-proxy.log
  exit 1
fi
# shellcheck source=/dev/null
. "$MODDIR/sh/common.sh"
# shellcheck source=/dev/null
[ -f "$MODDIR/sh/blocklist.sh" ] && . "$MODDIR/sh/blocklist.sh"
load_settings

mkdir -p "$STATE_DIR" "$LISTS_DIR" "$LOGS_DIR" "$BACKUP_DIR"

[ "$RULES_OK" -eq 1 ] || log_error "sh/rules.sh missing - running WITHOUT iptables management, DNS is not being redirected"

# -----------------------------------------------
# Timing, in seconds. The watchdog sleeps until an event or the next of these
# (see "Events" further down).
#
#   LOOK       firewall, routing rules, port and settings: one picture, and
#              only when it differs from the last one are the rules checked
#   LOOK_LOCK  the same, once the lock of iptables is known to tell about
#              every change of the firewall
#   PEEK       is a query stuck in the daemon's port, is the screen on: read
#              by the shell itself, a small part of the cost of a look
#   PEEK_OFF   the same while the screen is off
#   FULL       check the rules even if the picture is the same
#   PROBE_OK   working DNS: ask a server again. A real DNS query, it shows up
#              in the dashboard's totals of dnscrypt-proxy (the WebUI takes
#              them out again)
#   PROBE_SCR  the same while the screen is on: only then can someone see the
#              status line in the manager
#   PACE       the quick pace: while DNS does not work, while the WebUI is
#              open, and for looks when the kernel's events are missing
#   LIVE_GAP   between two "is it hung" probes; 3 silent in a row = hung,
#              restart
# None of these runs while the phone sleeps.
# -----------------------------------------------
LOOK=30
LOOK_LOCK=120
PEEK=10
PEEK_OFF=30
FULL=1800
PROBE_OK=300
PROBE_SCR=60
PACE=10
RETRY_SLOW=60
LIVE_GAP=5
SYNC=60
HOUSE=600
UI_KEEP=25
LIVE_FAIL_MAX=3
RESTART_BUDGET=5
RESTART_WINDOW=900

SCRIPT_START=$(mono_now)
BOOT_FAILSAFE_SECONDS=90

deadline_passed() {
  [ $(( $(mono_now) - SCRIPT_START )) -ge "$BOOT_FAILSAFE_SECONDS" ]
}

renice -n 10 -p $$ 2>/dev/null

# -----------------------------------------------
# Single instance. Kill any watchdog left over from a previous flash, then
# any daemon it left behind - r10 killed the old watchdog but not its
# daemon, so after an update the OLD binary kept :5354 until reboot.
# -----------------------------------------------
MYPID=$$
for _p in /proc/[0-9]*; do
  _pid=${_p#/proc/}
  [ "$_pid" = "$MYPID" ] && continue
  case "$(tr '\0' ' ' 2>/dev/null < "$_p/cmdline")" in
    *dnscrypt-proxy-android/service.sh*) kill "$_pid" 2>/dev/null ;;
  esac
done
unset _p _pid
echo "$MYPID" > "$WATCHDOG_PIDFILE"
# USR1 = "the daemon was just stopped, look now" (see wake_watchdog). The
# trap only has to exist: it interrupts the wait at the end of the loop.
trap 'WOKE=1' USR1
echo "$MYPID" > "$WATCHDOG_WAKE"

if daemon_any; then
  log_info "stopping dnscrypt-proxy left over from a previous instance"
  stop_daemon
fi

log_info "watchdog started (pid $MYPID, busybox: ${BB:-none}, SELinux: $(getenforce 2>/dev/null || echo unknown))"

# -----------------------------------------------
# State published to $HEALTH_FILE
# -----------------------------------------------
H_STATE="starting"
LIVENESS="unknown"
RESOLVING="unknown"
DAEMON_STARTED=0
RESOLVED_AT=0
HEALTH_RESTARTS=0
LAST_RESTART_REASON="none"
FAILSAFE_TRIGGERED=0
DPID=""                     # the daemon this watchdog looks after
NOW=$SCRIPT_START

write_health() {
  {
    echo "state=$H_STATE"
    echo "liveness=$LIVENESS"
    echo "resolving=$RESOLVING"
    echo "probe_tool=${PROBE_TOOL:-${PROBE_NS:-none}}"
    echo "daemon_started=$DAEMON_STARTED"
    echo "resolved_at=$RESOLVED_AT"
    echo "health_restarts=$HEALTH_RESTARTS"
    echo "last_restart_reason=$LAST_RESTART_REASON"
    echo "failsafe=$FAILSAFE_TRIGGERED"
    echo "health_restart_enabled=$HEALTH_AUTORESTART"
    echo "clock=monotonic"
    echo "tick_at=$NOW"
  } > "$HEALTH_FILE.tmp" 2>/dev/null && mv -f "$HEALTH_FILE.tmp" "$HEALTH_FILE"
}

# -----------------------------------------------
# Health auto-restart is only safe when the liveness probe is answered
# locally, i.e. with block_undelegated = true. Otherwise "no reply" could
# just mean "no internet", and restarting would achieve nothing.
# -----------------------------------------------
HEALTH_AUTORESTART=0
check_health_prereqs() {
  if [ "$HEALTH_RESTART" != "1" ]; then
    HEALTH_AUTORESTART=0
  elif undelegated_enabled; then
    HEALTH_AUTORESTART=1
  else
    HEALTH_AUTORESTART=0
    log_warn "block_undelegated is not true in the toml - automatic restart of a hung daemon is disabled"
  fi
}
check_health_prereqs

# -----------------------------------------------
# Failsafe: with the daemon dead, the redirect NATs every DNS query to a
# port nobody is listening on - "no internet", and it does not heal on
# reboot because post-fs-data.sh reinstalls the same rules. After the grace
# period, take the redirect down so the phone is usable, and put it back
# the moment the daemon is listening again.
#
# r11 also fired this when the daemon WAS listening but upstream did not
# resolve. The rule-maintenance block put the redirect straight back on
# the next tick anyway, so all it did was open a 10-second plaintext
# window. It is now only for a dead daemon; a running daemon with no
# upstream stays fail-closed and is reported as "degraded".
# -----------------------------------------------
failsafe_open_dns() {
  [ "$FAILSAFE_TRIGGERED" -eq 1 ] && return
  log_error "FAILSAFE - dnscrypt-proxy is not running. Removing the port-53 redirect so DNS is not black-holed. Queries go out in PLAINTEXT until the daemon recovers."
  rules_remove_dns
  FAILSAFE_TRIGGERED=1
  : > "$STATE_DIR/failsafe_fired"
}

failsafe_clear() {
  [ "$FAILSAFE_TRIGGERED" -eq 1 ] && log_info "failsafe cleared - DNS is protected again"
  FAILSAFE_TRIGGERED=0
  rm -f "$STATE_DIR/failsafe_fired"
}

# -----------------------------------------------
# Restart budget: at most $RESTART_BUDGET health restarts per
# $RESTART_WINDOW seconds. A daemon that hangs again right after every
# restart has a problem a restart does not fix, and cycling it forever
# only adds churn and log noise.
# -----------------------------------------------
BUDGET_START=0
BUDGET_USED=0
BUDGET_WARNED=0
restart_budget_ok() {
  if [ $((NOW - BUDGET_START)) -ge "$RESTART_WINDOW" ]; then
    BUDGET_START=$NOW
    BUDGET_USED=0
    BUDGET_WARNED=0
  fi
  [ "$BUDGET_USED" -lt "$RESTART_BUDGET" ] || return 1
  BUDGET_USED=$((BUDGET_USED + 1))
  return 0
}

# -----------------------------------------------
# Start the daemon and wait for it. Returns 0 once it is listening.
# -----------------------------------------------
start_daemon() {
  rotate_log

  # customize.sh installs the config; this is only a safety net for the
  # case where someone deleted it by hand.
  if [ ! -f "$CONFIG" ] && [ -f "$MODDIR/config/dnscrypt-proxy.toml" ]; then
    log_warn "config missing from $DATA_DIR, restoring module default"
    cp -f "$MODDIR/config/dnscrypt-proxy.toml" "$CONFIG" 2>/dev/null
    toml_perms
  fi
  if [ ! -f "$CONFIG" ]; then
    log_error "$CONFIG does not exist, cannot start"
    return 1
  fi

  log_info "starting dnscrypt-proxy"
  echo 0 > "$PROBE_COUNT_FILE" 2>/dev/null
  # cd first: the relative filenames inside the toml resolve against the cwd.
  # The subshell only waits for the daemon and reports its end at once.
  rm -f "$DAEMON_PIDFILE"
  ( trap - USR1
    cd "$DATA_DIR" || exit 1
    "$DNSCRYPT_BIN" -config "$CONFIG" >> "$LOG" 2>&1 3>&- </dev/null &
    echo "$!" > "$DAEMON_PIDFILE"
    wait "$!"
    [ "$FIFO_OK" = 1 ] && echo dead >&3 ) &
  _pid=""; _i=0
  while [ "$_i" -lt 50 ]; do
    [ -s "$DAEMON_PIDFILE" ] && read -r _pid 2>/dev/null < "$DAEMON_PIDFILE"
    [ -n "$_pid" ] && break
    sleep 0.1 2>/dev/null || sleep 1
    _i=$((_i + 1))
  done
  if [ -z "$_pid" ]; then log_error "dnscrypt-proxy could not be started"; unset _pid _i; return 1; fi
  DPID=$_pid
  DAEMON_STARTED=$(mono_now)
  LIVENESS="unknown"; ANSWERED=0; LIVE_FAILS=0
  RESOLVING="unknown"

  _i=0
  while [ "$_i" -lt 60 ]; do
    is_listening && break
    # keep the health file fresh, or the WebUI calls the watchdog stalled
    [ $((_i % 10)) -eq 9 ] && write_health
    if ! alive "$_pid"; then
      log_error "dnscrypt-proxy exited during startup - its own error is in the lines above"
      rm -f "$DAEMON_PIDFILE"
      unset _pid _i
      return 1
    fi
    sleep 1
    _i=$((_i + 1))
  done
  if ! is_listening; then
    # Stop it: the next tick starts a new one, and a process left behind
    # would run next to it (the tick only checks the port, not the pid).
    log_warn "dnscrypt-proxy did not bind :$LISTEN_PORT within 60s - stopping it"
    stop_daemon
    rm -f "$DAEMON_PIDFILE"
    unset _pid _i
    return 1
  fi

  # While protection is paused the daemon runs, but the redirect stays off.
  if ! is_paused; then
    rules_install_dns
    [ "$QUIC_BLOCK" = "1" ] && rules_install_quic
  fi
  failsafe_clear
  # Publish right away: the resolution wait below can take half a minute,
  # and the WebUI should not show "failsafe" for a daemon that is back.
  # "starting", not the computed state: a fresh daemon has no certificates
  # yet, and its first queries fail for a few seconds on every restart -
  # that is not "nothing resolves".
  H_STATE="starting"
  update_module_status
  write_health

  # Up to ~60s without upstream. Keep the health file fresh meanwhile, or
  # the WebUI reports the watchdog as stalled while it is only waiting.
  # Short probes, close together: the daemon usually has its servers within
  # two or three seconds, and r13's first build (3s probes, 3s apart - nc
  # waits out its whole time even after the reply) kept the WebUI
  # on "Starting" for ~10s after that. Same ~60s budget as before. Every
  # probe asks a new name, so on a slow network a late answer cannot help
  # the next one from the cache: after five tries wait 5s for it.
  _i=0
  while [ "$_i" -lt 20 ]; do
    if [ "$_i" -lt 5 ]; then probe_resolution 2; else probe_resolution 5; fi
    [ "$RESOLVING" = "ok" ] && break
    NOW=$(mono_now)
    write_health
    sleep 1
    _i=$((_i + 1))
  done
  if [ "$RESOLVING" = "ok" ]; then
    RESOLVED_AT=$(mono_now)
    LIVENESS=ok      # it answered; the next question may be 5 minutes away
    log_info "dnscrypt-proxy ready on :$LISTEN_PORT and resolving (pid $_pid, probe: $(probe_label))"
  elif [ "$RESOLVING" = "unknown" ]; then
    log_warn "dnscrypt-proxy listening (pid $_pid), but this device has no tool to verify resolution"
  else
    log_warn "dnscrypt-proxy listening (pid $_pid), but not resolving yet ($RESOLVING) - upstream or network not ready"
  fi
  unset _pid _i
  return 0
}

# -----------------------------------------------
# IPv6 killswitch upkeep (IP mode "ipv4" only)
# -----------------------------------------------
sysctl_set() {
  [ -r "$1" ] || return 0
  [ "$(cat "$1" 2>/dev/null)" = "$2" ] && return 0
  echo "$2" 2>/dev/null > "$1"
}

IPV6_LAST_REDISABLED=""
IPV6_LAST_REDISABLED_AT=0

# Idempotent: compares before writing, sets props once per boot and checks
# the loopback rules with -C. r11.0 rewrote everything every 60s and made
# dnscrypt-proxy rotate its client keys once a minute for nothing.
enforce_ipv6_disable() {
  # The applied mode, not the loaded setting: a switch made from the WebUI
  # takes effect at once, and this must not fight it for the up to a minute
  # it takes the watchdog to notice the settings file changed.
  [ "$(ip_mode_applied)" = "ipv4" ] || return

  # r22: no conf/all + conf/default disable_ipv6 / accept_ra any more. That
  # took the carrier's IPv6-only IMS network down (no VoLTE, no data during
  # calls). The DROP policy below is the killswitch; v6c_sync opens it only
  # for the carrier service interfaces.

  # Per-interface enforcement is off by default: the modem's rmnet PDN
  # contexts re-enable IPv6 on a timer, fighting them is endless churn, and
  # the ip6tables DROP policy below is what actually stops IPv6 anyway.
  # Carrier service interfaces (IMS, MMS, ...) are always left alone.
  if [ "$IPV6_PER_IFACE_ENFORCE" = "1" ]; then
    _carrier=" $(for _e in $(v6c_list); do printf '%s ' "${_e%%:*}"; done)"
    _redisabled=""
    for _c in /proc/sys/net/ipv6/conf/*; do
      _ifname=${_c##*/}
      case "$_ifname" in lo | all | default) continue ;; esac
      case "$_carrier" in *" $_ifname "*) continue ;; esac
      if [ -r "$_c/disable_ipv6" ] && [ "$(cat "$_c/disable_ipv6" 2>/dev/null)" != "1" ]; then
        echo 1 2>/dev/null > "$_c/disable_ipv6" && _redisabled="$_redisabled $_ifname"
      fi
      sysctl_set "$_c/accept_ra" 0
    done
    if [ -n "$_redisabled" ]; then
      if [ "$_redisabled" != "$IPV6_LAST_REDISABLED" ] || \
         [ $((NOW - IPV6_LAST_REDISABLED_AT)) -ge 600 ]; then
        log_info "re-disabled IPv6 on:$_redisabled (something keeps turning it back on)"
        IPV6_LAST_REDISABLED="$_redisabled"
        IPV6_LAST_REDISABLED_AT=$NOW
      fi
    fi
    unset _c _ifname _redisabled _carrier _e
  fi

  # The actual killswitch.
  ipt_snap
  # all three policies: an INPUT or FORWARD policy reset by someone else
  # used to stay ACCEPT until the next IP mode change
  if [ "$S6OK" = 1 ] && { ! printf '%s\n' "$S6F" | grep -q '^-P OUTPUT DROP' ||
       ! printf '%s\n' "$S6F" | grep -q '^-P INPUT DROP' ||
       ! printf '%s\n' "$S6F" | grep -q '^-P FORWARD DROP'; }; then
    log_warn "an ip6tables policy was not DROP, restoring the IPv6 killswitch"
    ip6tables -P INPUT   DROP 2>/dev/null
    ip6tables -P OUTPUT  DROP 2>/dev/null
    ip6tables -P FORWARD DROP 2>/dev/null
    ipt_snap_stale
  fi
  sn_has "$S6F" '^-A INPUT -i lo -j ACCEPT$' || { ip6tables -A INPUT -i lo -j ACCEPT 2>/dev/null; ipt_snap_stale; }
  sn_has "$S6F" '^-A OUTPUT -o lo -j ACCEPT$' || { ip6tables -A OUTPUT -o lo -j ACCEPT 2>/dev/null; ipt_snap_stale; }
}

# -----------------------------------------------
# sdcard mirror.
#
# seed_sdcard did not exist up to r11.6 - it was called but never defined,
# and mtime_of was missing too, so every sync comparison failed and edits
# made on the sdcard were never copied in. Both are real now.
#
# Seeding copies back anything missing from the mirror, then gives the
# /data copy the SAME mtime (touch -r). Without that, the fresh sdcard copy
# is newer, the next sync takes it for a user edit, and an untouched toml
# restarts the daemon.
#
# A file the module changed while the storage was still locked (marker, see
# mirror_to_sd) is copied too, unless the one on the sdcard is newer: that
# is a user edit, and the sync right after this takes it.
# -----------------------------------------------
seed_sdcard() {
  [ -d "$SD_DIR" ] || mkdir -p "$SD_DIR" 2>/dev/null || return 1
  for _f in $SYNC_FILES; do
    _dp=$(data_path "$_f")
    [ -f "$_dp" ] || continue
    _sw=restored
    if [ -f "$SD_DIR/$_f" ]; then
      [ -f "$SD_PENDING.$_f" ] || continue
      if [ "$(mtime_of "$SD_DIR/$_f")" -gt "$(mtime_of "$_dp")" ]; then
        rm -f "$SD_PENDING.$_f"; continue
      fi
      _sw=updated
    fi
    if mirror_to_sd "$_f"; then
      log_info "$_sw $_f in the sdcard mirror"
    fi
  done
  unset _f _dp _sw
  return 0
}

# An edited toml from the sdcard is checked before it replaces the live one:
# a typo there used to stop the daemon, and the failsafe then sent DNS out
# unencrypted. A rejected file is not tried again until it changes. The
# monitoring password: the mirror carries a placeholder, so the current
# password goes back in unless a real one was typed (sh/monitor.sh).
# Paths that lead out of the module's folders are refused before anything
# reads the file - "-check" opens the log file already (toml_bad_paths). A
# path the live config has too was set there by root, so it may stay.
SD_REJECT="$STATE_DIR/sd_toml_rejected"
sd_take_toml() {
  _sm=$(mtime_of "$SD_DIR/dnscrypt-proxy.toml")
  [ "$_sm" = "$(cat "$SD_REJECT" 2>/dev/null)" ] && { unset _sm; return 1; }
  _st="$STATE_DIR/.sd-toml.$$"
  cp -f "$SD_DIR/dnscrypt-proxy.toml" "$_st" 2>/dev/null || { unset _sm _st; return 1; }
  _sl=$(toml_bad_paths "$CONFIG" 2>/dev/null)
  _se=$(toml_bad_paths "$_st" 2>&1 | while IFS= read -r _sb; do
    case "$_sb" in *" = "*) printf '%s\n' "$_sl" | grep -qxF -- "$_sb" && continue ;; esac
    printf '%s\n' "$_sb"; break
  done)
  if [ -n "$_se" ]; then
    rm -f "$_st"
    echo "$_sm" > "$SD_REJECT"
    log_error "dnscrypt-proxy.toml on the sdcard is not used, the current config stays: '$(printf '%s' "$_se" | cut -c1-160)' is not allowed there (files outside the module's folders, logs not named .log; see Help, Files). Such a setting can only be made in $CONFIG"
    unset _sm _st _se _sl
    return 1
  fi
  unset _sl
  command -v mon_ensure >/dev/null 2>&1 && mon_ensure "$_st" "$CONFIG"
  if [ -x "$DNSCRYPT_BIN" ]; then
    _se=$(cd "$DATA_DIR" && "$DNSCRYPT_BIN" -config "$_st" -check 2>&1)
    if [ $? -ne 0 ]; then
      rm -f "$_st"
      echo "$_sm" > "$SD_REJECT"
      log_error "dnscrypt-proxy.toml on the sdcard has an error - not used, the current config stays: $(printf '%s\n' "$_se" | grep -v '^[[:space:]]*$' | tail -n 1 | cut -c1-200)"
      unset _sm _st _se
      return 1
    fi
  fi
  mv -f "$_st" "$CONFIG" 2>/dev/null || { rm -f "$_st"; unset _sm _st _se; return 1; }
  toml_perms
  rm -f "$SD_REJECT"
  unset _sm _st _se
  return 0
}

sync_from_sdcard() {
  [ -d "$SD_DIR" ] || return 1
  _toml_changed=0
  _lists_changed=0
  _custom_changed=0
  for _f in $SYNC_FILES; do
    [ -f "$SD_DIR/$_f" ] || continue
    _dp=$(data_path "$_f")
    if [ ! -f "$_dp" ] || \
       [ "$(mtime_of "$SD_DIR/$_f")" -gt "$(mtime_of "$_dp")" ]; then
      if [ "$_f" = dnscrypt-proxy.toml ]; then
        sd_take_toml || continue
      else
        cp -f "$SD_DIR/$_f" "$_dp" 2>/dev/null || continue
      fi
      log_info "synced $_f from the sdcard"
      case "$_f" in
        dnscrypt-proxy.toml)      _toml_changed=1 ;;
        custom-blocked-names.txt) _custom_changed=1 ;;
        *)                        _lists_changed=1 ;;
      esac
    fi
  done
  unset _f _dp

  # A custom-list edit rebuilds blocked-names.txt from the cached sources:
  # offline, a few seconds, and removed lines really disappear.
  if [ "$_custom_changed" -eq 1 ] || [ -f "$BL_REBUILD_PENDING" ]; then
    if command -v bl_rebuild_custom >/dev/null 2>&1; then
      bl_rebuild_custom
      case $? in
        0) _lists_changed=1 ;;
        2) log_info "custom list changed while a blocklist job is running - applying it right after" ;;
      esac
    fi
  fi

  if [ "$_toml_changed" -eq 1 ]; then
    log_info "config changed, restarting dnscrypt-proxy"
    # listen_addresses and block_ipv6 belong to the IP mode. A toml edited
    # on the sdcard (or copied from another phone) can carry the other
    # mode's values - ::1 in ipv4 mode, where loopback has no IPv6 and the
    # daemon cannot bind, so it never started and the failsafe opened DNS.
    apply_ip_mode
    stop_daemon
    check_health_prereqs
  elif [ "$_lists_changed" -eq 1 ]; then
    log_info "lists changed, reloading dnscrypt-proxy"
    reload_daemon
    case $? in
      0) log_info "reload confirmed by dnscrypt-proxy" ;;
      1) log_warn "dnscrypt-proxy did not acknowledge the reload - restarting it so the new lists take effect"
         stop_daemon ;;
    esac
  fi
  unset _toml_changed _lists_changed _custom_changed
}

# -----------------------------------------------
# Status line in the manager
# -----------------------------------------------
LAST_STATUS=""
update_module_status() {
  case "$H_STATE" in
    working)  _s="Working 🌬🌬🌬" ;;
    running)  _s="Running 🌬 (resolution not verifiable)" ;;
    degraded) _s="Degraded ⚠️ protected, but upstream not reachable" ;;
    hung)     _s="Not responding ⚠️ restarting" ;;
    failsafe) _s="Failsafe 📵 DNS unprotected" ;;
    paused)   _s="Paused ⏸ DNS unencrypted for now" ;;
    starting) _s="Starting ⏳" ;;
    *)        _s="Not Working 📵❌📵" ;;
  esac
  if [ "$_s" != "$LAST_STATUS" ]; then
    set_module_status "$_s"
    LAST_STATUS="$_s"
  fi
  unset _s
}

# -----------------------------------------------
# Automatic blocklist update (BLOCKLIST_AUTO = daily | weekly | off).
# Checked every ~10 minutes. Wall-clock time is right here: the interval
# is days and has to survive reboots. It is only trusted once the clock
# has been set (anything before 2023 means it has not), and only while
# DNS is actually resolving. A failed attempt waits an hour before the
# next one instead of retrying every ten minutes.
# -----------------------------------------------
auto_update_check() {
  case "$BLOCKLIST_AUTO" in
    daily)  _iv=86400 ;;
    weekly) _iv=604800 ;;
    *) return 0 ;;
  esac
  [ "$H_STATE" = "working" ] || { unset _iv; return 0; }
  _now=$(date +%s)
  [ "$_now" -gt 1672531200 ] || { unset _iv _now; return 0; }
  _last=$(cat "$BL_LAST_EPOCH" 2>/dev/null); _last=$((_last + 0))
  _att=$(cat "$BL_LAST_ATTEMPT" 2>/dev/null); _att=$((_att + 0))
  if [ $((_now - _last)) -ge "$_iv" ] && [ $((_now - _att)) -ge 3600 ] && ! update_running; then
    log_info "automatic blocklist update ($BLOCKLIST_AUTO) starting"
    start_update_worker --auto
  fi
  unset _iv _now _last _att
}

HEALTH_LAST=""
compute_state() { # from what this pass has seen (LST), nothing is started here
  if [ "$LST" = 0 ]; then
    if [ "$FAILSAFE_TRIGGERED" -eq 1 ]; then H_STATE="failsafe"; else H_STATE="down"; fi
  elif is_paused; then
    H_STATE="paused"
  elif [ "$LIVENESS" = "silent" ]; then
    H_STATE="hung"
  else
    case "$RESOLVING" in
      ok)               H_STATE="working" ;;
      noanswer|silent)  H_STATE="degraded" ;;
      *)                H_STATE="running" ;;
    esac
  fi
}

# -----------------------------------------------
# Leftovers from r11 and earlier: the busybox httpd on :5556 and the
# metrics.json it served are gone - the WebUI talks to ctl.sh through the
# root manager now, and reads the metrics itself only while it is open.
# -----------------------------------------------
if [ -f "$HTTPD_PIDFILE" ]; then
  _old=$(cat "$HTTPD_PIDFILE" 2>/dev/null)
  if [ -n "$_old" ] && tr '\0' ' ' 2>/dev/null < "/proc/$_old/cmdline" | grep -q 'httpd.*5556'; then
    kill "$_old" 2>/dev/null
  fi
  rm -f "$HTTPD_PIDFILE"
  unset _old
fi
rm -f "$WEBROOT/metrics.json" "$WEBROOT/metrics.json.tmp" 2>/dev/null

# post-fs-data applied the IP mode at boot; this covers a watchdog started
# by hand, or a settings change made between the two.
if [ "$(ip_mode_applied)" = "none" ] || [ "$(ip_mode_applied | sed 's/-limited$//')" != "$IP_MODE" ]; then
  apply_ip_mode
fi

# Not the time in whole seconds: two changes within one second look the same
# there, and the second one was missed. ctl.sh replaces the file, so its inode
# number changes as well.
conf_stamp() { stat -c '%y %i' "$CONF" 2>/dev/null || mtime_of "$CONF"; }
CONF_MTIME=$(conf_stamp)
CONF_NOW=$CONF_MTIME
LIVE_FAILS=0
ANSWERED=0
START_FAILS=0
SD_SEEDED=0
IPV6_HINTED=0

# -----------------------------------------------
# Events (2.1.22-r2). The watchdog used to look at everything every 10 s and
# in a quiet minute only found out that nothing had changed. Now it sleeps in
# one "read" on a FIFO - a shell builtin, no program is started - and these
# write a line into it:
#   ip monitor rule   Android's netd changes the routing rules on every
#                     network change: Wi-Fi, mobile data, VPN, tethering, IMS.
#   inotifyd          settings.conf changed; a file on the sdcard was edited;
#                     someone used iptables: every iptables and ip6tables
#                     command, netd's too, opens and closes one lock file
#                     (iptables-save does not, so a look does not wake us)
#   the daemon        "dead" the moment it exits (see start_daemon)
#   ctl.sh            "wake" after it stopped the daemon or changed something,
#                     "ui" while the WebUI is open
# Without one of the two watchers the old way takes over: look more often.
# -----------------------------------------------
FEED_FILE="$STATE_DIR/watchdog.feeds"
# Left over from a killed watchdog. Android gives the number of an ended process
# to another program, and other modules run inotifyd too: only ours is stopped.
for _p in $(cat "$FEED_FILE" 2>/dev/null); do
  case "$(tr '\0' ' ' 2>/dev/null < "/proc/$_p/cmdline")" in
    # (busybox cuts its own arguments at the ":")
    *"$SYS_IP monitor rule "* | *"inotifyd - $DATA_DIR"[:\ ]*) kill "$_p" 2>/dev/null ;;
  esac
done
unset _p
rm -f "$WATCHDOG_FIFO"
if mkfifo -m 600 "$WATCHDOG_FIFO" 2>/dev/null && [ -p "$WATCHDOG_FIFO" ]; then
  FIFO_OK=1
  exec 3<>"$WATCHDOG_FIFO"   # read-write: never blocks, never sees an end
else
  FIFO_OK=0
  exec 3</dev/null
  log_warn "no event pipe - checking every $PACE s instead"
fi

NET_PID=""
INO_PID=""
INO_SD=0
INO_BIN=""
if [ -n "$BB" ] && "$BB" --list 2>/dev/null | grep -qx inotifyd; then INO_BIN="$BB inotifyd"
elif command -v inotifyd >/dev/null 2>&1; then INO_BIN=inotifyd; fi
# The real folder below /storage: events arrive there whoever writes.
SD_REAL="/data/media/0/dnscrypt-proxy"
# The lock of iptables. LOCK_OK=1 once an event from it was seen: until then,
# and on a system that locks elsewhere, the look every $LOOK s stays.
XT_LOCK="${DNSC_XTLOCK:-/system/etc/xtables.lock}"
[ -f "$XT_LOCK" ] || XT_LOCK=""
LOCK_OK=0; LOCK_TRIES=0; LOCK_DUE=0; LOCK_GAP=1; LOCK_LAST=0
# Screen: the backlight is 0 when it is off.
SCR_F=""
for _p in "${DNSC_BACKLIGHT:-}" /sys/class/backlight/*/brightness /sys/class/leds/lcd-backlight/brightness; do
  [ -n "$_p" ] && [ -r "$_p" ] && { SCR_F=$_p; break; }
done
unset _p

alive() { # <pid>: running, not a zombie. Builtins only.
  [ -n "$1" ] && read -r _al 2>/dev/null < "/proc/$1/stat" || return 1
  case "${_al##*) }" in Z* | X*) return 1 ;; esac
  return 0
}
# (Re)start what is not running. Called at every look: two tests when all is well.
FEED_TRIES=0
feeds_check() {
  [ "$FIFO_OK" = 1 ] || return 0
  _fw=0
  if [ "$NET_PID" != off ] && ! alive "$NET_PID"; then
    if [ "$FEED_TRIES" -ge 5 ]; then
      NET_PID=off
      log_warn "ip monitor does not run here - checking the network every $PACE s instead"
    else
      FEED_TRIES=$((FEED_TRIES + 1))
      "$SYS_IP" monitor rule >&3 2>/dev/null </dev/null &
      NET_PID=$!; _fw=1
    fi
  fi
  _fs=0; sd_ready && [ -d "$SD_DIR" ] && _fs=1
  if [ -n "$INO_BIN" ] && { [ "$_fs" != "$INO_SD" ] || ! alive "$INO_PID"; }; then
    [ -n "$INO_PID" ] && kill "$INO_PID" 2>/dev/null
    _fd=$SD_REAL; [ -d "$_fd" ] || _fd=$SD_DIR
    if [ "$_fs" = 1 ]; then set -- "$DATA_DIR:wy" "$_fd:wymndx"; else set -- "$DATA_DIR:wy"; fi
    [ -n "$XT_LOCK" ] && set -- "$@" "$XT_LOCK:0w"
    # shellcheck disable=SC2086
    $INO_BIN - "$@" >&3 2>/dev/null </dev/null &
    INO_PID=$!; INO_SD=$_fs; _fw=1; SYNC_AT=0
    LOCK_OK=0; LOCK_TRIES=0
  elif [ "$LOCK_OK" = 0 ] && [ -n "$XT_LOCK" ] && [ "$LOCK_TRIES" -lt 5 ]; then
    # does it tell? A question that changes nothing, the event is the answer
    LOCK_TRIES=$((LOCK_TRIES + 1))
    iptables -t nat -C OUTPUT -j DNSC_NONE >/dev/null 2>&1
  fi
  [ "$_fw" = 1 ] && echo "$NET_PID $INO_PID" > "$FEED_FILE" 2>/dev/null
  unset _fw _fs _fd
}

set_now() { read -r NOW _ 2>/dev/null < /proc/uptime; NOW=${NOW%%.*}; }

# One line from the pipe -> what has to be done now. When the time of a "read"
# runs out in the middle of a line, the shell drops what it had: the rest of
# the line comes with the next read. So a line may lack its beginning.
on_event() { # <line>
  case "$1" in
    ui)
      UI_UNTIL=$((NOW + UI_KEEP))
      [ "$PROBE_AT" -gt $((PROBED_AT + PACE)) ] && PROBE_AT=$((PROBED_AT + PACE))
      [ "$LOOK_AT" -gt $((LOOKED_AT + PACE)) ] && LOOK_AT=$((LOOKED_AT + PACE)) ;;
    wake) WOKE=1 ;;
    dead) LOOK_AT=0 ;;
    *settings.conf*) LOOK_AT=0 ;;
    "x	"*) INO_SD=gone; LOOK_AT=0 ;;             # the sdcard folder was deleted: watch it anew
    *from* | *lookup*)
      # a routing rule: look now and again after 2, 4, 8, 16 s - netd writes
      # the firewall some seconds later - then ask a server
      LOOK_STEP=1; LOOK_AT=$((NOW + 1)); PROBE_AT=$((NOW + 3)); BAD_PROBES=0 ;;
    *k)                                        # /system/etc/xtables.lock
      # Someone used iptables. Often only a question, and our own checks end
      # up here too: every look that finds nothing doubles the gap to the next
      # one, up to $PACE s. A change, or $LOOK quiet seconds, and it is 1 s again.
      LOCK_OK=1; LOCK_DUE=1
      [ $((NOW - LOCK_LAST)) -ge "$LOOK" ] && LOCK_GAP=1
      LOCK_LAST=$NOW
      [ "$LOOK_AT" -gt $((LOOKED_AT + LOCK_GAP)) ] && LOOK_AT=$((LOOKED_AT + LOCK_GAP)) ;;
    *"$DATA_DIR"*) : ;;                       # our own toml and list writes
    *dnscrypt-proxy*) SYNC_AT=$((NOW + 2)) ;;  # sdcard folder; an editor writes in steps
    *) LOOK_AT=0; SYNC_AT=$((NOW + 2)) ;;      # the end of some line: look at all
  esac
}

# Between two looks, without starting a program: queries that wait in the
# daemon's port twice in a row (a second apart) mean that it does not read
# them, so ask it now. No port: look now. Screen on: a fresher answer.
PEEK_AT=0; STUCK=0
peek() {
  PEEK_AT=$((NOW + PEEK))
  if [ -n "$SCR_F" ] && read -r _kb 2>/dev/null < "$SCR_F"; then
    if [ "${_kb:-0}" = 0 ]; then PEEK_AT=$((NOW + PEEK_OFF))
    elif [ "$PROBE_AT" -gt $((PROBED_AT + PROBE_SCR)) ]; then PROBE_AT=$((PROBED_AT + PROBE_SCR)); fi
  fi
  # a watcher gone, or the sdcard folder came back: feeds_check in the look
  { [ "$NET_PID" = off ] || alive "$NET_PID"; } && { [ -z "$INO_BIN" ] || alive "$INO_PID"; } || LOOK_AT=0
  [ "$INO_SD" = 0 ] && [ "$SD_SEEDED" = 1 ] && [ -n "$INO_BIN" ] && [ -d "$SD_DIR" ] && LOOK_AT=0
  _kl=0; _kq=0
  while read -r _ _ka _ _ks _kw _; do
    case "$_ka $_ks" in
      *:14EA\ 07) _kl=1; case "$_kw" in *:00000000) ;; *) _kq=1 ;; esac ;;
    esac
  done 2>/dev/null < /proc/net/udp
  [ "$_kl" = 1 ] || is_listening || LOOK_AT=0
  if [ "$_kq" = 0 ]; then STUCK=0
  elif [ "$STUCK" = 0 ]; then STUCK=1; PEEK_AT=$((NOW + 1))
  elif [ $((NOW - PROBED_AT)) -ge "$PACE" ]; then PROBE_AT=0; fi
  unset _kl _kq _ka _ks _kw _kb
}

# Sleep until the next deadline or event. The peeks happen in here.
wait_event() {
  set_now
  while :; do
    _wn=$LOOK_AT
    if [ "$LST" = 1 ]; then _wx=$PROBE_AT; else _wx=$START_AT; fi
    for _wx in "$_wx" "$HOUSE_AT" "$SYNC_AT" "$PAUSE_END"; do
      [ "$_wx" -lt "$_wn" ] && _wn=$_wx
    done
    [ "$NOW" -lt "$CAP_FAST_UNTIL" ] && [ $((NOW + 2)) -lt "$_wn" ] && _wn=$((NOW + 2))
    _wk=0
    if [ "$FIFO_OK" = 1 ] && [ "$LST" = 1 ]; then
      [ "$PEEK_AT" -gt "$NOW" ] || PEEK_AT=$((NOW + PEEK))
      [ "$PEEK_AT" -lt "$_wn" ] && { _wn=$PEEK_AT; _wk=1; }
    fi
    _wt=$((_wn - NOW))
    [ "$_wt" -lt 1 ] && _wt=1
    [ "$WOKE" = 1 ] && return 0
    if [ "$FIFO_OK" = 0 ]; then
      sleep "$_wt" &
      wait $! 2>/dev/null; kill $! 2>/dev/null
      return 0
    fi
    _wb=$NOW; EV=""
    read -t "$_wt" -r EV <&3
    set_now
    [ -z "$EV" ] || break
    [ "$WOKE" = 1 ] && return 0
    # a read that returns at once without a line must never turn into a loop
    [ "$NOW" = "$_wb" ] && sleep 1
    [ "$_wk" = 1 ] || return 0
    [ "$NOW" -ge "$PEEK_AT" ] && peek
    { [ "$NOW" -ge "$LOOK_AT" ] || [ "$NOW" -ge "$PROBE_AT" ]; } && return 0
  done
  on_event "$EV"
  # netd changes ten or twenty rules in one go: take what comes within a
  # second, for 3 s at most. Not when someone is waiting for us.
  _wb=$NOW
  while [ "$WOKE" = 0 ] && [ $((NOW - _wb)) -lt 3 ]; do
    case "$EV" in ui | dead | *settings.conf*) break ;; esac
    EV=""; read -t 1 -r EV <&3
    [ -n "$EV" ] || break
    set_now; on_event "$EV"
  done
}

# -----------------------------------------------
# Is there anything to do? Checking every rule takes 60-90 small programs. So
# a look first takes one picture of everything those checks read - all
# firewall rules, the routing rules (= networks), IP mode, settings, daemon up
# or down. Same picture as at the last look: they would find the same again
# and are skipped. Any difference, in whatever rule: all of them run. They
# also run every $FULL s (things outside the picture), when working DNS stops
# working, while something is in progress (*_BUSY), during a pause, and when
# ctl.sh woke the watchdog. The picture is the one from BEFORE the checks:
# when they change a rule, the next look sees a difference and checks again.
# -----------------------------------------------
UPKEEP_LAST=""
# One awk for all of it, every program counts here. Its last line is not part
# of the picture: "@port <open> <queries waiting>". A daemon that hangs leaves
# the queries of the apps in its socket's queue (column 5 of /proc/net/udp,
# tx:rx) - then the probe goes out at once. busybox' ip: it prints numbers
# for the tables, which is fine here, and starts four times cheaper than
# Android's (measured on the phone: 3 against 13 ms; each *-save 15).
LOOK_IP="$SYS_IP"
if [ -n "$BB" ] && [ -n "$("$BB" ip rule 2>/dev/null)" ]; then LOOK_IP="$BB ip"; fi
world_state() {
  [ -n "$IPTS4_BIN" ] && [ -n "$IPTS6_BIN" ] || return 0
  # without the packet counters and dates, which change all the time
  # shellcheck disable=SC2086
  { "$IPTS4_BIN"; "$IPTS6_BIN"; $LOOK_IP rule; $LOOK_IP -6 rule; } 2>/dev/null | awk '
    u { if ($2 ~ /:14EA$/ && $4 == "07") { l = 1; split($5, q, ":"); if (q[2] !~ /^0*$/) w = 1 }; next }
    /^#/ { next }
    /^:/ { print $1, $2; next }
    /--quota [0-9]/ { sub(/--quota [0-9]+/, "--quota") }
    { print }
    END { print "@port", l + 0, w + 0 }' u=1 /proc/net/udp u=0 -
}
upkeep_due() {
  _um=""; [ -f "$IP_MODE_FILE" ] && read -r _um 2>/dev/null < "$IP_MODE_FILE"
  _uw=$(world_state)
  _ud=${_uw##*@port }; _uw=${_uw%@port *}
  # the port, and whether someone waits in it
  QUEUED=0
  case "$_ud" in
    "1 1") QUEUED=1; LST=1 ;;
    "1 0") LST=1 ;;
    *) if is_listening; then LST=1; else LST=0; fi ;;
  esac
  _uk="$LST|$_um|$CONF_NOW|$_uw"
  _ur=1; CHANGED=0
  [ "$_uk" = "$UPKEEP_LAST" ] || CHANGED=1
  if [ -z "$_uw" ] || [ "$CHANGED" = 1 ] || [ "$NOW" -ge "$FULL_AT" ] || \
     [ "$WOKE" = 1 ] || [ "$CAP_BUSY" = 1 ] || [ -f "$PAUSE_FILE" ] || [ "$NOW" -lt "$CAP_FAST_UNTIL" ] || \
     { [ "$_um" = ipv4 ] && { [ "$V6C_BUSY" = 1 ] || [ "$IPV6_PER_IFACE_ENFORCE" = 1 ]; }; }; then
    _ur=0
  fi
  UPKEEP_LAST=$_uk
  unset _um _uw _ud _uk
  return $_ur
}

QUEUED=0
UI_UNTIL=0
LOOK_AT=0; LOOKED_AT=0; LOOK_STEP=1
PROBE_AT=0; PROBED_AT=0; BAD_PROBES=0
FULL_AT=0; HOUSE_AT=0; SYNC_AT=0; START_AT=0
NEVER=2000000000     # mksh counts in 32 bits
PAUSE_END=$NEVER
LST=0
WOKE=0
is_listening && LST=1

# -----------------------------------------------
# Main loop
# -----------------------------------------------
while true; do
  set_now
  ipt_snap_stale               # fresh lock-free snapshot for this pass

  # ── Daemon up? ──
  # After three failed starts in a row (a broken toml, a missing binary)
  # retry once a minute: the daemon's own error is already in the log,
  # repeating it every 10 seconds only buries it.
  if ! alive "$DPID"; then
    DPID=""; LST=0
    # one we did not start (by hand, or a second copy) may hold the port
    if is_listening; then DPID=$(daemon_pid); [ -n "$DPID" ] && LST=1; fi
  fi
  if [ "$LST" = 0 ] && { [ "$NOW" -ge "$START_AT" ] || [ "$WOKE" = 1 ]; }; then
    [ -n "$DPID" ] && stop_daemon      # alive, but it lost its port
    if start_daemon; then
      START_FAILS=0; START_AT=0; LST=1
      PROBED_AT=$NOW; PROBE_AT=$((NOW + PACE)); BAD_PROBES=0
      [ "$RESOLVING" = ok ] && PROBE_AT=$((NOW + PROBE_OK))
    else
      DPID=""
      START_FAILS=$((START_FAILS + 1))
      [ "$START_FAILS" -eq 3 ] && log_error "dnscrypt-proxy failed to start 3 times in a row - retrying once a minute from now on"
      deadline_passed && failsafe_open_dns
      set_now
      if [ "$START_FAILS" -lt 3 ]; then START_AT=$((NOW + PACE)); else START_AT=$((NOW + RETRY_SLOW)); fi
    fi
    set_now
    LOOK_AT=0; LOOK_STEP=1
  fi

  # ── Pause over? ──
  PAUSE_END=$NEVER
  if [ -f "$PAUSE_FILE" ]; then
    read -r PAUSE_END 2>/dev/null < "$PAUSE_FILE"
    case "$PAUSE_END" in '' | *[!0-9]*) PAUSE_END=0 ;; esac
    if [ "$NOW" -ge "$PAUSE_END" ]; then
      PAUSE_END=$NEVER
      [ "$LST" = 1 ] && LOOK_AT=0   # daemon down: ended when it is back
    fi
  fi

  # ── Look: port, settings, rules ──
  UPKEEP=0
  # The WebUI waits a second for a sign of life, and the checks may take longer.
  [ "$WOKE" = 0 ] && [ "$LST" = 1 ] && [ "$NOW" -lt "$UI_UNTIL" ] && [ "$NOW" -ge "$LOOK_AT" ] && write_health
  if [ "$NOW" -ge "$LOOK_AT" ] || [ "$WOKE" = 1 ]; then
    # settings.conf: inotify tells (LOOK_AT=0), else it is looked at every time
    if [ "$LOOK_AT" = 0 ] || [ "$WOKE" = 1 ] || [ "$NOW" -ge "$FULL_AT" ] || ! alive "$INO_PID"; then
      CONF_NOW=$(conf_stamp)
    fi
    _was=$LST
    upkeep_due && UPKEEP=1
    [ "$_was" = 1 ] && [ "$LST" = 0 ] && continue
    [ "$QUEUED" = 1 ] && [ $((NOW - PROBED_AT)) -ge "$PACE" ] && PROBE_AT=0
    [ "$NOW" -ge "$FULL_AT" ] && FULL_AT=$((NOW + FULL))
    feeds_check
    LOOKED_AT=$NOW
    [ "$CHANGED" = 1 ] && [ "$RESOLVING" != ok ] && [ "$PROBE_AT" -gt $((NOW + 2)) ] && PROBE_AT=$((NOW + 2))
    if [ "$LOCK_DUE" = 1 ]; then   # was the use of iptables worth this look?
      LOCK_DUE=0
      if [ "$CHANGED" = 1 ]; then LOCK_GAP=1; else LOCK_GAP=$((LOCK_GAP * 2)); [ "$LOCK_GAP" -le "$PACE" ] || LOCK_GAP=$PACE; fi
    fi
    # settling after a change: 1, 2, 4, 8, 16 s, then the normal pace
    [ "$CHANGED" = 1 ] && [ "$LOOK_STEP" -gt 2 ] && LOOK_STEP=2
    _lm=$LOOK
    # (before the first unlock every pass also asks whether it happened)
    [ "$LOCK_OK" = 1 ] && [ "$SD_SEEDED" = 1 ] && alive "$INO_PID" && _lm=$LOOK_LOCK
    if [ "$NOW" -lt "$UI_UNTIL" ] || [ "$FIFO_OK" = 0 ] || [ "$NET_PID" = off ]; then _lm=$PACE; fi
    [ "$LOOK_STEP" -lt "$LOOK" ] && [ "$LOOK_STEP" -lt "$_lm" ] && _lm=$LOOK_STEP
    LOOK_AT=$((NOW + _lm))
    [ "$LOOK_STEP" -lt "$LOOK" ] && LOOK_STEP=$((LOOK_STEP * 2))
    unset _lm
  elif [ "$NOW" -lt "$CAP_FAST_UNTIL" ] && [ ! -f "$PAUSE_FILE" ]; then
    # A network just came or went: the Wi-Fi login check alone, every 2 s
    # (Android checks a new Wi-Fi within seconds).
    cap_sync
  fi

  if [ "$LST" = 1 ] && [ "$UPKEEP" = 1 ]; then
    # ── Rule maintenance, at any change ──
    # netd rebuilds these chains on connectivity changes, VPN start and
    # tethering toggles. Reinstall on the strength of the port being open
    # alone - never gate this on a probe that itself needs the rules.
    if [ -f "$PAUSE_FILE" ]; then
      if is_paused; then
        # Paused from the WebUI: keep the redirect off, and make sure it
        # is off even if something else reinstalled it meanwhile.
        rules_dns_any_present && rules_remove_dns paused
      else
        rm -f "$PAUSE_FILE"
        log_info "pause ended - protection resumed"
        rules_install_dns
      fi
    elif ! rules_dns_present && [ ! -f "$PAUSE_FILE" ]; then
      log_info "DNS redirect missing (netd flush or failsafe), reinstalling"
      rules_install_dns
      failsafe_clear
    fi
    [ "$QUIC_BLOCK" = "1" ] && rules_install_quic
  fi
  if [ "$UPKEEP" = 1 ]; then
    # ── Hotspot clients, daemon up or not ──
    # Clients go through the phone's own DNS forwarder, which goes through
    # the same redirect as the phone: while the daemon is down they are
    # exactly as (un)protected as the phone. Pause and the switches are
    # handled inside.
    hotspot_sync
    # ── Wi-Fi login pages (captive portals), unless paused ──
    # Not gated on the daemon: at a hotel before the login it cannot reach a
    # server and may not even listen yet.
    [ -f "$PAUSE_FILE" ] || cap_sync
    # ── IPv4-only mode ── The mode is read again inside the lock: a switch
    # from the WebUI may just have ended it (see apply_ip_mode).
    if [ "$(ip_mode_applied)" = "ipv4" ]; then
      _pid_lock "$IPM_LOCK"
      ipt_snap_stale
      enforce_ipv6_disable
      # Carrier IPv6 (IMS / VoLTE), at any change of the networks
      [ "$(ip_mode_applied)" = "ipv4" ] && v6c_sync
      rm -rf "$IPM_LOCK" 2>/dev/null
    fi
    # still waiting for an answer from Android: not later than the old pace
    if [ "$CAP_BUSY" = 1 ] || { [ "$V6C_BUSY" = 1 ] && [ "$IP_MODE" = ipv4 ]; }; then
      [ "$LOOK_AT" -gt $((NOW + PACE)) ] && LOOK_AT=$((NOW + PACE))
    fi
    alive "$DPID" || LST=0
  fi

  # ── Does it really resolve? ──
  # A real question to a server. Working DNS is asked again after 5 minutes
  # (1 minute while the screen is on), at every network change, when queries
  # pile up in the daemon's port, and every 10 s while the WebUI is open. Without an answer it is asked every
  # 10 s, later once a minute; offline not at all (the network's return is an
  # event).
  if [ "$LST" = 1 ] && [ "$NOW" -ge "$PROBE_AT" ]; then
    _was=$RESOLVING
    # the WebUI is waiting for a sign of life, and a probe takes 3 s
    [ "$NOW" -lt "$UI_UNTIL" ] && write_health
    if [ "$LIVE_FAILS" = 0 ]; then
      probe_resolution
    else
      Q_LEN=0; RESOLVING=silent    # maybe hung: only the local question, it is quicker
    fi
    PROBED_AT=$NOW
    ANSWERED=0
    if [ "$RESOLVING" = ok ] || [ "${Q_LEN:-0}" -gt 0 ]; then
      ANSWERED=1; LIVENESS=ok; LIVE_FAILS=0
    fi
    _nx=$PACE
    case "$RESOLVING" in
      ok) RESOLVED_AT=$NOW; BAD_PROBES=0; _nx=$PROBE_OK ;;
      unknown) _nx=$RETRY_SLOW ;;
      noanswer) [ -z "$Q_RCODE" ] && _nx=$PROBE_OK ;;   # offline, nothing was asked
    esac
    case "$RESOLVING" in
      noanswer | silent)
        BAD_PROBES=$((BAD_PROBES + 1))
        [ "$BAD_PROBES" -gt 6 ] && [ "$_nx" = "$PACE" ] && _nx=$RETRY_SLOW
        # lost: is it a login page or a new carrier network? Look at all.
        [ "$_was" = ok ] && { FULL_AT=0; LOOK_AT=0; } ;;
    esac
    if [ "$RESOLVING" = silent ]; then
      # ── No answer at all: does the daemon still live? ── Asked for a name
      # it answers itself, so this is true without internet too.
      probe_liveness
      set_now; PROBED_AT=$NOW      # these took up to 10 s
      if [ "$LIVENESS" = silent ]; then
        LIVE_FAILS=$((LIVE_FAILS + 1)); _nx=$LIVE_GAP
        # could not be restarted (switched off, or too often): no hurry
        [ "$LIVE_FAILS" -gt "$LIVE_FAIL_MAX" ] && _nx=$PACE
        log_warn "dnscrypt-proxy did not answer a local query ($LIVE_FAILS/$LIVE_FAIL_MAX)"
      else
        [ "$LIVE_FAILS" -gt 0 ] && _nx=1   # alive again: does it resolve?
        LIVE_FAILS=0
      fi
    fi
    [ "$NOW" -lt "$UI_UNTIL" ] && [ "$_nx" -gt "$PACE" ] && _nx=$PACE
    PROBE_AT=$((NOW + _nx))
    unset _nx _was

    if [ "$LIVE_FAILS" -ge "$LIVE_FAIL_MAX" ] && [ "$HEALTH_AUTORESTART" -eq 1 ]; then
      if restart_budget_ok; then
        log_warn "dnscrypt-proxy is holding :$LISTEN_PORT but not answering - restarting it"
        HEALTH_RESTARTS=$((HEALTH_RESTARTS + 1))
        LAST_RESTART_REASON="hung"
        LIVE_FAILS=0
        H_STATE="hung"
        update_module_status
        write_health
        stop_daemon
        START_AT=0
        continue
      elif [ "$BUDGET_WARNED" -eq 0 ]; then
        log_error "dnscrypt-proxy keeps hanging: $RESTART_BUDGET restarts in $((RESTART_WINDOW / 60)) minutes. Not restarting again until the window passes - check the lines above for the cause."
        BUDGET_WARNED=1
      fi
    fi

    # ── IPv4 mode on a network without IPv4? Say so, once per boot. ──
    if [ "$IPV6_HINTED" -eq 0 ] && [ "$BAD_PROBES" -ge 5 ] && deadline_passed && \
       [ "$(ip_mode_applied)" = "ipv4" ] && has_live_interface && ! net_has_ipv4; then
      log_warn "no IPv4 address on this network and nothing resolves. If your carrier is IPv6-only, switch the IP mode to 'IPv6 compatible' in the WebUI (System tab)."
      IPV6_HINTED=1
    fi
  fi

  # No failsafe here. The daemon can be down at this point for a good
  # reason - ctl.sh just stopped it for a restart or an IP mode switch - and
  # opening DNS then meant a few seconds of plaintext on every restart. The
  # failsafe fires where it belongs: when an actual start attempt fails
  # (top of the loop). The daemon is started again on the next pass.

  compute_state
  update_module_status
  # Written after a probe, when the state changed, when the rules were checked
  # and while the WebUI is open; a quiet look has nothing new to say. (ctl.sh
  # wakes the watchdog first, so what it shows is never old.)
  if [ "$PROBED_AT" = "$NOW" ] || [ "$UPKEEP" = 1 ] || [ "$H_STATE" != "$HEALTH_LAST" ] || \
     { [ "$LOOKED_AT" = "$NOW" ] && [ "$NOW" -lt "$UI_UNTIL" ]; }; then
    write_health
    HEALTH_LAST=$H_STATE
  fi
  WOKE=0

  # ── Settings changed? A stale QUIC_BLOCK here would put back a rule the
  # user just switched off. ──
  if [ "$CONF_NOW" != "$CONF_MTIME" ]; then
    [ -n "$CONF_MTIME" ] && log_info "settings file changed - reloaded"
    CONF_MTIME=$CONF_NOW
    UPKEEP_LAST=""; LOOK_AT=0   # this look's checks still used the old settings
    load_settings
    check_health_prereqs
    [ "$QUIC_BLOCK" = "1" ] || rules_remove_quic
    command -v bl_catalog_reset >/dev/null 2>&1 && bl_catalog_reset
    _applied=$(ip_mode_applied)
    if [ "${_applied%-limited}" != "$IP_MODE" ]; then
      apply_ip_mode
      if [ "$APPLY_RESTART" = "1" ] && is_listening; then
        log_info "restarting dnscrypt-proxy for the new IP mode"
        stop_daemon
      fi
    fi
    unset _applied
  fi

  # ── sdcard: once after the first unlock, then when a file there changed ──
  # (no inotifyd: every minute). A custom list that had to wait for a running
  # blocklist job is applied here as well.
  if [ "$NOW" -ge "$SYNC_AT" ] || [ "$SD_SEEDED" -eq 0 ] || [ -f "$BL_REBUILD_PENDING" ]; then
    if sd_ready; then
      if [ "$SD_SEEDED" -eq 0 ]; then
        seed_sdcard && SD_SEEDED=1
        feeds_check
      fi
      sync_from_sdcard
      SYNC_AT=$NEVER
      if [ "$INO_SD" = 0 ] || ! alive "$INO_PID"; then SYNC_AT=$((NOW + SYNC)); fi
    else
      SYNC_AT=$NEVER              # SD_SEEDED=0 tests again at every pass
    fi
  fi

  # ── Log rotation and auto-update check, every 10 minutes ──
  if [ "$NOW" -ge "$HOUSE_AT" ]; then
    HOUSE_AT=$((NOW + HOUSE))
    rotate_log
    auto_update_check
    # a watcher that stopped now and then may start again
    FEED_TRIES=0; [ "$NET_PID" = off ] && { NET_PID=""; FEED_TRIES=4; }
  fi

  wait_event
done
