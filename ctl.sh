#!/system/bin/sh
# ctl.sh - command-line control for dnscrypt-proxy-android.
#
# Everything the WebUI does goes through here, and every command can be
# run by hand from a root shell:
#
#   su -c '/system/bin/sh /data/adb/modules/dnscrypt-proxy-android/ctl.sh status'
#
# Output is key=value, one per line, so it parses the same in the WebUI,
# in a script and by eye. Exit code 0 = ok, 1 = failed, 2 = usage error.

MODDIR=${0%/*}
case "$MODDIR" in
  /*) : ;;
  *) MODDIR="$(cd "$MODDIR" 2>/dev/null && pwd)" ;;
esac

if [ ! -f "$MODDIR/sh/common.sh" ]; then
  echo "ok=0"
  echo "error=sh/common.sh missing - reflash the module"
  exit 1
fi
# shellcheck source=/dev/null
. "$MODDIR/sh/common.sh"
# shellcheck source=/dev/null
[ -f "$MODDIR/sh/blocklist.sh" ] && . "$MODDIR/sh/blocklist.sh"
# shellcheck source=/dev/null
[ -f "$MODDIR/sh/tools.sh" ] && . "$MODDIR/sh/tools.sh"
# shellcheck source=/dev/null
[ -f "$MODDIR/sh/resolvers.sh" ] && . "$MODDIR/sh/resolvers.sh"
load_settings

if [ "$(id -u 2>/dev/null)" != "0" ]; then
  echo "ok=0"
  echo "error=must run as root"
  exit 1
fi

yn() { if "$@" >/dev/null 2>&1; then echo 1; else echo 0; fi; }

health_get() { # <key>
  sed -n "s/^$1=//p" "$HEALTH_FILE" 2>/dev/null | head -n 1
}

# The watchdog sleeps while nothing happens: tell it that somebody is looking,
# and wait a moment for new numbers when the last ones are old.
health_fresh() {
  wake_watchdog ui
  _ht=$(health_get tick_at); _hn=0
  [ $(( $(mono_now) - ${_ht:-0} )) -gt 12 ] || { unset _ht _hn; return 0; }
  while [ "$_hn" -lt 10 ] && [ "$(health_get tick_at)" = "$_ht" ]; do
    sleep 0.1 2>/dev/null || break
    _hn=$((_hn + 1))
    [ "$_hn" = 5 ] && wake_watchdog ui   # a line can get lost when a read times out
  done
  unset _ht _hn
}

# ── status ───────────────────────────────────────────────────────────────────
cmd_status() {
  health_fresh
  _now=$(mono_now)

  echo "version=$(sed -n 's/^version=//p' "$MODPROP" 2>/dev/null)"
  echo "version_code=$(sed -n 's/^versionCode=//p' "$MODPROP" 2>/dev/null)"
  echo "binary_version=$("$DNSCRYPT_BIN" -version 2>/dev/null | head -n 1)"

  # Processes
  _wd=$(watchdog_pid)
  echo "watchdog=$([ -n "$_wd" ] && echo running || echo stopped)"
  echo "watchdog_pid=${_wd:-}"
  _dp=$(daemon_pid)
  echo "daemon=$([ -n "$_dp" ] && echo running || echo stopped)"
  echo "daemon_pid=${_dp:-}"
  _started=$(health_get daemon_started)
  if [ -n "$_dp" ] && [ "${_started:-0}" -gt 0 ]; then
    echo "daemon_uptime=$((_now - _started))"
  else
    echo "daemon_uptime=0"
  fi
  echo "listening=$(yn is_listening)"

  # What the watchdog last saw
  _tick=$(health_get tick_at)
  echo "state=$(health_get state)"
  echo "liveness=$(health_get liveness)"
  echo "resolving=$(health_get resolving)"
  echo "probe_tool=$(health_get probe_tool)"
  _res=$(health_get resolved_at)
  if [ "${_res:-0}" -gt 0 ]; then echo "resolved_ago=$((_now - _res))"; else echo "resolved_ago="; fi
  echo "health_restarts=$(health_get health_restarts)"
  echo "last_restart_reason=$(health_get last_restart_reason)"
  echo "health_restart_enabled=$(health_get health_restart_enabled)"
  echo "failsafe=$(health_get failsafe)"
  echo "paused_left=$(pause_left)"
  if [ "${_tick:-0}" -gt 0 ]; then echo "tick_age=$((_now - _tick))"; else echo "tick_age="; fi

  # Rules, checked live
  # (from the lock-free snapshot, r17)
  ipt_snap
  echo "rule_nat_v4=$(yn sn_has "$S4N" "$P_DNAT_UDP")"
  echo "rule_guard_v4=$(yn sn_has "$S4F" "$P_GUARD_UDP")"
  echo "rule_guard_v6=$(yn sn_has "$S6F" "$P_GUARD_UDP")"
  echo "rule_quic_v4=$(yn sn_has "$S4F" "$P_QUIC")"
  echo "rule_quic_v6=$(yn sn_has "$S6F" "$P_QUIC")"
  echo "ipv6_policy=$(printf '%s\n' "$S6F" | sed -n 's/^-P OUTPUT //p' | head -n 1)"
  echo "rule_nat_v6=$(yn sn_has "$S6N" "$P_R6_UDP")"
  # IPv4 only (r22): carrier service networks that keep IPv6 (IMS = VoLTE)
  echo "v6_carrier=$(v6c_list)"
  echo "rule_v6_carrier=$([ "$(sn_jumps "$S6F" OUTPUT "$V6C_OUT")" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  # Wi-Fi login (2.1.20-r1): networks Android has not validated yet, whose
  # own DNS answers Android's check and the login page ("netId:iface:kind")
  echo "captive=$(cap_list)"
  echo "rule_captive=$(yn sn_has "$S4N" "$P_CAPJ_UDP")"
  echo "captive_routes=$(_cap_rule_count -4)"

  # IP mode and the network it is running on
  echo "ip_mode=$IP_MODE"
  echo "ip_mode_effective=$(ip_mode_applied)"
  echo "ip6_nat=$(yn have_ip6_nat)"
  echo "net_ipv4=$(yn net_has_ipv4)"
  echo "net_ipv6=$(yn net_has_ipv6)"
  echo "net_clat=$(yn net_has_clat)"
  echo "net_iface=$(net_default_iface)"
  # VPN: Android's own (apps), else WG Shield's tunnel when it is up
  _wgi=$(wgs_installed); _wgs=""; [ "$_wgi" = enabled ] && _wgs=$(wgs_get state)
  if [ -n "$(vpn_table)" ]; then echo "vpn_active=1"; echo "vpn_ipv6=$(yn vpn_has_ipv6)"; echo "vpn_via=android"
  elif [ "$_wgs" = up ]; then
    echo "vpn_active=1"; echo "vpn_via=wg-shield"
    # WG Shield blocks IPv6 around a tunnel without IPv6 - no leak, only no IPv6
    if [ "$(wgs_get ipv6)" = tunnel ]; then echo "vpn_ipv6=1"; else echo "vpn_ipv6=0"; echo "vpn_v6_guarded=1"; fi
  else echo "vpn_active=0"; echo "vpn_ipv6=0"; echo "vpn_via="; fi
  echo "wgshield=$_wgi"
  echo "wgs_state=$_wgs"
  echo "wgs_tunnel=$([ -n "$_wgs" ] && wgs_get tunnel)"
  echo "wgs_ipv6=$([ -n "$_wgs" ] && wgs_get ipv6)"
  unset _wgi _wgs
  lanc_keys
  echo "owner_match=$([ -f "$OWNER_FLAG_FILE" ] && echo 0 || echo 1)"
  echo "rules_file=$RULES_OK"

  # Hotspot / tethering clients
  hs_summary

  # System
  echo "selinux=$(getenforce 2>/dev/null)"
  echo "private_dns=$(settings get global private_dns_mode 2>/dev/null)"
  echo "busybox=${BB:-none}"
  echo "live_interface=$(yn has_live_interface)"

  # Blocklist
  if [ -f "$BLOCKLIST" ]; then
    _n=$(wc -l 2>/dev/null < "$BLOCKLIST"); echo "blocklist_lines=$((_n + 0))"
  else
    echo "blocklist_lines=0"
  fi
  echo "blocklist_domains=$(blocklist_domains)"
  echo "blocklist_updated=$(cat "$LAST_UPDATE_FILE" 2>/dev/null)"

  # Settings
  for _k in $SETTINGS_KEYS; do
    eval "echo \"setting_$_k=\$$_k\""
  done

  echo "ok=1"
  unset _now _wd _dp _started _tick _res _n _k
}

# ── hotspot: tethering clients and the rules that cover them ────────────────
# on = rules in place for every tethered interface; armed = switched on,
# no tethering running; off = both switches off; paused; partial = a rule
# is missing (the watchdog repairs it within a tick).
hotspot_rules_state() {
  if [ "$HOTSPOT_DNS" != "1" ] && [ "$HOTSPOT_DOT" != "1" ]; then echo off; return; fi
  if is_paused; then echo paused; return; fi
  # A rebuild in progress (watchdog or a switch) is not a missing rule.
  _w=0
  while [ -d "$HS_LOCK" ] && [ "$_w" -lt 20 ]; do sleep 0.1 2>/dev/null || sleep 1; _w=$((_w + 1)); done
  ipt_snap
  _rs=$(hotspot_ifaces)
  if [ -z "$_rs" ]; then
    if [ "$(sn_jumps "$S4F" FORWARD "$HS_FWD")" -gt 0 ]; then echo armed; else echo partial; fi
    unset _rs; return
  fi
  _ok=1
  [ "$(sn_jumps "$S4F" FORWARD "$HS_FWD")" -gt 0 ] || _ok=0
  if [ "$S6OK" = 1 ]; then [ "$(sn_jumps "$S6F" FORWARD "$HS_FWD")" -gt 0 ] || _ok=0; fi
  for _i in $_rs; do
    if [ "$HOTSPOT_DNS" = "1" ]; then
      [ "$(sn_jumps "$S4N" PREROUTING "$HS_PRE")" -gt 0 ] || _ok=0
      sn_has "$S4N" "^-A $HS_PRE -i $_i -p udp( -m udp)? --dport 53 -j REDIRECT --to-ports 53\$" || _ok=0
    fi
    if [ "$HOTSPOT_DOT" = "1" ]; then
      sn_has "$S4F" "^-A $HS_FWD -i $_i -p tcp( -m tcp)? --dport 853 " || _ok=0
    fi
  done
  if [ "$_ok" = 1 ]; then echo on; else echo partial; fi
  unset _rs _ok _i _c _w
}

# Connected devices, into variables:
#   HS_N       connected right now (driver) or talking to us (fallback)
#   HS_RECENT  fallback only: seen lately, may already have left
#   HS_SRC     iw | neigh | mixed | '' (nobody)
#   HS_LIST    ip|mac;ip|mac  (for the WebUI)
#   HS_LINES   client=<state>,<mac>,<ip> lines
hs_clients_read() {
  HS_N=0; HS_RECENT=0; HS_SRC=""; HS_LIST=""; HS_LINES=""
  hotspot_clients > "$STATE_DIR/hotspot_clients.tmp" 2>/dev/null
  while read -r _st _mac _ip; do
    [ -n "$_mac" ] || continue
    HS_LINES="${HS_LINES}client=$_st,$_mac,$_ip
"
    case "$_st" in
      connected) HS_N=$((HS_N + 1)); _s=iw ;;
      active) HS_N=$((HS_N + 1)); _s=neigh ;;
      *) HS_RECENT=$((HS_RECENT + 1)); _s=neigh; continue ;;
    esac
    if [ -z "$HS_SRC" ]; then HS_SRC=$_s; elif [ "$HS_SRC" != "$_s" ]; then HS_SRC=mixed; fi
    HS_LIST="$HS_LIST${HS_LIST:+;}$_ip|$_mac"
  done < "$STATE_DIR/hotspot_clients.tmp"
  rm -f "$STATE_DIR/hotspot_clients.tmp"
  [ -z "$HS_SRC" ] && [ "$HS_RECENT" -gt 0 ] && HS_SRC=neigh
  unset _st _mac _ip _s
}

# The hotspot block of status / poll. Clients are only asked for while a
# tethering is running.
hs_summary() {
  _hs=$(hotspot_ifaces_line)
  echo "hotspot_ifaces=$_hs"
  echo "hotspot_rules=$(hotspot_rules_state)"
  if [ -n "$_hs" ]; then
    hs_clients_read
  else
    HS_N=0; HS_RECENT=0; HS_SRC=""; HS_LIST=""
  fi
  echo "hotspot_clients=$HS_N"
  echo "hotspot_clients_recent=$HS_RECENT"
  echo "hotspot_clients_source=$HS_SRC"
  echo "hotspot_client_list=$HS_LIST"
  unset _hs
}

cmd_hotspot() {
  echo "hotspot_dns=$HOTSPOT_DNS"
  echo "hotspot_dot=$HOTSPOT_DOT"
  _hi=$(hotspot_ifaces_line)
  echo "active=$([ -n "$_hi" ] && echo 1 || echo 0)"
  echo "ifaces=$_hi"
  echo "rules=$(hotspot_rules_state)"
  hs_clients_read
  printf '%s' "$HS_LINES"
  echo "clients=$HS_N"
  echo "clients_recent=$HS_RECENT"
  echo "clients_source=$HS_SRC"
  echo "ok=1"
  unset _hi
}

# ── probe: run both checks now, instead of reading the last result ─────────
cmd_probe() {
  if ! is_listening; then
    echo "listening=0"
    echo "ok=0"
    return 1
  fi
  echo "listening=1"
  probe_liveness
  echo "liveness=$LIVENESS"
  echo "liveness_bytes=$Q_LEN"
  probe_resolution
  echo "resolving=$RESOLVING"
  echo "resolving_bytes=$Q_LEN"
  echo "probe_tool=$(probe_label)"
  echo "ok=1"
}

# ── restart: stop the daemon, let the watchdog bring it back ────────────────
# Refuses when the watchdog is not running: stopping the daemon then would
# leave the redirect pointing at nothing, which is "no internet".
# ── monitoring page login (sh/monitor.sh) ───────────────────────────────────
cmd_monitor_login() {
  mon_get "$CONFIG"
  if ! mon_pass_ok "$MON_PASS"; then
    echo "ok=0"; echo "error=no login set - use monitor-password-new"; return 1
  fi
  echo "ok=1"
  echo "monitor_url=http://127.0.0.1:5555/"
  echo "monitor_user=$MON_USER"
  echo "monitor_password=$MON_PASS"
}
cmd_monitor_password_new() {
  mon_get "$CONFIG"
  _mu=${MON_USER:-$MON_USER_DEFAULT}
  _mp=$(mon_gen)
  if [ "${#_mp}" -lt 12 ] || ! mon_set "$CONFIG" "$_mu" "$_mp"; then
    unset _mu _mp
    echo "ok=0"; echo "error=could not write the new password"; return 1
  fi
  mirror_to_sd dnscrypt-proxy.toml
  log_info "monitoring page: new password set, restarting dnscrypt-proxy"
  unset _mu _mp
  # the daemon reads the login only at start
  _mr=$(cmd_restart)
  printf '%s\n' "$_mr" | grep -v '^ok=' 
  case "$_mr" in *ok=1*) : ;; *) unset _mr; echo "ok=0"; return 1 ;; esac
  unset _mr
  cmd_monitor_login
}

cmd_restart() {
  if [ -z "$(watchdog_pid)" ]; then
    echo "ok=0"
    echo "error=watchdog is not running - nothing would start the daemon again"
    return 1
  fi
  log_info "restart requested via ctl.sh"
  stop_daemon
  _i=0
  while [ "$_i" -lt 45 ]; do
    if is_listening; then
      echo "ok=1"
      echo "daemon_pid=$(daemon_pid)"
      echo "took=$_i"
      unset _i
      return 0
    fi
    sleep 1
    _i=$((_i + 1))
  done
  unset _i
  echo "ok=0"
  echo "error=daemon did not come back within 45s - see the log"
  return 1
}

# ── reload: re-read lists without dropping the listener ─────────────────────
# Confirmed, not assumed: if the daemon does not acknowledge the SIGHUP it
# is restarted, which reads every list from scratch.
cmd_reload() {
  reload_daemon
  case $? in
    0)
      log_info "reload requested via ctl.sh - confirmed by dnscrypt-proxy"
      echo "ok=1"
      echo "method=reload"
      ;;
    1)
      log_warn "reload requested via ctl.sh - not acknowledged by dnscrypt-proxy, restarting it instead"
      cmd_restart | sed 's/^ok=/restart_ok=/'
      if is_listening; then echo "ok=1"; else echo "ok=0"; fi
      echo "method=restart"
      ;;
    *)
      echo "ok=0"
      echo "error=dnscrypt-proxy is not running"
      return 1
      ;;
  esac
}

# ── reapply-rules: put the iptables rules back ──────────────────────────────
# Only while the daemon is listening; installing the redirect in front of a
# dead daemon black-holes DNS.
cmd_reapply_rules() {
  if is_paused; then
    echo "ok=0"
    echo "error=protection is paused - resume it instead"
    return 1
  fi
  if ! is_listening; then
    echo "ok=0"
    echo "error=dnscrypt-proxy is not listening - not installing a redirect to nothing"
    return 1
  fi
  rules_install_dns
  [ "$QUIC_BLOCK" = "1" ] && rules_install_quic
  rm -f "$HS_STATE_FILE"
  hotspot_sync
  log_info "rules reapplied via ctl.sh"
  echo "rules_present=$(yn rules_dns_present)"
  echo "ok=1"
}

# ── metrics: the daemon's own monitoring API, as JSON ───────────────────────
# The page has a login (sh/monitor.sh): curl gets it with -u, wget in the URL.
fetch_metrics_json() {
  mon_get "$CONFIG"
  _fu=""; [ -n "$MON_USER$MON_PASS" ] && _fu="$MON_USER:$MON_PASS@"
  if command -v curl >/dev/null 2>&1; then
    if [ -n "$_fu" ]; then
      curl -sf --max-time 4 --connect-timeout 2 -u "$MON_USER:$MON_PASS" "$METRICS_URL" 2>/dev/null && { unset _fu; return 0; }
    else
      curl -sf --max-time 4 --connect-timeout 2 "$METRICS_URL" 2>/dev/null && { unset _fu; return 0; }
    fi
  fi
  _furl="http://$_fu${METRICS_URL#http://}"
  if [ -n "$BB" ]; then
    "$BB" wget -q -T 4 -O - "$_furl" 2>/dev/null && { unset _fu _furl; return 0; }
  fi
  if command -v wget >/dev/null 2>&1; then
    wget -q -T 4 -O - "$_furl" 2>/dev/null && { unset _fu _furl; return 0; }
  fi
  unset _fu _furl
  return 1
}

# ── poll: everything the dashboard needs, in one round trip ─────────────────
# Cheap by design - it runs every few seconds while the WebUI is open. The
# expensive checks (iptables, settings) are in `status`, which the System
# tab asks for less often.
cmd_poll() {
  health_fresh
  _now=$(mono_now)
  _dp=$(daemon_pid)
  _started=$(health_get daemon_started)
  _tick=$(health_get tick_at)
  _res=$(health_get resolved_at)
  echo "watchdog=$([ -n "$(watchdog_pid)" ] && echo running || echo stopped)"
  echo "daemon=$([ -n "$_dp" ] && echo running || echo stopped)"
  echo "daemon_pid=$_dp"
  if [ -n "$_dp" ] && [ "${_started:-0}" -gt 0 ]; then echo "daemon_uptime=$((_now - _started))"; else echo "daemon_uptime=0"; fi
  echo "state=$(health_get state)"
  echo "liveness=$(health_get liveness)"
  echo "resolving=$(health_get resolving)"
  echo "failsafe=$(health_get failsafe)"
  echo "paused_left=$(pause_left)"
  if [ "${_res:-0}" -gt 0 ]; then echo "resolved_ago=$((_now - _res))"; else echo "resolved_ago="; fi
  if [ "${_tick:-0}" -gt 0 ]; then echo "tick_age=$((_now - _tick))"; else echo "tick_age="; fi
  echo "blocklist_domains=$(blocklist_domains)"
  echo "blocklist_updated=$(cat "$LAST_UPDATE_FILE" 2>/dev/null)"
  echo "update_running=$(update_running && echo 1 || echo 0)"
  _pq=0; _pqu=0; [ -f "$PROBE_COUNT_FILE" ] && read -r _pq _pqu 2>/dev/null < "$PROBE_COUNT_FILE"
  case "$_pq" in '' | *[!0-9]*) _pq=0 ;; esac
  case "$_pqu" in '' | *[!0-9]*) _pqu=0 ;; esac
  echo "probe_queries=$_pq"
  echo "probe_upstream=$_pqu"
  echo "ip_mode_effective=$(ip_mode_applied)"
  echo "version=$(sed -n 's/^version=//p' "$MODPROP" 2>/dev/null)"
  echo "setting_HOTSPOT_DNS=$HOTSPOT_DNS"
  echo "setting_HOTSPOT_DOT=$HOTSPOT_DOT"
  hs_summary
  echo "@@METRICS@@"
  fetch_metrics_json || echo "{}"
  unset _now _dp _started _tick _res _pq _pqu
}

# ── update: blocklist download, run detached ────────────────────────────────
cmd_update() {
  case "$1" in
    start)
      if update_running; then
        echo "ok=0"; echo "error=an update is already running"; return 1
      fi
      if [ ! -f "$MODDIR/update-blocklist.sh" ]; then
        echo "ok=0"; echo "error=update-blocklist.sh missing"; return 1
      fi
      start_update_worker
      log_info "blocklist update started via ctl.sh"
      echo "ok=1"
      ;;
    poll)
      echo "running=$(update_running && echo 1 || echo 0)"
      echo "last_update=$(cat "$LAST_UPDATE_FILE" 2>/dev/null)"
      echo "@@LOG@@"
      tail -n 150 "$ACTION_LOG" 2>/dev/null
      ;;
    *)
      echo "ok=0"; echo "error=usage: update start|poll"; return 2
      ;;
  esac
}

# ── blocklist sources ────────────────────────────────────────────────────────
# One line per source, pipe-separated, for the WebUI picker:
#   src=id|group|label|selected|cached rules|cached date|description|url
# plus the per-source result of the last update:
#   report=id|status|rules|note
cmd_sources() {
  echo "auto=$BLOCKLIST_AUTO"
  echo "selected=$BLOCKLIST_SOURCES"
  echo "last_update=$(cat "$LAST_UPDATE_FILE" 2>/dev/null)"
  echo "update_running=$(update_running && echo 1 || echo 0)"
  # Wall-clock epochs, so the WebUI can show when the next automatic
  # update is due. auto_last = last successful update, auto_attempt = last
  # try of any kind, now = the device clock right now.
  echo "auto_last=$(cat "$BL_LAST_EPOCH" 2>/dev/null)"
  echo "auto_attempt=$(cat "$BL_LAST_ATTEMPT" 2>/dev/null)"
  echo "now=$(date +%s)"
  _sel=",$BLOCKLIST_SOURCES,"
  bl_all_sources | while IFS='|' read -r _id _grp _lbl _url _min _desc; do
    [ -n "$_id" ] || continue
    case "$_sel" in *",$_id,"*) _on=1 ;; *) _on=0 ;; esac
    # .meta is "date|count". Read with IFS, never a | inside ${x%%...}: in mksh (the
    # shell ksu.exec runs) a | inside a pattern is alternation, and both
    # fields came out empty for every source.
    _date=""; _n=""
    [ -f "$BL_SRC_DIR/$_id.meta" ] && IFS='|' read -r _date _n 2>/dev/null < "$BL_SRC_DIR/$_id.meta"
    echo "src=$_id|$_grp|$_lbl|$_on|$_n|$_date|$_desc|$_url"
  done
  if [ -f "$BL_SRC_DIR/legacy.txt" ]; then
    _date=""; _n=""
    [ -f "$BL_SRC_DIR/legacy.meta" ] && IFS='|' read -r _date _n 2>/dev/null < "$BL_SRC_DIR/legacy.meta"
    echo "legacy=$_n|$_date"
  fi
  [ -f "$BL_REPORT" ] && sed 's/^/report=/' "$BL_REPORT"
  echo "ok=1"
  unset _sel _id _grp _lbl _url _min _desc _on _date _n
}

cmd_sources_set() { # <comma-separated ids>
  _want=$(printf '%s' "$1" | tr ',' '\n')
  _valid=""
  for _id in $_want; do
    [ "$_id" = "none" ] && continue
    [ -n "$(bl_field "$_id" 1)" ] || { echo "ok=0"; echo "error=unknown source: $_id"; return 1; }
    case ",$_valid," in *",$_id,"*) : ;; *) _valid="${_valid:+$_valid,}$_id" ;; esac
  done
  # An empty selection is allowed (custom list only); store it as "none".
  set_setting BLOCKLIST_SOURCES "${_valid:-none}" || { echo "ok=0"; echo "error=could not write settings"; return 1; }
  BLOCKLIST_SOURCES="${_valid:-none}"
  log_info "blocklist sources set to: ${_valid:-none (custom list only)}"
  echo "selected=${_valid:-none}"
  echo "ok=1"
  unset _want _valid _id
}

cmd_sources_add_url() { # <https url>
  case "$1" in
    https://?*) : ;;
    *) echo "ok=0"; echo "error=the URL must start with https://"; return 1 ;;
  esac
  case "$1" in
    *[!A-Za-z0-9._~:/?#@!\&+,=%-]*) echo "ok=0"; echo "error=the URL contains characters that are not allowed"; return 1 ;;
  esac
  [ "${#1}" -le 512 ] || { echo "ok=0"; echo "error=the URL is too long"; return 1; }
  mkdir -p "$LISTS_DIR"
  if grep -qxF "$1" "$BL_CUSTOM_URLS" 2>/dev/null; then
    echo "ok=0"; echo "error=that URL is already in the list"; return 1
  fi
  echo "$1" >> "$BL_CUSTOM_URLS"
  bl_catalog_reset
  _nid=$(bl_url_id "$1")
  cmd_sources_set "${BLOCKLIST_SOURCES:+$BLOCKLIST_SOURCES,}$_nid" > /dev/null
  log_info "custom blocklist source added: $1"
  echo "id=$_nid"
  echo "ok=1"
  unset _nid
}

cmd_sources_del_url() { # <url-id>
  _durl=$(bl_field "$1" 4)
  case "$1" in url-*) : ;; *) _durl="" ;; esac
  [ -n "$_durl" ] || { echo "ok=0"; echo "error=no custom source with id $1"; return 1; }
  grep -vxF "$_durl" "$BL_CUSTOM_URLS" > "$BL_CUSTOM_URLS.tmp" 2>/dev/null
  mv -f "$BL_CUSTOM_URLS.tmp" "$BL_CUSTOM_URLS"
  rm -f "$BL_SRC_DIR/$1.txt" "$BL_SRC_DIR/$1.meta"
  _rest=$(printf '%s' "$BLOCKLIST_SOURCES" | tr ',' '\n' | grep -vx "$1" | tr '\n' ',' | sed 's/,$//')
  bl_catalog_reset
  cmd_sources_set "$_rest" > /dev/null
  log_info "custom blocklist source removed: $_durl"
  echo "ok=1"
  unset _durl _rest
}

cmd_auto_set() { # off | daily | weekly
  case "$1" in
    off | daily | weekly) : ;;
    *) echo "ok=0"; echo "error=use off, daily or weekly"; return 1 ;;
  esac
  set_setting BLOCKLIST_AUTO "$1" || { echo "ok=0"; echo "error=could not write settings"; return 1; }
  log_info "automatic blocklist update: $1"
  echo "auto=$1"
  echo "ok=1"
}

# ── ipmode-set: switch the IP mode now ───────────────────────────────────────
cmd_ipmode_set() { # ipv4 | compat | dual
  case "$1" in
    ipv4 | compat | dual) : ;;
    *) echo "ok=0"; echo "error=use ipv4, compat or dual"; return 1 ;;
  esac
  if [ "$1" != "ipv4" ] && [ -z "$(watchdog_pid)" ]; then
    echo "ok=0"; echo "error=watchdog is not running - reboot first"; return 1
  fi
  # Apply first, save after: the watchdog applies a mode it finds in the
  # settings and not in place yet, and both at once doubled the rules.
  _was=$(ip_mode_applied)
  IP_MODE=$1
  apply_ip_mode
  if ! set_setting IP_MODE "$1"; then
    IP_MODE=${_was%-limited}
    apply_ip_mode
    echo "ok=0"; echo "error=could not write settings"; return 1
  fi
  _restarted=0
  if [ "$APPLY_RESTART" = "1" ] && is_listening && [ -n "$(watchdog_pid)" ]; then
    log_info "restarting dnscrypt-proxy for the new IP mode"
    stop_daemon
    _i=0
    while [ "$_i" -lt 45 ] && ! is_listening; do sleep 1; _i=$((_i + 1)); done
    _restarted=1
  fi
  echo "ip_mode=$IP_MODE"
  echo "ip_mode_effective=$(ip_mode_applied)"
  echo "ip6_nat=$(yn have_ip6_nat)"
  echo "restarted=$_restarted"
  echo "listening=$(yn is_listening)"
  # Coming out of IPv4-only: make sure Android picks IPv6 up again (see
  # net_refresh_for_ipv6). Detached - it can take ~15s and may reconnect.
  _nr=0
  case "$_was" in
    ipv4 | none)
      if [ "$IP_MODE" != "ipv4" ]; then
        setsid sh "$MODDIR/ctl.sh" net-refresh-v6 < /dev/null > /dev/null 2>&1 &
        _nr=1
      fi ;;
  esac
  echo "net_refresh=$_nr"
  if is_listening; then echo "ok=1"; else echo "ok=0"; echo "error=dnscrypt-proxy did not come back - see the log"; fi
  unset _restarted _i _was _nr
}

# ── reload with fallback, shared by the rule commands ───────────────────────
reload_or_restart() {
  reload_daemon
  case $? in
    0) echo "applied=reload" ;;
    1) log_warn "reload not acknowledged - restarting dnscrypt-proxy"
       stop_daemon
       echo "applied=restart" ;;
    *) echo "applied=next-start" ;;
  esac
}

# ── check: is a domain blocked, by what, and what does the daemon say ───────
cmd_check() { # <domain>
  _d=$(valid_domain "$1") || { echo "ok=0"; echo "error=not a valid domain name"; return 1; }
  echo "domain=$_d"
  _al=$(rule_match "$_d" "$ALLOW_FILE")
  _bl=$(rule_match "$_d" "$BLOCKLIST")
  echo "allowed_rule=$_al"
  echo "blocked_rule=$_bl"
  if [ -n "$_bl" ]; then
    echo "blocked_by=$(rule_origins "$_bl" | tr '\n' ',' | sed 's/,$//')"
  fi
  if [ -n "$_al" ]; then echo "verdict=allowed"
  elif [ -n "$_bl" ]; then echo "verdict=blocked"
  else echo "verdict=not_blocked"
  fi
  echo "in_allow=$(_has_rule "$ALLOW_FILE" "$_d" && echo 1 || echo 0)"
  echo "in_custom=$(_has_rule "$BL_CUSTOM" "$_d" && echo 1 || echo 0)"
  if is_listening; then live_query "$_d"; else echo "live=down"; fi
  echo "ok=1"
  unset _d _al _bl
}

cmd_allow() { # <domain>
  _d=$(valid_domain "$1") || { echo "ok=0"; echo "error=not a valid domain name"; return 1; }
  if _has_rule "$ALLOW_FILE" "$_d"; then
    echo "ok=1"; echo "note=already allowed"; unset _d; return 0
  fi
  _append_rule "$ALLOW_FILE" "$_d"
  mirror_to_sd allowed-names.txt
  log_info "allowed via WebUI: $_d"
  reload_or_restart
  echo "ok=1"
  unset _d
}

cmd_unallow() { # <domain>
  _d=$(valid_domain "$1") || { echo "ok=0"; echo "error=not a valid domain name"; return 1; }
  _remove_rule "$ALLOW_FILE" "$_d" || { echo "ok=0"; echo "error=$_d is not in the allow list"; unset _d; return 1; }
  mirror_to_sd allowed-names.txt
  log_info "removed from the allow list via WebUI: $_d"
  reload_or_restart
  echo "ok=1"
  unset _d
}

# Blocking is instant: the rule goes into the custom list (so it survives
# every future rebuild) and straight onto the end of the live list, then a
# reload. No rebuild needed for an addition.
cmd_block() { # <domain>
  _d=$(valid_domain "$1") || { echo "ok=0"; echo "error=not a valid domain name"; return 1; }
  if ! _has_rule "$BL_CUSTOM" "$_d"; then
    _append_rule "$BL_CUSTOM" "$_d"
    mirror_to_sd custom-blocked-names.txt
  fi
  _append_rule "$BLOCKLIST" "$_d"
  # A blocklist job running now read the custom list already: its new list
  # would replace this one without the rule. The watchdog rebuilds once the
  # job is done (the same marker a custom-list edit on the sdcard uses).
  [ -e "$BL_LOCK" ] && touch "$BL_REBUILD_PENDING" 2>/dev/null
  log_info "blocked via WebUI: $_d"
  if _has_rule "$ALLOW_FILE" "$_d"; then echo "warning=$_d is also in the allow list, which wins - remove it there to block"; fi
  reload_or_restart
  echo "ok=1"
  unset _d
}

# Unblocking takes the rule back out of the live list (fast path, a full
# rebuild only when that cannot be done).
# If a downloaded source blocks the name too, it stays blocked - say so.
cmd_unblock() { # <domain>
  _d=$(valid_domain "$1") || { echo "ok=0"; echo "error=not a valid domain name"; return 1; }
  _remove_rule "$BL_CUSTOM" "$_d" || { echo "ok=0"; echo "error=$_d is not in your custom list"; unset _d; return 1; }
  mirror_to_sd custom-blocked-names.txt
  log_info "removed from the custom list via WebUI: $_d"
  # One line out of the live list, no full rebuild (sh/blocklist.sh).
  bl_unblock_fast "$_d"
  case $? in
    0) reload_or_restart ;;
    3) echo "applied=unchanged" ;;
    *)
      bl_rebuild_custom
      case $? in
        0) reload_or_restart ;;
        2) echo "applied=after-running-job" ;;
        *) echo "ok=0"; echo "error=rebuild failed - see the log"; unset _d; return 1 ;;
      esac ;;
  esac
  _still=$(rule_match "$_d" "$BLOCKLIST")
  [ -n "$_still" ] && echo "still_blocked_by=$_still ($(rule_origins "$_still" | tr '\n' ',' | sed 's/,$//'))"
  echo "ok=1"
  unset _d _still
}

cmd_rules_list() {
  if [ -f "$ALLOW_FILE" ]; then
    sed 's/\r$//; s/[ \t]*#.*$//; s/^[ \t]*//; s/[ \t]*$//' "$ALLOW_FILE" | grep -v '^$' | sed 's/^/allow=/'
  fi
  if [ -f "$BL_CUSTOM" ]; then
    sed 's/\r$//; s/[ \t]*#.*$//; s/^[ \t]*//; s/[ \t]*$//' "$BL_CUSTOM" | grep -v '^$' | sed 's/^/block=/'
    # Lines the blocklist build skips (same check as the build), so the
    # WebUI can mark them instead of showing them as working rules.
    _rj="$STATE_DIR/.rules.rej"
    : > "$_rj" 2>/dev/null
    bl_normalize 1 "$_rj" < "$BL_CUSTOM" > /dev/null 2>&1
    sed 's/^/ignored=/' "$_rj" 2>/dev/null
    rm -f "$_rj"
    unset _rj
  fi
  echo "ok=1"
}

