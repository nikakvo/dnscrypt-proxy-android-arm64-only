#!/system/bin/sh

# The root manager runs this early in the boot, before the settings service
# and the storage exist, and removes the module folder right after. So it
# must not need any module file, and the work is done in the background:
#   1. once Android answers: processes, firewall, Private DNS, /data/adb
#   2. once the phone was unlocked: the folder on the internal storage
# Up to 2.1.22-r1 it waited 60 s for both and then went on regardless: a
# slow boot (after a system update) lost the Private DNS setting, and a
# phone unlocked later kept the folder.

MODID="dnscrypt-proxy-android"
DATA_DIR="/data/adb/dnscrypt-proxy"
BOOT_WAIT=1800      # s; the first boot after a system update takes minutes
UNLOCK_WAIT=86400   # s; the storage opens only with the first unlock

pdns_get() { settings get global private_dns_mode 2>/dev/null </dev/null; }

# "settings get" prints the value ("null" when never set) only when the
# service is up; before that it prints nothing or an error.
system_ready() {
  [ "$(getprop sys.boot_completed)" = "1" ] || return 1
  case "$(pdns_get)" in off | opportunistic | hostname | null) return 0 ;; esac
  return 1
}

storage_ready() { [ -d /storage/emulated/0/Android ] || [ -d /data/media/0/Android ]; }

# Flashed again while this was waiting? Then everything belongs to the new
# installation and nothing may be removed.
installed_again() {
  [ -d "/data/adb/modules_update/$MODID" ] && return 0
  [ -f "/data/adb/modules/$MODID/module.prop" ] && [ ! -f "/data/adb/modules/$MODID/remove" ]
}

(
WAIT=0
until system_ready; do
  [ "$WAIT" -ge "$BOOT_WAIT" ] && break
  sleep 2
  WAIT=$((WAIT + 2))
done
installed_again && exit 0

DNS_REDIR="127.0.0.1:5354"
# current (2.1.20-r4) and older (Quad9 + DNS.SB) bootstrap addresses
BOOTSTRAP_IPS="1.1.1.1 1.0.0.1 8.8.8.8 9.9.9.9 149.112.112.112 45.11.45.11"

# ===============================================
# STEP 1: Kill dnscrypt-proxy
# ===============================================
# By /proc/PID/comm, not pkill -x: busybox matches -x against argv[0],
# the daemon's full path, and misses it.
for _sig in TERM KILL; do
  for _d in /proc/[0-9]*; do
    [ "$(cat "$_d/comm" 2>/dev/null)" = "dnscrypt-proxy" ] && kill "-$_sig" "${_d#/proc/}" 2>/dev/null
  done
  [ "$_sig" = TERM ] && sleep 2
done
unset _sig _d

# ===============================================
# STEP 1a: Kill busybox httpd (CGI control server of r11 and earlier)
# Only OUR instance, via the pidfile service.sh writes, so a blanket
# `pkill -f "busybox httpd"` cannot take down the WebUI server of
# another module using busybox httpd.
# ===============================================
HTTPD_PIDFILE="/data/adb/dnscrypt-proxy/state/httpd.pid"
[ -f "$HTTPD_PIDFILE" ] || HTTPD_PIDFILE="/data/adb/dnscrypt-proxy-state/httpd.pid"
if [ -f "$HTTPD_PIDFILE" ]; then
  HPID=$(cat "$HTTPD_PIDFILE" 2>/dev/null)
  if [ -n "$HPID" ] && [ -d "/proc/$HPID" ]; then
    case "$(tr '\0' ' ' 2>/dev/null < "/proc/$HPID/cmdline")" in
      *httpd*5556*) kill "$HPID" 2>/dev/null; sleep 1; kill -9 "$HPID" 2>/dev/null ;;
    esac
  fi
  unset HPID
fi
pkill -f "update-blocklist\.sh" 2>/dev/null
sleep 1

# Backward-compat: the removed auto-update loop from older builds
pkill -f "auto-update-loop\.sh" 2>/dev/null
rm -f /data/adb/dnscrypt-autoupdate.flag
rm -f /data/adb/dnscrypt-autoupdate.pid
rm -f /data/adb/dnscrypt-autoupdate-next.txt

