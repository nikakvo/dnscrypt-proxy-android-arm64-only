ui_print " "
ui_print "******************************"
ui_print "*   dnscrypt-proxy-android   *"
ui_print "*         Arm64 ONLY         *"
# Version from the module.prop being installed (was hard-coded and went stale)
_V=$(sed -n 's/^version=//p' "$MODPATH/module.prop" 2>/dev/null)
[ -n "$_V" ] || _V="?"
_bl=$(( (28 - ${#_V}) / 2 )); [ "$_bl" -lt 0 ] && _bl=0
_br=$(( 28 - ${#_V} - _bl )); [ "$_br" -lt 0 ] && _br=0
ui_print "*$(printf '%*s' "$_bl" '')$_V$(printf '%*s' "$_br" '')*"
unset _V _bl _br
ui_print "******************************"
ui_print "*        Tears Burn          *"
ui_print "******************************"
ui_print " "

# -----------------------------------------------
# Volume key helper
# Returns 0 if Volume UP pressed, 1 if Volume DOWN
# Default (timeout / no input) = DOWN (abort)
# -----------------------------------------------
choose_key() {
  ui_print "   VOL UP   = Yes / Continue"
  ui_print "   VOL DOWN = No  / Abort"
  ui_print "   (30 seconds to respond)"
  ui_print " "

  KEYCHECK="$TMPDIR/keycheck"
  rm -f "$KEYCHECK"

  # -----------------------------------------------
  # Method 1: getevent without arguments
  # Listens to ALL input devices at once
  # -----------------------------------------------
  if command -v getevent >/dev/null 2>&1; then
    getevent -lq 2>/dev/null > "$TMPDIR/keyraw" &
    GETEVENT_PID=$!

    i=0
    while [ $i -lt 30 ]; do
      if grep -q "KEY_VOLUMEUP.*DOWN" "$TMPDIR/keyraw" 2>/dev/null; then
        echo "up" > "$KEYCHECK"; break
      fi
      if grep -q "KEY_VOLUMEDOWN.*DOWN" "$TMPDIR/keyraw" 2>/dev/null; then
        echo "down" > "$KEYCHECK"; break
      fi
      sleep 1
      i=$((i + 1))
    done

    # r10 killed the subshell wrapping the pipeline, not getevent
    # itself, so the process leaked and kept reading input devices for
    # the rest of the session. Kill the PID we actually started.
    kill "$GETEVENT_PID" 2>/dev/null
    kill -9 "$GETEVENT_PID" 2>/dev/null
    rm -f "$TMPDIR/keyraw"
  fi

  RESULT=$(cat "$KEYCHECK" 2>/dev/null)
  rm -f "$KEYCHECK"

  # Default = DOWN (abort) if no input detected.
  # Never remove anything without explicit confirmation.
  [ "$RESULT" = "up" ] && return 0
  return 1
}

MODDIR_ROOT="/data/adb/modules"

# ===============================================
# STEP 1: CONFLICT DETECTION
# ===============================================
ui_print "-----------------------------------------------"
ui_print "* Scanning for conflicting modules and apps..."
ui_print "-----------------------------------------------"
ui_print " "

CONFLICT_MODULES_INFO=""
CONFLICT_MODULES_DIRS=""
CONFLICT_APKS_INFO=""
CONFLICT_APKS_LIST=""

CONFLICT_MOD_KEYWORDS="adaway bindhosts energized systemlesshosts \
dns66 invizible nextdns rethinkdns cloudflared smartdns dnsmasq \
adguard personaldnsfilter blokada nebulo controld"

for dir in "$MODDIR_ROOT"/*/; do
  [ -f "${dir}module.prop" ] || continue
  [ -f "${dir}disable" ]     && continue

  MOD_ID=$(grep   '^id='   "${dir}module.prop" 2>/dev/null | cut -d= -f2 | tr -d '[:space:]')
  MOD_NAME=$(grep '^name=' "${dir}module.prop" 2>/dev/null | cut -d= -f2)

  case "$MOD_ID" in *dnscrypt*) continue ;; esac

  MOD_ID_LOWER=$(echo "$MOD_ID"   | tr '[:upper:]' '[:lower:]')
  MOD_NM_LOWER=$(echo "$MOD_NAME" | tr '[:upper:]' '[:lower:]')

  for KW in $CONFLICT_MOD_KEYWORDS; do
    case "${MOD_ID_LOWER} ${MOD_NM_LOWER}" in
      *"$KW"*)
        DISPLAY="${MOD_NAME:-$MOD_ID} (id: $MOD_ID)"
        CONFLICT_MODULES_INFO="${CONFLICT_MODULES_INFO}  [MODULE] ${DISPLAY}\n"
        CONFLICT_MODULES_DIRS="${CONFLICT_MODULES_DIRS} ${dir}"
        break
        ;;
    esac
  done
done

CONFLICT_PKG_LIST="\
org.adaway \
org.blokada.alarm \
org.blokada.origin.alarm \
com.blokada.slim \
dnsfilter.android \
com.frostnerd.smokescreen \
com.controld.app \
com.nextdns.nextdns \
com.celzero.bravedns \
com.rethinkdns.rethink \
de.measite.minidns \
ru.blockada.app"

for PKG in $CONFLICT_PKG_LIST; do
  if pm list packages 2>/dev/null | grep -q "^package:${PKG}$"; then
    CONFLICT_APKS_INFO="${CONFLICT_APKS_INFO}  [APK]    ${PKG}\n"
    CONFLICT_APKS_LIST="${CONFLICT_APKS_LIST} ${PKG}"
  fi
done

# A running process whose command line contains <name>. Android's own
# tethering DNS forwarder is NOT a conflict: it is /system/bin/dnsmasq,
# started by netd (uid dns_tether = 1052, "--listen-mark") whenever a
# hotspot runs, and the hotspot protection relies on it. Before r16 any
# dnsmasq counted, so the module could not be installed with the hotspot on.
_conflict_proc() { # <name>
  for _cp in /proc/[0-9]*; do
    [ "$_cp" = "/proc/$$" ] && continue
    _cc=$(cat "$_cp/cmdline" 2>/dev/null) || continue
    case "$_cc" in *"$1"*) ;; *) continue ;; esac
    if [ "$1" = "dnsmasq" ]; then
      case "$_cc" in /system/bin/dnsmasq*|/apex/*|*--listen-mark*) continue ;; esac
      grep -q '^Uid:[[:space:]]*1052[[:space:]]' "$_cp/status" 2>/dev/null && continue
    fi
    unset _cp _cc
    return 0
  done
  unset _cp _cc
  return 1
}

CONFLICT_PROCS_INFO=""
for PROC in dnsmasq smartdns cloudflared adguard; do
  if _conflict_proc "$PROC"; then
    CONFLICT_PROCS_INFO="${CONFLICT_PROCS_INFO}  [PROC]   ${PROC} (currently running)\n"
  fi
done

ALL_CONFLICTS="${CONFLICT_MODULES_INFO}${CONFLICT_APKS_INFO}${CONFLICT_PROCS_INFO}"

if [ -n "$(printf '%b' "$ALL_CONFLICTS" | tr -d '[:space:]')" ]; then

  ui_print "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  ui_print "!  CONFLICTS DETECTED - Action required!     !"
  ui_print "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  ui_print " "
  printf '%b' "$ALL_CONFLICTS" | while IFS= read -r line; do
    [ -n "$line" ] && ui_print "$line"
  done
  ui_print " "
  ui_print "  These WILL conflict with dnscrypt-proxy"
  ui_print "  (DNS port 53 / hosts file conflicts)."
  ui_print " "
  ui_print "-----------------------------------------------"
  ui_print "  Remove ALL listed conflicts and continue?"
  ui_print "-----------------------------------------------"
  ui_print " "

  if choose_key; then
    ui_print "* Removing conflicting modules and apps..."
    ui_print " "

    for dir in $CONFLICT_MODULES_DIRS; do
      MOD_ID=$(grep '^id=' "${dir}module.prop" 2>/dev/null | cut -d= -f2 | tr -d '[:space:]')
      ui_print "  * Disabling + marking for removal: $MOD_ID"
      touch "${dir}disable" 2>/dev/null
      touch "${dir}remove"  2>/dev/null
    done

    for PKG in $CONFLICT_APKS_LIST; do
      ui_print "  * Uninstalling APK: $PKG"
      pm uninstall --user 0 "$PKG" >/dev/null 2>&1 || \
      pm uninstall          "$PKG" >/dev/null 2>&1
    done

    ui_print " "
    ui_print "  NEXT STEPS:"
    ui_print "  1. Close this installer"
    ui_print "  2. Reboot your device"
    ui_print "  3. Flash dnscrypt-proxy again"
    ui_print " "
    abort "Reboot required. Flash again after reboot."
  else
    ui_print " "
    ui_print "* Aborted by user."
    abort "Installation aborted: conflicts not resolved."
  fi
else
  ui_print "* No conflicts detected."
  ui_print " "
fi

# ===============================================
# MAIN INSTALLATION
# ===============================================
#
# PATH CHANGE IN r11 - this is the important one.
#
# Everything the daemon reads now lives in /data/adb/dnscrypt-proxy.
# It used to live on /storage/emulated/0, which is FUSE: it mounts
# late, it is not visible in every mount namespace, and on an FBE
# device it does not exist at all until the first unlock. A daemon
# that starts at post-fs-data and reads its config from there is
# racing the storage stack on every single boot, and when it loses
# the race the DNS redirect is already installed with nothing behind
# it. That is the "no internet until I reflash" case.
#
# /data/adb is available before any of this matters.
#
# The sdcard folder stays, as the place you edit things. service.sh
# copies the small user-editable files inward whenever their mtime
# changes, so editing dnscrypt-proxy.toml there still works and takes
# effect within a minute, without a reboot.
# ===============================================

BINARY_PATH="$MODPATH/binary/dnscrypt-proxy-arm64"
CONFIG_PATH="$MODPATH/config"
# r22: one folder for everything (see sh/common.sh, "Paths").
DATA_DIR="/data/adb/dnscrypt-proxy"
LISTS_DIR="$DATA_DIR/lists"
RESOLVERS_DIR="$DATA_DIR/resolvers"
LOGS_DIR="$DATA_DIR/logs"
BACKUP_DIR="$DATA_DIR/backup"
SD_DIR="/storage/emulated/0/dnscrypt-proxy"
CONFIG_FILE="$DATA_DIR/dnscrypt-proxy.toml"
LIST_FILES="custom-blocked-names.txt allowed-names.txt allowed-ips.txt blocked-ips.txt"
SYNC_FILES="dnscrypt-proxy.toml $LIST_FILES"
data_path() { # sdcard mirror name -> file on /data
  case "$1" in dnscrypt-proxy.toml) echo "$CONFIG_FILE" ;; *) echo "$LISTS_DIR/$1" ;; esac
}

# A running dnscrypt-proxy (this module, before the update) is left alone.
# Stopping it opened DNS until the reboot: its watchdog tried to start it
# again from the old module folder, which the root manager has already
# replaced, and the failsafe removed the redirect. Left running, it keeps
# DNS encrypted until the reboot starts the new version.
# Found by /proc/PID/comm: busybox ash's pgrep/pkill -x compare against
# argv[0] (the full path) and never match.
_running=0
for _d in /proc/[0-9]*; do
  [ "$(cat "$_d/comm" 2>/dev/null)" = "dnscrypt-proxy" ] && { _running=1; break; }
done
if [ "$_running" -eq 1 ]; then
  ui_print "* The running dnscrypt-proxy keeps running until you reboot - DNS stays encrypted meanwhile."
fi
unset _d _running

ui_print "* Creating the binary path."
mkdir -p "$MODPATH/system/bin"

ui_print "* Creating the runtime path: $DATA_DIR"
mkdir -p "$DATA_DIR" "$LISTS_DIR" "$RESOLVERS_DIR" "$LOGS_DIR" "$BACKUP_DIR"
mkdir -p "$SD_DIR"

# -----------------------------------------------
# r22: from r21 or older - files spread over /data/adb and flat in
# $DATA_DIR. They are COPIED into the new layout here, never moved: the
# old version keeps running until the reboot and still uses the old paths
# (moving the blocklist away under the running daemon would empty it on
# its next reload). The first boot of this version (post-fs-data,
# layout_migrate) takes anything changed meanwhile and removes the old
# copies. The download cache (sources/) is moved then too - it is big.
# -----------------------------------------------
_legacy=0
for _f in $LIST_FILES blocked-names.txt custom-sources.txt .last_update .last_update_epoch \
          .last_update_attempt .last_update_report; do
  if [ -f "$DATA_DIR/$_f" ] && [ ! -f "$LISTS_DIR/$_f" ]; then
    cp -p "$DATA_DIR/$_f" "$LISTS_DIR/$_f" 2>/dev/null && _legacy=1
  fi
done
if [ -f /data/adb/dnscrypt-proxy-android.conf ] && [ ! -f "$DATA_DIR/settings.conf" ]; then
  cp -p /data/adb/dnscrypt-proxy-android.conf "$DATA_DIR/settings.conf" 2>/dev/null && _legacy=1
fi
if [ -f /data/adb/dnscrypt-prev-private-dns ] && [ ! -f "$BACKUP_DIR/prev-private-dns" ]; then
  cp -p /data/adb/dnscrypt-prev-private-dns "$BACKUP_DIR/prev-private-dns" 2>/dev/null
fi
[ "$_legacy" -eq 1 ] && ui_print "* New folder layout: everything now lives in $DATA_DIR (the old files are moved at the next boot)"
unset _f _legacy

if [ -f "$BINARY_PATH" ]; then
  ui_print "* Copying the binary file."
  cp -af "$BINARY_PATH" "$MODPATH/system/bin/dnscrypt-proxy"
else
  abort "arm64 binary is missing! This module supports arm64 only."
fi

# -----------------------------------------------
# One-time migration from the old sdcard layout.
# Keeps the two files that represent real user work: the downloaded
# blocklist and the hand-written custom list. Everything else is
# regenerated from the module.
# -----------------------------------------------
for OLD in "$SD_DIR" /sdcard/dnscrypt-proxy /data/media/0/dnscrypt-proxy; do
  [ -d "$OLD" ] || continue
  if [ -f "$OLD/blocked-names.txt" ] && [ ! -f "$LISTS_DIR/blocked-names.txt" ]; then
    ui_print "* Migrating blocked-names.txt from $OLD"
    cp -f "$OLD/blocked-names.txt" "$LISTS_DIR/blocked-names.txt" 2>/dev/null
  fi
  # The name was misspelled "gustum-blocked-names.txt" up to r8.
  if [ -f "$OLD/gustum-blocked-names.txt" ] && [ ! -f "$OLD/custom-blocked-names.txt" ]; then
    mv -f "$OLD/gustum-blocked-names.txt" "$OLD/custom-blocked-names.txt" 2>/dev/null
    ui_print "* Renamed gustum-blocked-names.txt -> custom-blocked-names.txt"
  fi
  if [ -f "$OLD/custom-blocked-names.txt" ] && [ ! -f "$LISTS_DIR/custom-blocked-names.txt" ]; then
    ui_print "* Migrating custom-blocked-names.txt from $OLD"
    cp -f "$OLD/custom-blocked-names.txt" "$LISTS_DIR/custom-blocked-names.txt" 2>/dev/null
  fi
done

# -----------------------------------------------
# Back up the existing config, then refresh everything the module
# owns. Note cp -f, not cp -af: -a preserves timestamps, which meant
# every reflash reinstalled public-resolvers.md still dated December
# 2025 and the freshly installed cache was already months stale.
# -----------------------------------------------
# One backup, replaced on every update: the config as it was before this
# install. Up to r18 every flash added a dated copy and they piled up.
# (Not dnscrypt-proxy.toml.bak - that one is the resolver switch's own
# short-lived rollback copy.)
BACKUP_NAME="dnscrypt-proxy.toml.before-update"
if [ -f "$CONFIG_FILE" ]; then
  ui_print "* Backing up existing config to: backup/$BACKUP_NAME"
  cp -f "$CONFIG_FILE" "$BACKUP_DIR/$BACKUP_NAME" 2>/dev/null
fi
_old=0
for _b in "$DATA_DIR"/dnscrypt-proxy.toml-*.bak; do
  [ -f "$_b" ] || continue
  rm -f "$_b" && _old=$((_old + 1))
done
[ "$_old" -gt 0 ] && ui_print "* Removed $_old dated config backup(s) from older versions"
unset _b _old

# Refresh what the module owns; the user's lists (custom, allow, the two IP
# lists - mirrored to the sdcard for editing) and the built blocklist are
# only created from the templates when they do not exist yet. Up to r12
# every update replaced them with the empty templates.
if [ -d "$CONFIG_PATH" ]; then
  ui_print "* Installing configuration into $DATA_DIR"
  [ -f "$CONFIG_PATH/dnscrypt-proxy.toml" ] || abort "Configuration file (.toml) is missing!"
  cp -f "$CONFIG_PATH/dnscrypt-proxy.toml" "$CONFIG_FILE" 2>/dev/null
  for f in public-resolvers.md public-resolvers.md.minisig public-resolvers.md.minisig2 relays.md relays.md.minisig relays.md.minisig2; do
    [ -f "$CONFIG_PATH/$f" ] && cp -f "$CONFIG_PATH/$f" "$RESOLVERS_DIR/$f" 2>/dev/null
  done
  for f in $LIST_FILES blocked-names.txt; do
    if [ -f "$LISTS_DIR/$f" ]; then
      ui_print "* Kept your existing $f"
    elif [ -f "$CONFIG_PATH/$f" ]; then
      cp -f "$CONFIG_PATH/$f" "$LISTS_DIR/$f" 2>/dev/null
    fi
  done
else
  abort "Configuration file (.toml) is missing!"
fi
rm -f "$DATA_DIR/gustum-blocked-names.txt" 2>/dev/null

# -----------------------------------------------
# Resolvers across an update.
#
# The new toml is installed fresh (new defaults, new comments). Then:
#  - if the previous server_names was a module default (r11-r15:
#    cloudflare, quad9, mullvad-base-doh; r16-2.1.20-r3: cloudflare, quad9,
#    mullvad-doh), the new default is kept - nobody chose the old one;
#  - 2.1.20-r4: Mullvad's public DNS closed on 2026-11-02, so mullvad-*
#    names are dropped from a list picked in the WebUI (nothing is left ->
#    the new default). Other picks, Quad9 included, stay as chosen;
#  - otherwise the resolvers picked in the WebUI are carried over, with
#    their stamps taken from the NEW public-resolvers.md, so an updated
#    stamp reaches them too. A name the new list no longer has keeps its
#    old stamp rather than being dropped.
# -----------------------------------------------
toml_names() { # <toml> -> names, one per line
  awk '/^server_names[ \t]*=/{on=1} on{s=s $0} on&&/\]/{exit}
       END{while(match(s,/\047[^\047]+\047/)){print substr(s,RSTART+1,RLENGTH-2); s=substr(s,RSTART+RLENGTH)}}' "$1"
}
md_stamp() { # <name>
  awk -v n="## $1" '$0==n{f=1;next} f&&/^## /{exit} f&&/^sdns:\/\//{print;exit}' "$RESOLVERS_DIR/public-resolvers.md"
}
old_stamp() { # <toml> <name>
  awk -v n="[static.'$2']" '$0==n{f=1;next} f&&/^stamp/{sub(/^stamp[ \t]*=[ \t]*\047/,""); sub(/\047.*$/,""); print; exit} f&&/^\[/{exit}' "$1"
}

OLD_TOML="$BACKUP_DIR/$BACKUP_NAME"
if [ -n "$BACKUP_NAME" ] && [ -f "$OLD_TOML" ]; then
  OLD_LIST=$(toml_names "$OLD_TOML" | tr '\n' ' ')
  NEW_LIST=$(toml_names "$CONFIG_FILE" | tr '\n' ' ')
  case "$OLD_LIST" in
    "cloudflare quad9-dnscrypt-ip4-nofilter-pri mullvad-base-doh " | \
    "cloudflare quad9-dnscrypt-ip4-nofilter-pri mullvad-doh ")
      ui_print "* Resolvers: new default ($(echo $NEW_LIST | tr ' ' ','))"
      OLD_LIST="" ;;
  esac
  _dead=""; _keep=""
  for _n in $OLD_LIST; do
    case "$_n" in mullvad-*) _dead="$_dead${_dead:+,}$_n" ;; *) _keep="$_keep$_n " ;; esac
  done
  if [ -n "$_dead" ]; then
    ui_print "* Removed $_dead - Mullvad's public DNS closed on 2026-11-02"
    OLD_LIST=$_keep
    [ -n "$OLD_LIST" ] || ui_print "* Resolvers: new default ($(echo $NEW_LIST | tr ' ' ','))"
  fi
  unset _dead _keep _n
  case "$OLD_LIST" in
    "" | "$NEW_LIST")
      [ -n "$OLD_LIST" ] && [ "$OLD_LIST" != "$NEW_LIST" ] && \
        ui_print "* Resolvers: new default ($(echo $NEW_LIST | tr ' ' ','))"
      ;;
    *)
      _names=""
      for _n in $OLD_LIST; do _names="$_names${_names:+, }'$_n'"; done
      awk -v names="server_names = [$_names]" '
        skip && /\]/ { skip = 0; next }
        skip { next }
        /^server_names[ \t]*=/ { print names; if ($0 !~ /\]/) skip = 1; next }
        /^\[static\]/ { exit }
        { print }' "$CONFIG_FILE" > "$CONFIG_FILE.new"
      {
        echo "[static]"
        echo ""
        echo "## Managed by the module (WebUI -> Tools -> Resolvers)."
        for _n in $OLD_LIST; do
          _st=$(md_stamp "$_n")
          [ -n "$_st" ] || _st=$(old_stamp "$OLD_TOML" "$_n")
          echo ""
          echo "[static.'$_n']"
          echo "stamp = '$_st'"
        done
      } >> "$CONFIG_FILE.new"
      mv -f "$CONFIG_FILE.new" "$CONFIG_FILE"
      ui_print "* Kept your resolvers: $(echo $OLD_LIST | tr ' ' ',')"
      unset _names _n _st
      ;;
  esac
fi

# -----------------------------------------------
# Login of the monitoring page (127.0.0.1:5555): without one, any app on
# the phone could read the queried names there. Kept from the previous
# config (a login set by hand too); a new random password otherwise.
# -----------------------------------------------
if [ -f "$MODPATH/sh/monitor.sh" ]; then
  . "$MODPATH/sh/monitor.sh"
  if mon_ensure "$CONFIG_FILE" "$OLD_TOML"; then
    if [ "$MON_NEW" = 1 ]; then
      ui_print "* Monitoring page: new login created (WebUI -> System -> Monitor login)"
    else
      ui_print "* Monitoring page: kept your login"
    fi
  else
    ui_print "! Monitoring page: could not set a login - check WebUI -> System"
  fi
fi

# -----------------------------------------------
# Mirror the small editable files out to the sdcard so they can still
# be edited with a normal file manager. The big generated blocklist
# stays on /data - copying 7.6 MB across FUSE on every install, for a
# file nobody edits by hand, is pure cost.
# -----------------------------------------------
ui_print "* Mirroring editable files to $SD_DIR"
for f in $SYNC_FILES; do
  _dp=$(data_path "$f")
  [ -f "$_dp" ] || continue
  if [ "$f" = dnscrypt-proxy.toml ] && command -v mon_sd_copy >/dev/null 2>&1; then
    mon_sd_copy "$_dp" "$SD_DIR/$f" 2>/dev/null   # password masked
  else
    cp -f "$_dp" "$SD_DIR/$f" 2>/dev/null
  fi
done
unset _dp
# Make the /data copies unambiguously the newest, so the first sync pass
# after boot does not mistake the mirror for a user edit and restart the
# daemon for nothing.
find "$DATA_DIR" "$LISTS_DIR" -maxdepth 1 -type f -exec touch {} \; 2>/dev/null

cat > "$SD_DIR/READ-ME-FIRST.txt" << 'SDEOF'
This folder is a MIRROR for editing.

The files dnscrypt-proxy actually reads live in:
    /data/adb/dnscrypt-proxy/

Edit the files here; the module copies any changed file into the real
location within about a minute. Changing dnscrypt-proxy.toml restarts
the daemon, changing a list file reloads it without downtime.

dnscrypt-proxy.toml here may only name files in these two folders, with
logs named *.log. Apps with file access can edit this copy, so a config
that points anywhere else is not used (the module's log says why).

Why the move: /storage/emulated/0 is FUSE. It mounts late, it is not
visible to every process at boot, and on an encrypted device it does
not exist at all until you first unlock the phone. Running the daemon
off it meant racing the storage stack on every boot - and when the
race was lost, the DNS redirect was already installed with nothing
listening behind it. That is what caused "no internet until I reflash".

blocked-names.txt is not mirrored here - it is several MB and generated
by the Update Blocklist button. Look for it in /data/adb/dnscrypt-proxy/lists/.
SDEOF

# -----------------------------------------------
# Permissions
# -----------------------------------------------
ui_print "* Setting permissions."
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/system/bin/dnscrypt-proxy" 0 0 0755
set_perm "$MODPATH/service.sh"          0 0 0755
set_perm "$MODPATH/post-fs-data.sh"     0 0 0755
set_perm "$MODPATH/uninstall.sh"        0 0 0755
set_perm "$MODPATH/update-blocklist.sh" 0 0 0755
set_perm "$MODPATH/ctl.sh"              0 0 0755
set_perm "$MODPATH/sh/common.sh"        0 0 0755
set_perm "$MODPATH/sh/rules.sh"         0 0 0755
set_perm "$MODPATH/sh/blocklist.sh"     0 0 0755
set_perm "$MODPATH/sh/tools.sh"         0 0 0755
set_perm "$MODPATH/sh/resolvers.sh"     0 0 0755
set_perm "$MODPATH/sh/monitor.sh"       0 0 0755
chmod 0700 "$DATA_DIR" 2>/dev/null
# the config and its backups hold the monitoring password
chmod 0600 "$CONFIG_FILE" "$BACKUP_DIR"/dnscrypt-proxy.toml* 2>/dev/null
chown 0:0  "$DATA_DIR" 2>/dev/null

# -----------------------------------------------
# Runtime verification
# -----------------------------------------------
ui_print "* Verifying installed binary..."
VERIFY_BIN="$MODPATH/system/bin/dnscrypt-proxy"
VERIFY_OK=0

if [ -f "$VERIFY_BIN" ] && [ -x "$VERIFY_BIN" ]; then
  VERSION_OUT=$("$VERIFY_BIN" -version 2>&1)
  if echo "$VERSION_OUT" | grep -q "2\.[0-9]"; then
    ui_print "* Binary verified: $VERSION_OUT"
    VERIFY_OK=1
  else
    ui_print "* Binary present but -version returned unexpected output."
    ui_print "  Output: $VERSION_OUT"
  fi
else
  ui_print "* Binary not found or not executable at expected path."
fi

# -----------------------------------------------
# Config sanity check: the installed toml must parse, or the daemon
# will never start and the redirect will sit there black-holing DNS
# until the failsafe fires. Better to know now, at flash time.
# -----------------------------------------------
if [ "$VERIFY_OK" -eq 1 ]; then
  ui_print "* Checking configuration..."
  CHECK_OUT=$(cd "$DATA_DIR" && "$VERIFY_BIN" -config "$CONFIG_FILE" -check 2>&1)
  if [ $? -eq 0 ]; then
    ui_print "* Configuration OK."
  else
    ui_print " "
    ui_print "!  WARNING: config check failed:"
    ui_print "   $CHECK_OUT"
    ui_print " "
  fi
fi

if [ "$VERIFY_OK" -eq 0 ]; then
  ui_print " "
  ui_print "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  ui_print "!  WARNING: Binary verification failed!      !"
  ui_print "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  ui_print " "
  ui_print "  Possible causes:"
  ui_print "    - SELinux policy blocking execution"
  ui_print "    - Mount namespace not working"
  ui_print "    - Incompatible binary for this device"
  ui_print " "
fi

# -----------------------------------------------
# Settings file, created once and never overwritten.
# -----------------------------------------------
CONF="$DATA_DIR/settings.conf"
# No settings file = this module was never installed here (it is created
# below, and uninstall removes it). Used for the Private DNS record.
FIRST_INSTALL=0
[ -f "$CONF" ] || FIRST_INSTALL=1
if [ ! -f "$CONF" ]; then
  cat > "$CONF" << 'CONFEOF'
# dnscrypt-proxy-android settings
# Changes apply within seconds. This file is never overwritten by updates.

# How IPv6 is handled. Easiest to change from the WebUI (System tab),
# which applies it immediately.
#   ipv4    IPv6 blocked by the firewall (except the carrier's own VoLTE /
#           MMS networks), AAAA blocked. Strongest leak protection. Default.
#   compat  IPv6 on, IPv6 DNS goes through the proxy, AAAA still blocked.
#           For IPv6-only carriers (464XLAT), where "ipv4" means no
#           connection at all. Apps keep using IPv4.
#   dual    IPv6 on, IPv6 DNS goes through the proxy, AAAA allowed.
IP_MODE=ipv4

# Keep forcing disable_ipv6 back to 1 on every network interface.
# 0 = no (default). IPv6 is stopped by the ip6tables DROP policy, which
# does not care what addresses exist on an interface, and apps never try
# IPv6 anyway because block_ipv6 in the toml means they get no AAAA
# records. On a phone the modem's PDN contexts (rmnet_dataN) re-enable
# IPv6 on a timer, so turning this on becomes an endless tug-of-war with
# the baseband that makes dnscrypt-proxy rotate its keys every minute for
# nothing - and it can break VoLTE/SMS where the IMS context is
# IPv6-only.
# 1 = yes, fight it anyway.
IPV6_PER_IFACE_ENFORCE=0

# How many lines of logs/dnscrypt-proxy.log to keep. Rotation kicks
# in at twice this number. Default 1500, roughly half a day and about
# 350 KB: dnscrypt-proxy logs a two-line "Network change detected" pair
# about once a minute on devices whose modem keeps recreating its rmnet
# contexts, and a smaller budget evicts everything else within hours.
LOG_KEEP_LINES=1500

# Drop outbound UDP/443 (QUIC), on both IPv4 and IPv6.
# 1 = on (default). Stops Chrome/YouTube and similar from using
# QUIC's built-in DoH to bypass this proxy. Browsers fall back to
# TLS/TCP transparently; a few QUIC-only apps will not work.
# Set to 0 if you need HTTP/3.
QUIC_BLOCK=1

# Restart dnscrypt-proxy automatically when it stops answering.
# 1 = on (default). The watchdog asks the daemon a question it answers
# locally (an .invalid name, needs block_undelegated = true in the toml)
# every 30s; three missed answers in a row means it is hung, and it is
# restarted - at most 5 times in 15 minutes.
# 0 = off. A hung daemon is only reported, never restarted.
HEALTH_RESTART=1

# Blocklist sources, comma-separated ids. Easiest to change from the
# WebUI (Dashboard -> Update Blocklist -> Sources). "none" = custom list only.
BLOCKLIST_SOURCES=oisd-big

# Automatic blocklist update: off | daily | weekly
BLOCKLIST_AUTO=off

# Hotspot / USB / Bluetooth tethering clients.
# HOTSPOT_DNS=1: every DNS query a client sends, to any server, goes
#   through this proxy too (blocklists included). 0 = off (default):
#   clients that use the phone as DNS server are covered anyway, clients
#   with their own server (8.8.8.8 etc.) are not.
# HOTSPOT_DOT=1: block DNS-over-TLS/QUIC (port 853) for clients, so a
#   phone with Private DNS "Automatic" falls back to plain DNS and to
#   this proxy. A client with a Private DNS hostname set has no DNS then.
HOTSPOT_DNS=0
HOTSPOT_DOT=0
CONFEOF
  ui_print "* Created settings file: $CONF"
else
  ui_print "* Existing settings file kept: $CONF"
  # New keys are appended to an existing settings file rather than
  # rewriting it, so upgrades never clobber what the user has set.
  # The script defaults match these values, so behaviour is identical
  # either way - this only makes the option visible and editable.
  if ! grep -q '^IP_MODE=' "$CONF" 2>/dev/null; then
    # Carry the old meaning over: IPV6_KILL=0 left IPv6 alone -> dual.
    _mode=ipv4
    grep -q '^IPV6_KILL=0' "$CONF" 2>/dev/null && _mode=dual
    cat >> "$CONF" << ADD6EOF

# How IPv6 is handled: ipv4 | compat | dual. Easiest to change from the
# WebUI (System tab). IPV6_KILL and IPV6_AUTO_LIFT are no longer used.
IP_MODE=$_mode
ADD6EOF
    ui_print "* Added new setting IP_MODE=$_mode to $CONF"
  fi
  if ! grep -q '^IPV6_PER_IFACE_ENFORCE=' "$CONF" 2>/dev/null; then
    cat >> "$CONF" << 'ADD2EOF'

# Keep forcing disable_ipv6 back to 1 on every network interface.
# 0 = no (default). The ip6tables DROP policy is what stops IPv6; this
# only fights the modem's rmnet PDN contexts, which re-enable it on a
# timer, and can break VoLTE/SMS on IPv6-only IMS.
# 1 = yes, fight it anyway.
IPV6_PER_IFACE_ENFORCE=0
ADD2EOF
    ui_print "* Added new setting IPV6_PER_IFACE_ENFORCE=0 to $CONF"
  fi
  if ! grep -q '^LOG_KEEP_LINES=' "$CONF" 2>/dev/null; then
    cat >> "$CONF" << 'ADD3EOF'

# How many lines of logs/dnscrypt-proxy.log to keep. Rotation kicks
# in at twice this number. Default 1500, roughly half a day.
LOG_KEEP_LINES=1500
ADD3EOF
    ui_print "* Added new setting LOG_KEEP_LINES=1500 to $CONF"
  fi
  if ! grep -q '^HEALTH_RESTART=' "$CONF" 2>/dev/null; then
    cat >> "$CONF" << 'ADD4EOF'

# Restart dnscrypt-proxy automatically when it stops answering.
# 1 = on (default), at most 5 times in 15 minutes. 0 = only report it.
HEALTH_RESTART=1
ADD4EOF
    ui_print "* Added new setting HEALTH_RESTART=1 to $CONF"
  fi
  if ! grep -q '^BLOCKLIST_SOURCES=' "$CONF" 2>/dev/null; then
    cat >> "$CONF" << 'ADD5EOF'

# Blocklist sources, comma-separated ids. Easiest to change from the
# WebUI (Dashboard -> Update Blocklist -> Sources). "none" = custom list only.
BLOCKLIST_SOURCES=oisd-big

# Automatic blocklist update: off | daily | weekly
BLOCKLIST_AUTO=off
ADD5EOF
    ui_print "* Added blocklist source settings to $CONF"
  fi
  if ! grep -q '^HOTSPOT_DNS=' "$CONF" 2>/dev/null; then
    cat >> "$CONF" << 'ADD6HSEOF'

# Hotspot / USB / Bluetooth tethering clients.
# HOTSPOT_DNS=1: every DNS query a client sends, to any server, goes
#   through this proxy too (blocklists included). 0 = off (default):
#   clients that use the phone as DNS server are covered anyway, clients
#   with their own server (8.8.8.8 etc.) are not.
# HOTSPOT_DOT=1: block DNS-over-TLS/QUIC (port 853) for clients, so a
#   phone with Private DNS "Automatic" falls back to plain DNS and to
#   this proxy. A client with a Private DNS hostname set has no DNS then.
HOTSPOT_DNS=0
HOTSPOT_DOT=0
ADD6HSEOF
    ui_print "* Added hotspot settings HOTSPOT_DNS=0, HOTSPOT_DOT=0 to $CONF"
  fi
fi

# Selected blocklist sources that no longer exist in the catalog (e.g.
# "module-extra", removed in 2.1.18-r19) are dropped from the selection, so
# the setting shows only what is really used.
if [ -f "$CONF" ]; then
  _bl_ids=$(sed -n '/^bl_catalog()/,/^EOF$/p' "$MODPATH/sh/blocklist.sh" | grep -E '^[a-z0-9-]+[|]' | cut -d'|' -f1)
  _bl_cur=$(sed -n 's/^BLOCKLIST_SOURCES=//p' "$CONF" | tail -n 1)
  _bl_new=""; _bl_drop=""
  for _bl_i in $(echo "$_bl_cur" | sed 's/,/ /g'); do
    case "$_bl_i" in
      none) continue ;;
      url-*) _bl_new="${_bl_new:+$_bl_new,}$_bl_i" ;;
      *) if echo "$_bl_ids" | grep -qx "$_bl_i"; then _bl_new="${_bl_new:+$_bl_new,}$_bl_i"; else _bl_drop="$_bl_drop $_bl_i"; fi ;;
    esac
  done
  if [ -n "$_bl_drop" ]; then
    sed -i "s/^BLOCKLIST_SOURCES=.*/BLOCKLIST_SOURCES=${_bl_new:-none}/" "$CONF"
    ui_print "* Removed blocklist source(s) that no longer exist:$_bl_drop"
  fi
  unset _bl_ids _bl_cur _bl_new _bl_drop _bl_i
fi

ui_print "* Disabling Android 9+ Private DNS mode."
# Remember what it was, so uninstall can put it back instead of
# guessing "opportunistic" for everybody.
#
# Recorded on the FIRST install only (no settings file yet), and always -
# "off" included. r12 skipped "off", so uninstall found no record and
# switched Private DNS on for someone who had it off. On an update the
# current value is the module's own "off", so it is not recorded then; a
# record from the first install is kept as it is.
PREV_PDNS_FILE="$BACKUP_DIR/prev-private-dns"
if [ "$FIRST_INSTALL" -eq 1 ] && [ ! -f "$PREV_PDNS_FILE" ]; then
  PREV_PDNS=$(settings get global private_dns_mode 2>/dev/null)
  # "null" = never set: the Android default, which is opportunistic.
  case "$PREV_PDNS" in
    off | opportunistic | hostname) : ;;
    *) PREV_PDNS=opportunistic ;;
  esac
  echo "$PREV_PDNS" > "$PREV_PDNS_FILE" 2>/dev/null
fi
settings put global private_dns_mode off

ui_print "* Cleaning up unnecessary files."
rm -rf "$MODPATH/binary"

ui_print " "
ui_print "* Done! DNSCrypt Proxy installed cleanly."
ui_print "* Everything now lives in /data/adb/dnscrypt-proxy"
ui_print "* Edit via /storage/emulated/0/dnscrypt-proxy"
ui_print "* Reboot your device to activate."
ui_print " "