# ── pause / resume ───────────────────────────────────────────────────────────
cmd_pause() { # <minutes 1-240>
  case "$1" in '' | *[!0-9]*) echo "ok=0"; echo "error=minutes must be a number"; return 1 ;; esac
  if [ "$1" -lt 1 ] || [ "$1" -gt 240 ]; then echo "ok=0"; echo "error=1 to 240 minutes"; return 1; fi
  echo $(( $(mono_now) + $1 * 60 )) > "$PAUSE_FILE"
  rules_remove_dns
  hotspot_teardown
  wake_watchdog
  log_warn "protection PAUSED for $1 min - DNS goes out unencrypted until it resumes"
  echo "paused_left=$(pause_left)"
  echo "ok=1"
}

cmd_resume() {
  rm -f "$PAUSE_FILE"
  if is_listening; then
    rules_install_dns
    [ "$QUIC_BLOCK" = "1" ] && rules_install_quic
  fi
  hotspot_sync
  wake_watchdog
  log_info "protection resumed"
  echo "ok=1"
}

# ── set: the settings the WebUI exposes as switches ─────────────────────────
cmd_set() { # <KEY> <VALUE>
  case "$1" in
    QUIC_BLOCK | HEALTH_RESTART | IPV6_PER_IFACE_ENFORCE | HOTSPOT_DNS | HOTSPOT_DOT)
      case "$2" in 0 | 1) : ;; *) echo "ok=0"; echo "error=$1 takes 0 or 1"; return 1 ;; esac ;;
    LOG_KEEP_LINES)
      case "$2" in '' | *[!0-9]*) echo "ok=0"; echo "error=a number"; return 1 ;; esac
      if [ "$2" -lt 100 ] || [ "$2" -gt 20000 ]; then echo "ok=0"; echo "error=100 to 20000"; return 1; fi ;;
    *) echo "ok=0"; echo "error=$1 cannot be set here"; return 1 ;;
  esac
  set_setting "$1" "$2" || { echo "ok=0"; echo "error=could not write settings"; return 1; }
  # Effects that should not wait for the watchdog's next look.
  if [ "$1" = "QUIC_BLOCK" ]; then
    if [ "$2" = "1" ]; then rules_install_quic; else rules_remove_quic; fi
  fi
  case "$1" in HOTSPOT_*) hotspot_sync ;; esac
  wake_watchdog
  log_info "setting changed via WebUI: $1=$2"
  echo "$1=$2"
  echo "ok=1"
}