# ===============================================
# STEP 1b: Remove webroot runtime files
# ===============================================
MODDIR="/data/adb/modules/dnscrypt-proxy-android"
rm -f "$MODDIR/webroot/metrics.json"     2>/dev/null
rm -f "$MODDIR/webroot/metrics.json.tmp" 2>/dev/null
rm -f "$MODDIR/webroot/query.log"        2>/dev/null
rm -f "$MODDIR/webroot/query.log.tmp"    2>/dev/null
unset MODDIR

# ===============================================
# STEP 2: Remove all DNS rules (r11 set + legacy r10 set)
# ===============================================
# Wait for the xtables lock: a "-D" that fails because netd holds the lock
# would stop the while-loops below early and leave rules behind.
_UW=""
_U4=$(command -v iptables 2>/dev/null); _U6=$(command -v ip6tables 2>/dev/null)
for _w in "-w 5" "-w"; do
  # shellcheck disable=SC2086
  if [ -n "$_U4" ] && "$_U4" $_w -S OUTPUT >/dev/null 2>&1; then _UW=$_w; break; fi
done
# shellcheck disable=SC2086
iptables()  { [ -n "$_U4" ] || return 127; "$_U4" $_UW "$@"; }
# shellcheck disable=SC2086
ip6tables() { [ -n "$_U6" ] || return 127; "$_U6" $_UW "$@"; }
unset _w
iptables -t nat -D OUTPUT -p tcp --dport 53 -j DNAT --to-destination "$DNS_REDIR" 2>/dev/null
iptables -t nat -D OUTPUT -p udp --dport 53 -j DNAT --to-destination "$DNS_REDIR" 2>/dev/null
iptables -D OUTPUT ! -o lo -p tcp --dport 53 -j DROP 2>/dev/null
iptables -D OUTPUT ! -o lo -p udp --dport 53 -j DROP 2>/dev/null
ip6tables -D OUTPUT ! -o lo -p tcp --dport 53 -j DROP 2>/dev/null
ip6tables -D OUTPUT ! -o lo -p udp --dport 53 -j DROP 2>/dev/null
for IP in $BOOTSTRAP_IPS; do
  iptables -t nat -D OUTPUT -p tcp -d "$IP" --dport 53 -m owner --uid-owner 0 -j RETURN 2>/dev/null
  iptables -t nat -D OUTPUT -p udp -d "$IP" --dport 53 -m owner --uid-owner 0 -j RETURN 2>/dev/null
  iptables -D OUTPUT ! -o lo -p tcp -d "$IP" --dport 53 -m owner --uid-owner 0 -j ACCEPT 2>/dev/null
  iptables -D OUTPUT ! -o lo -p udp -d "$IP" --dport 53 -m owner --uid-owner 0 -j ACCEPT 2>/dev/null
  # 2.1.20-r1: the same rules with the "not bound to a network" mark
  iptables -t nat -D OUTPUT -p tcp -d "$IP" --dport 53 -m owner --uid-owner 0 -m mark --mark 0x0/0x10000 -j RETURN 2>/dev/null
  iptables -t nat -D OUTPUT -p udp -d "$IP" --dport 53 -m owner --uid-owner 0 -m mark --mark 0x0/0x10000 -j RETURN 2>/dev/null
  iptables -D OUTPUT ! -o lo -p tcp -d "$IP" --dport 53 -m owner --uid-owner 0 -m mark --mark 0x0/0x10000 -j ACCEPT 2>/dev/null
  iptables -D OUTPUT ! -o lo -p udp -d "$IP" --dport 53 -m owner --uid-owner 0 -m mark --mark 0x0/0x10000 -j ACCEPT 2>/dev/null
done

# IPv6 DNS redirect (IP modes compat / dual, r14+)
ip6tables -t nat -D OUTPUT -p tcp --dport 53 -j REDIRECT --to-ports 5354 2>/dev/null
ip6tables -t nat -D OUTPUT -p udp --dport 53 -j REDIRECT --to-ports 5354 2>/dev/null