# ── private-dns-off: Android's own DNS-over-TLS goes around the redirect ────
cmd_private_dns_off() {
  settings put global private_dns_mode off 2>/dev/null
  _pd=$(settings get global private_dns_mode 2>/dev/null)
  if [ "$_pd" = "off" ]; then
    log_info "Android Private DNS turned off via WebUI"
    echo "private_dns=off"; echo "ok=1"
  else
    echo "ok=0"; echo "error=Android did not accept the change (now: ${_pd:-unknown})"
  fi
  unset _pd
}

# ── resolvers ────────────────────────────────────────────────────────────────
cmd_resolvers() {
  res_list
  echo "ok=1"
}

cmd_resolvers_search() { # <term>
  _t=$(printf '%s' "$1" | tr -dc 'A-Za-z0-9._ -')
  [ "${#_t}" -ge 2 ] || { echo "ok=0"; echo "error=type at least 2 characters"; unset _t; return 1; }
  # only resolvers that declare "no logs" in their stamp, up to 40
  _k=0
  res_search "$_t" | while IFS= read -r _n; do
    [ "$_k" -lt 40 ] || break
    _st=$(res_stamp "$_n")
    [ -n "$_st" ] || continue
    _d=$(res_decode "$_st")
    [ "$(printf '%s' "$_d" | cut -d'|' -f3)" = 1 ] || continue
    echo "res=$_n|0|0|$_d|$(res_desc "$_n" | tr '|' '/')"
    _k=$((_k + 1))
  done
  echo "ok=1"
  unset _t _k _st _d _n
}

_res_validate() { # <csv> -> sets RES_NAMES
  RES_NAMES=""
  for _n in $(printf '%s' "$1" | tr ',' ' '); do
    case "$_n" in *[!A-Za-z0-9._-]*) echo "ok=0"; echo "error=bad name: $_n"; return 1 ;; esac
    res_exists "$_n" || { echo "ok=0"; echo "error=unknown resolver: $_n"; return 1; }
    # a logging resolver only if it is already in use (it can be kept or removed)
    if ! res_nolog "$_n"; then
      res_current | grep -qxF "$_n" || { echo "ok=0"; echo "error=$_n keeps query logs (its own stamp says so) - not offered"; return 1; }
    fi
    case " $RES_NAMES " in *" $_n "*) : ;; *) RES_NAMES="$RES_NAMES $_n" ;; esac
  done
  unset _n
  [ -n "$RES_NAMES" ] || { echo "ok=0"; echo "error=select at least one resolver"; return 1; }
  return 0
}

cmd_resolvers_set() { # <csv>
  _res_validate "$1" || return 1
  # shellcheck disable=SC2086
  set -- $RES_NAMES
  [ "$#" -le 8 ] || { echo "ok=0"; echo "error=8 resolvers at most"; return 1; }
  [ -n "$(watchdog_pid)" ] || { echo "ok=0"; echo "error=watchdog is not running"; return 1; }
  res_apply "$@" || { echo "ok=0"; echo "error=config check failed: $RES_ERROR"; return 1; }
  log_info "resolvers set via WebUI: $*"
  stop_daemon
  _i=0
  while [ "$_i" -lt 45 ] && ! is_listening; do sleep 1; _i=$((_i + 1)); done
  if ! is_listening && [ -f "$BACKUP_DIR/dnscrypt-proxy.toml.bak" ]; then
    # The daemon would not come up with the new servers: put the old
    # config back rather than leave DNS to the failsafe.
    mv -f "$BACKUP_DIR/dnscrypt-proxy.toml.bak" "$CONFIG"
    toml_perms
    mirror_to_sd dnscrypt-proxy.toml
    log_warn "dnscrypt-proxy did not start with the new resolvers - restored the previous ones"
    stop_daemon
    echo "ok=0"; echo "error=dnscrypt-proxy did not start with those resolvers - restored the previous ones"
    unset _i
    return 1
  fi
  echo "took=$_i"
  echo "ok=1"
  unset _i
}