# Legacy rules from r10 and earlier
iptables -D OUTPUT -p udp --dport 53 -j DROP 2>/dev/null
iptables -D OUTPUT -p tcp --dport 53 -j DROP 2>/dev/null

# Hotspot client chains (r15+)
while iptables -t nat -D PREROUTING -j DNSC_HS_PRE 2>/dev/null; do :; done
while iptables -D FORWARD -j DNSC_HS_FWD 2>/dev/null; do :; done
while ip6tables -D FORWARD -j DNSC_HS_FWD 2>/dev/null; do :; done
iptables -t nat -F DNSC_HS_PRE 2>/dev/null; iptables -t nat -X DNSC_HS_PRE 2>/dev/null
iptables -F DNSC_HS_FWD 2>/dev/null;        iptables -X DNSC_HS_FWD 2>/dev/null
ip6tables -F DNSC_HS_FWD 2>/dev/null;       ip6tables -X DNSC_HS_FWD 2>/dev/null
# 2.1.20-r1 Wi-Fi login (captive portal) chains
for _t in "iptables nat" "iptables filter" "ip6tables nat" "ip6tables filter"; do
  set -- $_t
  for _p in tcp udp; do
    while $1 -t $2 -D OUTPUT -p $_p --dport 53 -j DNSC_CAP 2>/dev/null; do :; done
  done
  $1 -t $2 -F DNSC_CAP 2>/dev/null; $1 -t $2 -X DNSC_CAP 2>/dev/null
done
unset _t _p
_UIP=/system/bin/ip; [ -x "$_UIP" ] || _UIP=ip
_n=0; while "$_UIP" -4 rule del pref 4950 2>/dev/null && [ $_n -lt 200 ]; do _n=$((_n + 1)); done
_n=0; while "$_UIP" -6 rule del pref 4950 2>/dev/null && [ $_n -lt 200 ]; do _n=$((_n + 1)); done
unset _UIP _n

# ===============================================
# STEP 3: Remove QUIC block (both families)
# ===============================================
iptables  -D OUTPUT -p udp --dport 443 -j DROP 2>/dev/null
ip6tables -D OUTPUT -p udp --dport 443 -j DROP 2>/dev/null
iptables  -D OUTPUT -p udp --dport 443 -m owner --uid-owner 0-4294967294 -j DROP 2>/dev/null
ip6tables -D OUTPUT -p udp --dport 443 -m owner --uid-owner 0-4294967294 -j DROP 2>/dev/null

# ===============================================
# STEP 4: Restore ip6tables to default
# ===============================================
ip6tables -D INPUT  -i lo -j ACCEPT 2>/dev/null
ip6tables -D OUTPUT -o lo -j ACCEPT 2>/dev/null
# r22: carrier IPv6 (IMS / VoLTE) and Neighbor Discovery chains of the IPv4-only mode
while ip6tables -D INPUT  -j DNSC_V6ND 2>/dev/null; do :; done
while ip6tables -D OUTPUT -j DNSC_V6ND 2>/dev/null; do :; done
ip6tables -F DNSC_V6ND 2>/dev/null; ip6tables -X DNSC_V6ND 2>/dev/null
while ip6tables -D INPUT  -j DNSC_V6C_IN  2>/dev/null; do :; done
while ip6tables -D OUTPUT -j DNSC_V6C_OUT 2>/dev/null; do :; done
ip6tables -F DNSC_V6C_IN  2>/dev/null; ip6tables -X DNSC_V6C_IN  2>/dev/null
ip6tables -F DNSC_V6C_OUT 2>/dev/null; ip6tables -X DNSC_V6C_OUT 2>/dev/null
ip6tables -P INPUT   ACCEPT 2>/dev/null
ip6tables -P OUTPUT  ACCEPT 2>/dev/null
ip6tables -P FORWARD ACCEPT 2>/dev/null

# ===============================================
# STEP 5: Restore IPv6 kernel settings
# ===============================================
echo 0 > /proc/sys/net/ipv6/conf/all/disable_ipv6     2>/dev/null
echo 0 > /proc/sys/net/ipv6/conf/default/disable_ipv6 2>/dev/null
echo 1 > /proc/sys/net/ipv6/conf/all/accept_ra        2>/dev/null
echo 1 > /proc/sys/net/ipv6/conf/default/accept_ra    2>/dev/null