cmd_resolvers_test() { # <csv>
  _res_validate "$1" || return 1
  # shellcheck disable=SC2086
  res_latency $RES_NAMES | sed 's/^/lat=/'
  echo "ok=1"
}

# ── log ──────────────────────────────────────────────────────────────────────
cmd_log() {
  _n=${1:-200}
  case "$_n" in '' | *[!0-9]*) _n=200 ;; esac
  tail -n "$_n" "$LOG" 2>/dev/null
  unset _n
}

cmd_log_clear() {
  : > "$LOG" 2>/dev/null
  log_info "log cleared via ctl.sh"
  echo "ok=1"
}

usage() {
  cat <<'EOF'
usage: ctl.sh <command>

  status          full state as key=value
  poll            quick state + daemon metrics JSON (for the dashboard)
  probe           run the liveness and resolution checks now
  restart         restart dnscrypt-proxy (watchdog brings it back)
  reload          re-read lists without downtime (SIGHUP)
  reapply-rules   reinstall the iptables rules
  update start    start a blocklist download (detached)
  update poll     progress of the running download
  sources         blocklist sources, selection and last results
  sources-set IDS select sources (comma-separated ids)
  sources-add-url URL / sources-del-url ID   manage your own list URLs
  auto-set MODE   automatic update: off | daily | weekly
  ipmode-set M    IP mode: ipv4 | compat | dual (applied immediately)
  check D         is domain D blocked, by which rule and list; live answer
  allow D / unallow D / block D / unblock D   your own rules, applied now
  rules-list      your allow and custom-block rules
  pause MIN / resume   take DNS protection down for 1-240 minutes
  set KEY VALUE   QUIC_BLOCK, HEALTH_RESTART, IPV6_PER_IFACE_ENFORCE,
                  HOTSPOT_DNS, HOTSPOT_DOT (0/1), LOG_KEEP_LINES (100-20000)
  hotspot         tethered interfaces, hotspot rules and connected clients
  resolvers / resolvers-search T / resolvers-set A,B / resolvers-test A,B
  private-dns-off turn Android Private DNS off (it bypasses the redirect)
  net-refresh-v6  reconnect Wi-Fi / mobile data if Android missed IPv6
  monitor-login   user and password of the monitoring page (127.0.0.1:5555)
  monitor-password-new   a new random password for it (restarts dnscrypt-proxy)
  log [N]         last N log lines (default 200)
  log-clear       empty the log
EOF
}

cmd=$1
[ $# -gt 0 ] && shift
case "$cmd" in
  status)        cmd_status ;;
  poll)          cmd_poll ;;
  metrics)       fetch_metrics_json ;;
  update)        cmd_update "$1" ;;
  sources)       cmd_sources ;;
  sources-set)   cmd_sources_set "$1" ;;
  sources-add-url) cmd_sources_add_url "$1" ;;
  sources-del-url) cmd_sources_del_url "$1" ;;
  auto-set)      cmd_auto_set "$1" ;;
  ipmode-set)    cmd_ipmode_set "$1" ;;
  check)         cmd_check "$1" ;;
  allow)         cmd_allow "$1" ;;
  unallow)       cmd_unallow "$1" ;;
  block)         cmd_block "$1" ;;
  unblock)       cmd_unblock "$1" ;;
  rules-list)    cmd_rules_list ;;
  pause)         cmd_pause "$1" ;;
  resume)        cmd_resume ;;
  set)           cmd_set "$1" "$2" ;;
  resolvers)     cmd_resolvers ;;
  resolvers-search) cmd_resolvers_search "$1" ;;
  resolvers-set) cmd_resolvers_set "$1" ;;
  resolvers-test) cmd_resolvers_test "$1" ;;
  probe)         cmd_probe ;;
  private-dns-off) cmd_private_dns_off ;;
  hotspot)       cmd_hotspot ;;
  net-refresh-v6) net_refresh_for_ipv6; echo "ok=1" ;;
  restart)       cmd_restart ;;
  monitor-login) cmd_monitor_login ;;
  monitor-password-new) cmd_monitor_password_new ;;
  reload)        cmd_reload ;;
  reapply-rules) cmd_reapply_rules ;;
  log)           cmd_log "$1" ;;
  log-clear)     cmd_log_clear ;;
  -h | --help | help | '') usage; exit 2 ;;
  *) echo "ok=0"; echo "error=unknown command: $cmd"; usage >&2; exit 2 ;;
esac