resetprop --delete net.ipv6.conf.all.disable_ipv6         2>/dev/null
resetprop --delete net.ipv6.conf.default.disable_ipv6     2>/dev/null
resetprop --delete net.ipv6.conf.all.accept_redirects     2>/dev/null
resetprop --delete net.ipv6.conf.default.accept_redirects 2>/dev/null
resetprop --delete net.ipv6.conf.lo.disable_ipv6          2>/dev/null

# ===============================================
# STEP 6: Restore Private DNS to whatever it was BEFORE install.
# Only the module's own value ("off") is replaced: anything else was chosen
# by the user after the install and stays. The record is deleted only after
# the restored value was read back.
# ===============================================
# r22 keeps it in backup/; r21 and older at the top of /data/adb.
PREV_PDNS_FILE="$DATA_DIR/backup/prev-private-dns"
[ -f "$PREV_PDNS_FILE" ] || PREV_PDNS_FILE="/data/adb/dnscrypt-prev-private-dns"
PREV=$(tr -d '[:space:]' 2>/dev/null < "$PREV_PDNS_FILE")
case "$PREV" in off | opportunistic | hostname) ;; *) PREV=opportunistic ;; esac
PDNS_OK=0
_n=0
while [ "$_n" -lt 5 ]; do
  case "$(pdns_get)" in
    "$PREV") PDNS_OK=1; break ;;
    off | null) settings put global private_dns_mode "$PREV" >/dev/null 2>&1 </dev/null
                [ "$(pdns_get)" = "$PREV" ] && { PDNS_OK=1; break; } ;;
    opportunistic | hostname) PDNS_OK=1; break ;;
  esac
  sleep 2
  _n=$((_n + 1))
done
unset _n

# ===============================================
# STEP 7: Remove the runtime and config directory
# ===============================================
installed_again && exit 0
if [ "$PDNS_OK" -eq 1 ]; then
  rm -rf "$DATA_DIR"
else
  # Android did not take the value: keep the record, a later installation
  # still knows what it was. Everything else goes.
  mkdir -p "$DATA_DIR/backup"
  echo "$PREV" > "$DATA_DIR/backup/prev-private-dns"
  for _f in "$DATA_DIR"/* "$DATA_DIR"/.[!.]*; do
    [ "$_f" = "$DATA_DIR/backup" ] || rm -rf "$_f"
  done
  echo "uninstall: Private DNS could not be set back to $PREV" > "$DATA_DIR/backup/uninstall.log"
fi

# ===============================================
# STEP 8: Logs, settings and state of r21 and older (r22 keeps them all
# inside /data/adb/dnscrypt-proxy, removed above)
# ===============================================
rm -f /data/adb/dnscrypt-prev-private-dns
rm -f /data/adb/dnscrypt-proxy-android.conf.bak
rm -f /data/adb/dnscrypt-proxy.log
rm -f /data/adb/dnscrypt-action.log
rm -f /data/adb/dnscrypt-proxy-android.conf
rm -rf /data/adb/dnscrypt-proxy-state

# ===============================================
# STEP 9: The folder on the internal storage, after the first unlock
# ===============================================
WAIT=0
until storage_ready; do
  [ "$WAIT" -ge "$UNLOCK_WAIT" ] && exit 0
  sleep 10
  WAIT=$((WAIT + 10))
done
installed_again && exit 0
rm -rf /storage/emulated/0/dnscrypt-proxy
rm -rf /sdcard/dnscrypt-proxy
rm -rf /data/media/0/dnscrypt-proxy
rm -rf /mnt/runtime/default/emulated/0/dnscrypt-proxy
rm -rf /mnt/runtime/full/emulated/0/dnscrypt-proxy
rm -rf /mnt/runtime/read/emulated/0/dnscrypt-proxy
rm -rf /mnt/runtime/write/emulated/0/dnscrypt-proxy
rm -rf /storage/self/primary/dnscrypt-proxy
) </dev/null >/dev/null 2>&1 &

exit 0
