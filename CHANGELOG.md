# Changelog

## 2.1.22

* **Works cleanly next to the other modules** - it stops only its own old helper processes, never those of another module
* **Fresh status when you open the WebUI** - after a long quiet time it could show old numbers for a moment

---

## 2.1.22-r2

Clean uninstall on every boot, a status that follows the network, and fixes from a full review of the scripts.

* **Uninstall always finishes** - also after a slow boot or with a locked phone; the sdcard folder goes after you unlock it, and a Private DNS setting you changed yourself stays
* **Flashing again while an uninstall is still waiting is safe** - nothing of the new install is deleted
* **Safer config on the sdcard** - a config that would write outside the module's folders is refused, the current one stays and the Log names the setting
* **The status shows a lost internet connection** - it no longer says "working" because of a cached answer, and follows it within about 20 seconds while the WebUI is open, also when only the DNS servers stop answering
* **Almost no work in the background** - the watchdog sleeps until something happens (network change, someone using iptables, changed setting or file, dnscrypt-proxy stopping) instead of checking everything every 10 seconds. A firewall rule removed by something else is normally back within a few seconds, TCP rules included
* **Recent Queries reaches further back** - and the cache hit ratio no longer counts the module's own health checks
* **No false "Nothing resolves"** - one slow answer is not reported as a problem any more
* **The status is right on mobile data** - the background check did not recognise the mobile network
* **Wi-Fi login pages stay open** - also when Android is slow to answer, and after a login that took longer than 90 seconds
* **The config can be read only by root** - an edit on the sdcard left it open to other users; existing files are repaired at boot
* **The files on the sdcard are only touched after you unlock the phone** - an edit made shortly before a reboot could be ignored, and the config copy there could stay old after an update
* **No extra DNS restart after an update** - it happened in the two IPv6 modes about a minute and a half after the first boot
* **Switching the IP mode is safe at any moment** - the background check could double a firewall rule or, in rare cases, block IPv6 again right after a switch to a mode that allows it
* **Pause, Resume and the switches always win at once** - in rare cases the background check put the DNS redirect back right after Pause for up to 10 seconds, or doubled a hotspot or QUIC rule until its next look
* **Blocklists are downloaded only over a checked connection** - if that fails, the last good copy is used
* dnscrypt-proxy, the resolver lists, your settings and lists are unchanged

---

## 2.1.22-r1

VoLTE in IPv4 only follows the carrier's network reliably.

* **IPv4 only: the carrier's VoLTE network is followed at once when it changes** - the module keeps IPv6 open for the carrier's VoLTE network only. When that network and mobile data swapped their interface names after a reconnect, when Android listed it a moment late, or when Android did not answer once, VoLTE could stay blocked for up to 5 minutes - and in the first case the exception stayed on the mobile data interface meanwhile. The module now recognises every new network and looks again until the list is settled
* Help: with two SIMs, a call on the SIM that does not carry your mobile data can stop the data until you hang up - in every IP mode, with or without this module
* dnscrypt-proxy, the resolver lists, your settings and lists are unchanged

---

## 2.1.22 (first build, versionCode 58)

**dnscrypt-proxy updated to the official [2.1.22](https://github.com/DNSCrypt/dnscrypt-proxy/releases/tag/2.1.22) release:**

* The cache no longer hands out answers fetched with the CD (checking disabled) bit to other apps. Stale answers served while a server is failing are no longer cached again as fresh ones, and the failing server is now penalized
* UDP retries to DNSCrypt servers now work (before, the first attempt used up the whole timeout). This matters if you pick a DNSCrypt server; the module's default servers use DoH
* Apps that don't support EDNS now get truncated answers instead of answers larger than 512 bytes
* Lookups for `resolver.arpa` (used by apps to discover encrypted resolvers, RFC 9462) are answered locally with an empty reply instead of being sent upstream
* IP rules (`allowed-ips.txt`, `blocked-ips.txt`) now match IPv6 addresses written in any form, and wildcard IP rules fall back to shorter prefixes. Inline comments starting with `#` are now stripped in all rule files
* Resolver lists can now be signed with post-quantum Minisign 2 keys (`.minisig2` signature files)
* Other upstream fixes (cloaking, DNS64, HTTP/3 with a proxy, ODoH relays, the local DoH server, `fallback_resolvers`, captive portal rules) touch features that are off in this module unless you turn them on in `dnscrypt-proxy.toml`
* `dnscrypt-proxy.toml`: 2.1.22 adds no new settings. The only example change is the new post-quantum signing key in the remote source blocks, which this module keeps disabled; the commented-out blocks now carry the new key, and a short note explains the two signature formats. Your settings and lists carry over as they are
* The resolver lists (`public-resolvers.md`, `relays.md`) are the current signed ones, now shipped with both signature files (`.minisig` and `.minisig2`). All resolvers in the WebUI's curated picks are still in the list
* The module's scripts and WebUI are unchanged (the installer just also copies the new signature files)

---

## 2.1.21

**dnscrypt-proxy updated to the official [2.1.21](https://github.com/DNSCrypt/dnscrypt-proxy/releases/tag/2.1.21) release:**

* Forwarded replies that answer a different question than the one asked are now rejected (before, dnscrypt-proxy fell back to the normal resolvers). This matters only if you add your own `forwarding_rules`
* Cloaking creates PTR records for every IPv6 address of a cloaked name, and Anonymized DNS routes with a wildcard pick IPv6 relays correctly. Both are off in this module unless you turn them on in `dnscrypt-proxy.toml`
* dnscrypt-proxy's own default bootstrap and network-probe address moved from Quad9 to Google `8.8.8.8`. The module already uses Cloudflare `1.1.1.1` / `1.0.0.1` and Google `8.8.8.8` since 2.1.20-r4, so nothing changes for you
* `dnscrypt-proxy.toml` is unchanged: 2.1.21 adds no new settings, and its only example change (the bootstrap and probe addresses) was already in the module. Your settings and lists carry over as they are
* The resolver list (`public-resolvers.md`) is the current signed one
* The module's scripts and WebUI are unchanged

---

## 2.1.20-r6

One phone Back leaves Help.

* **One phone Back leaves Help** - the contents and the links to other sections no longer add steps to the phone's Back, however many sections you opened
* The module's scripts are unchanged

---

## 2.1.20-r5

Outside links open in your browser, and the WebUI loads nothing from the internet.

* **Outside links open in your browser instead of inside the WebUI, where a site could reach the root manager's bridge (it runs commands as root)**: DNS Test, Ads Test, Ads Test 2, My IP and the links at the bottom of Help. They open in the app set to open that address (usually your browser); Back returns to the WebUI, still open
* **Monitor ↗ opens the monitoring page in your browser**, no longer inside the WebUI (the page shows the names any app looked up - text from outside, shown next to the root bridge). The login is no longer put into the address (it would end up in the browser's history): Monitor ↗ copies the password, the browser asks for the login - type `dnscrypt`, paste the password, and the browser can save it. If the page shows only *Unauthorized* (the login dialog closes when you switch apps), reload it
* **The WebUI and Help load nothing from the internet** - the Google web font is gone (it sent a request to Google on every open); the text uses the phone's own monospace font
* **Help reads better on the phone** - table rows are stacked (the name on top, its text under it at full width, no more sideways scrolling), every example command sits in a box with its own **COPY** button (only that one command is copied, never its comment), and an arrow at the bottom right jumps back to the top
* Help: header buttons, Monitoring page, command line
* dnscrypt-proxy itself and the module's scripts are unchanged

Tested on Poco F6 Pro, Xiaomi.eu ROM (HyperOS 3, Android 16), kernel [GKI_Kernel_SukiSU](https://github.com/nikakvo/GKI_Kernel_SukiSU): every link opens outside the WebUI and Back returns to it, the monitoring login through Chrome (first time and saved), no request to Google when the WebUI opens.

---
## 2.1.20-r4

No more Quad9 and Mullvad - and only resolvers without logs are offered.

* **Quad9 is out.** Quad9 stops answering in some countries (France from 24 November 2026, after a court order) and dnscrypt-proxy itself dropped it from its defaults. The bootstrap resolvers are now **Cloudflare `1.1.1.1` / `1.0.0.1`, then Google `8.8.8.8`** - only used to look up a server's own name, never for your queries. They are also the only addresses root may send plain DNS to (the firewall exemption follows them); the old Quad9 / DNS.SB rules are removed by the update
  * while WG Shield 2.7 or older is installed, Quad9 stays reachable for it (it looks up host-name servers there); with WG Shield 2.8 that goes away by itself
* **New default resolvers: Cloudflare, AdGuard DNS (unfiltered), NextDNS** - three companies, none of them filter, all declare no logs. **Mullvad's public DNS closed on 2 November 2026**: an update replaces the old default (Cloudflare, Quad9, Mullvad), and removes Mullvad from a selection you made yourself (the installer says so). Your own choice of other resolvers stays
* **Only resolvers that declare no logs are offered** in Tools → Resolvers - in the list, in the search and when applying. Google and Cisco are gone from the list; Digitale Gesellschaft (Swiss non-profit) and Wikimedia DNS are new in it. A logging resolver you picked before stays visible with the LOGS badge until you untick it
* **A text field no longer hides under the keyboard** - tapping the resolver search (or a My Rules field) near the bottom of the page left it under the on-screen keyboard; the page now scrolls it into view
* The resolver lists (`public-resolvers.md`, `relays.md`) are the current signed ones
* Help: resolvers, bootstrap
* dnscrypt-proxy itself is unchanged (2.1.20)

Tested on Poco F6 Pro, Xiaomi.eu ROM (HyperOS 3, Android 16), kernel [GKI_Kernel_SukiSU](https://github.com/nikakvo/GKI_Kernel_SukiSU), with WG Shield, ipset, VPN Hotspot and LAN Cloak: the new firewall exemptions and the Quad9 rules gone, Quad9 kept for WG Shield 2.7 and removed with 2.8, a WG Shield tunnel with a host-name server, your own resolver selection kept, the no-log list and search, the search field above the keyboard, hotspot devices through DNSCrypt, DNS leak test.

---
## 2.1.20-r3

The monitoring page gets a login, and a set of robustness fixes.

* **The monitoring page has a login.** dnscrypt-proxy's own page at `127.0.0.1:5555` (header button **Monitor ↗**) shows the last queried names and the top domains - and every app on the phone can reach `127.0.0.1`. The installer now gives it user `dnscrypt` and a random password, kept across updates (a login you set yourself is never replaced)
  * **Monitor ↗ logs in by itself**; typed into another browser, the page asks for the login
  * **System → Monitoring page** shows it: **Show**, **Copy password**, **New password** (tap twice; restarts dnscrypt-proxy for a few seconds). Command line: `monitor-login`, `monitor-password-new`
  * the copy of the config on the sdcard shows `password = "set by the module - see the WebUI"` instead of the password (apps with file access can read the sdcard); editing that copy keeps the password, writing your own there sets it
  * the WebUI itself reads the statistics as root and needs no password
* **A config edited on the sdcard is checked before it is used.** A typo in `/sdcard/dnscrypt-proxy/dnscrypt-proxy.toml` used to stop dnscrypt-proxy, and the failsafe then sent DNS out unencrypted. Now the edited file is checked first; with an error it is not used, the current config stays and the Log shows the error once
* **No second dnscrypt-proxy after a failed start** - a daemon that did not open its port within 60 seconds kept running while the next attempt started another one; it is stopped now
* **Block during a blocklist update is kept** - a name blocked while an update ran could be missing from the new list until the next rebuild
* **Blocklist rules that would block everything are refused** - a downloaded line like `*`, `*.` or `a[b` is dropped (a pattern needs at least two letters or digits and closed brackets)
* **Blocklist downloads over https never follow a redirect to plain http**
* **The IPv6 killswitch checks all three ip6tables policies** (INPUT, OUTPUT, FORWARD), not only OUTPUT
* **The Wi-Fi login page window and the carrier IPv6 check use the time since boot**, so a clock change right after connecting cannot close or stretch them
* **Log lines written before the clock is set** say `boot +Ns` instead of a 1970 date
* **The manager no longer shows "Failsafe - DNS unprotected"** for a freshly installed module before its first start (the shipped `module.prop` carried that status)
* Help: *Monitoring page* (section 9), the QUIC block and a VPN server on UDP port 443 (it needs Block QUIC off), the sdcard copy, the new commands
* dnscrypt-proxy itself is unchanged (2.1.20)

Tested on Poco F6 Pro, Xiaomi.eu ROM (HyperOS 3, Android 16), kernel [GKI_Kernel_SukiSU](https://github.com/nikakvo/GKI_Kernel_SukiSU), with WG Shield, ipset, VPN Hotspot and LAN Cloak: monitoring page refused without the login, Monitor ↗ opening it logged in, Show / Copy / New password, the masked sdcard copy, a broken sdcard config kept out and the fixed one taken with the password kept, blocking during a blocklist update, the QUIC rule and the boot-time log lines after a reboot.

---

## 2.1.20-r2

LAN Cloak joins the networking set.

* **LAN Cloak row** in System: shows whether [LAN Cloak Arm64](https://github.com/nikakvo/lan-cloak-arm64) is installed and what it does right now (cloaked, off, error, disabled). LAN Cloak hides the phone on the Wi-Fi network and never touches DNS; this module only reads its status - DNS handling is unchanged
* Help → *VPN & companion modules* and the README describe the five modules
* **WebUI opens quickly every time** - after closing and quickly reopening it, the page could wait several seconds before showing anything (and then worked in a slower mode that froze the page during every refresh). The root manager sometimes drops the page's very first command; the page now asks again after a moment instead of waiting for the lost answer
* **More blocklist add-ons** - device trackers for Apple, Amazon, Windows / Office, Huawei, OPPO / Realme and Vivo (useful for devices on your hotspot) and HaGeZi Badware hosters
* **Overlap shown in the source list** - the description of an add-on now says when a bigger list already contains it: Fake & scam is part of HaGeZi Normal and higher and both Threat Intel lists, Pop-up ads and the device trackers are part of HaGeZi Pro and higher. Help → Blocklists has a recommended combination
* Source descriptions in the blocklist sources list wrap onto the next line instead of being cut off
* The update removes selected sources that no longer exist (an old "module-extra" entry stayed in the settings of some installs)
* dnscrypt-proxy itself is unchanged (2.1.20)

---

## 2.1.20-r1

Hotel and airport Wi-Fi login pages now work without pausing protection, and a gap in the bootstrap exemption is closed.

* **Wi-Fi login pages (captive portals) work by themselves.** Until you log in on a hotel, airport or train Wi-Fi, nothing reaches the internet - so the encrypted resolvers cannot answer, and Android could not even find the login page (its network check and the login page resolve names through this module too). Now, while Android has not checked a new Wi-Fi yet, or has found a login page on it:
  * Android's network check and the login page (Android's login app) use **the network's own DNS server**. The *Sign in to Wi-Fi network* notification appears and the login page loads
  * every other app gets **no answer** from that DNS server, so the network never sees which sites your apps look up. Nothing works there before the login anyway
  * as soon as Android sees the internet working after the login, all DNS goes through the proxy again (within seconds)
  * a Wi-Fi that Android does not validate and that has no login page (a printer, a car, a network that blocks Android's check) goes back to normal after 90 seconds
  * works the same with or without WG Shield. A new **Wi-Fi login page** row in System → Firewall shows which network is open; the Log has a line when one opens or closes
  * **Pause** is still there for a login page that has to be opened in a browser
* **Fixed: app DNS could go around the proxy when the network's DNS server was Quad9.** The exemption that lets dnscrypt-proxy reach its bootstrap resolvers (9.9.9.9, 149.112.112.112, 45.11.45.11) matched every query sent by root - and on Android every app's DNS query is sent by the system's resolver, which runs as root. On a network that hands out one of those addresses as its DNS server (some routers use Quad9), app queries skipped the proxy and its blocklists. The exemption now only covers connections that are not tied to a network: dnscrypt-proxy itself and WG Shield's look-up of a server name
* Help → *Wi-Fi login pages & pause* rewritten; texts use plain hyphens throughout
* dnscrypt-proxy itself is unchanged (2.1.20)

---

## 2.1.20

**dnscrypt-proxy updated to the official [2.1.20](https://github.com/DNSCrypt/dnscrypt-proxy/releases/tag/2.1.20) release:**

* Fewer needless re-probes on network changes: only real (global) address changes count
* PQDNSCrypt over TCP: padding fixed
* HTTP/3 responses are capped at 4 KB
* `dnscrypt-proxy.toml` refreshed from upstream: the new `doh_check_cert_hashes_on_connect` option is included, commented out (off, the upstream default), and comments match upstream again. Your settings and lists carry over as they are
* **My Rules:** lines in `custom-blocked-names.txt` that are not a valid rule (two words, bad characters, `regex:` lines) were always skipped silently. They are now shown in red with an **IGNORED** badge in My Rules and named in the log, so you can fix them in `/sdcard/dnscrypt-proxy/custom-blocked-names.txt`

---

## 2.1.19

**dnscrypt-proxy updated to the official [2.1.19](https://github.com/DNSCrypt/dnscrypt-proxy/releases/tag/2.1.19) release** (the module had an upstream `main` build until now):

* **PQDNSCrypt (post-quantum DNSCrypt):** resumed queries now get normal UDP padding, which hides their size better. Oversized tickets are rejected, and oversized queries fall back to TCP
* Network changes (Wi-Fi to mobile data and back) are detected more reliably, so the PQDNSCrypt keys rotate whenever the connection changes
* Domain rules in the blocklist, your custom list and the allow list now always match at a dot: `example.com` covers `example.com` and `ads.example.com`, never `badexample.com`. IP allow/block rules now handle IPv4-mapped IPv6 addresses correctly
* The **Monitor** dashboard (`127.0.0.1:5555`) shows the running version. Other websites open in your browser can no longer read its data. The WebUI reads it directly, so nothing changes there
* `dnscrypt-proxy.toml` is unchanged: 2.1.19 adds no new settings, so your settings and lists carry over as they are

* **Note:** some ROMs (seen on HyperOS) show "VoLTE service not available" after every reboot, in every IP mode. If the VoLTE icon appears a moment later, it is a false alarm and VoLTE works

---

## 2.1.18-r23

Small update for the networking set.

* **System → VPN** finds WG Shield 1.0-r4, which keeps its status file in its own folder now (`/data/adb/wg-shield/state/`); older WG Shield versions still work
* **Fixed:** switching the IP mode to IPv4 only from the WebUI could, for a few seconds, leave the carrier's VoLTE network without its IPv6 exception - the WebUI and the watchdog rebuilt it at the same moment. They now take turns
* **Fixed: System → Network said "no interface up (airplane mode?)" on mobile data.** Mobile data interfaces (`rmnet_*`) report their state as "unknown", never "up", so only Wi-Fi counted. It now asks Android for its default network, and shows which one (*connected (rmnet_data3)*)
* Nothing changed in how DNS is handled

---

## 2.1.18-r22

VoLTE keeps working in IPv4 only, rules can be typed straight into My Rules, and every file of the module now lives in one folder.

* **Fixed: no VoLTE and no mobile data during calls in IPv4 only.** Most carriers run VoLTE and Wi-Fi calling (IMS) on a separate mobile network that is IPv6 only. IPv4 only switched IPv6 off in the kernel, which took that network down: calls fell back to 2G and mobile data stopped for the whole call. Now IPv6 stays on in the kernel and the firewall (ip6tables DROP) blocks it everywhere except:
  * the carrier's service networks - IMS, MMS, emergency calls - found through Android whatever the interface is called, and followed when Android moves them to another one. Apps cannot use these networks, so nothing leaks
  * IPv6 Neighbor Discovery, which those networks need to get their address (it never leaves the local link and carries no app data)
  * a new **Carrier IPv6 (VoLTE)** row in System → Firewall shows which interface is open. *Per-interface IPv6 off* leaves these interfaces alone too
* **Note:** some ROMs (seen on HyperOS) show *"VoLTE service not available"* after every reboot, in every IP mode, because they check before IMS has registered. If the VoLTE icon appears a moment later, it is a false alarm - see Help → IP mode
* **My Rules: add without opening files.** A field above *Allowed* and one above *Blocked by you* - type a domain and tap Allow or Block (or press Enter). A pasted link works (`https://hf.co/models` adds `hf.co`), and several domains can be added at once, separated by spaces or commas. ✕ still removes a rule
* **One folder for everything.** The module used to spread its files over `/data/adb` (`dnscrypt-proxy/`, `dnscrypt-proxy-state/`, `dnscrypt-proxy-android.conf`, `dnscrypt-proxy.log`, `dnscrypt-action.log`, `dnscrypt-prev-private-dns`). Now there is only `/data/adb/dnscrypt-proxy/`:
  * `dnscrypt-proxy.toml` and `settings.conf` at the top
  * `lists/` (your custom, allow and IP lists, the built blocklist, the download cache), `resolvers/`, `logs/`, `state/`, `backup/`
  * the update moves everything by itself at the first boot, and keeps anything you change between flashing and rebooting. Settings, lists, resolvers and the log carry over
  * an old `dnscrypt-proxy.toml` copied back from the sdcard is pointed at the new folders automatically
  * the sdcard mirror `/storage/emulated/0/dnscrypt-proxy/` is unchanged
* **Companion modules:** ipset-arm64 reads `dnscrypt-proxy.toml`, which stays where it was. WG Shield 1.0-r2 reads the new places; with WG Shield 1.0-r1 only its DNSCrypt row shows *unknown*
* System → VPN says *IPv6 is off on this phone (IP mode)* in IPv4 only, whatever a WG Shield tunnel reports
* Command-line examples in Help and README now use the full form `su -c '/system/bin/sh …/ctl.sh …'`

---
## 2.1.18-r21

**dnscrypt-proxy binary updated** to the latest upstream build (reports 2.1.19, commit [`7019609`](https://github.com/DNSCrypt/dnscrypt-proxy/commit/701960906026982144ad89ccdd665b61da29464d)):
- TCP queries no longer get padded past 256 bytes, which made resolvers running dnsdist drop them.
- DNS-over-HTTP/3 now caps response headers at 4 KB, like HTTP/2 already did.
- Blocked and allowed names lists accept regular expressions: ``regex: `^ads[0-9]+\.` ``. Existing patterns work as before. Note: an invalid regex in your custom list stops dnscrypt-proxy from starting, so test new regex rules carefully.
- Updated dependencies.

**Module**
- New card banner in the root manager (SukiSU-Ultra and other managers that support module banners).

## 2.1.18-r20

Knows WG Shield Arm64 - the kernel WireGuard module of the same set.

* **System → VPN** - a new row shows which tunnel this proxy's encrypted queries leave through: *Through WG Shield · tunnel (IPv4 + IPv6)*, *WG Shield down*, *an Android VPN (app) is connected*, or *none*. WG Shield runs without Android's VPN, so it is read from WG Shield's status file. The IPv6 part says why a tunnel carries IPv4 only: the IP mode switched IPv6 off, or the tunnel has no IPv6
* **IP mode note** - with WG Shield's tunnel carrying only IPv4, the old warning *"IPv6 goes around the VPN"* was wrong: WG Shield blocks IPv6 around such a tunnel. It is now a blue note (nothing leaks, IPv6 is not used; a tunnel with IPv6 carries both). The warning stays for VPN apps that carry only IPv4
* Help → VPN & companion modules: WG Shield
* Nothing changed in how DNS is handled

---
## 2.1.18-r19

Faster rule removal, a searchable query list, and an installer fix.

* **Unblock is fast now.** Removing a domain from your custom list used to rebuild the whole blocklist - sort and prune every downloaded source - for one line, which took seconds on a phone with nothing on screen to show it was working. Now only that line is taken out of the live list and dnscrypt-proxy reloads:
  * if a downloaded list blocks the name too, nothing changes and the WebUI says which list still blocks it
  * if a blocked parent already covers it, it only leaves your custom list
  * subdomains that the sources block and that were dropped as redundant under your rule come back, so nothing a list blocks gets unblocked by accident. The result is the same, line for line, as a full rebuild
* **Recent Queries: filter and search.** *All · Blocked · Allowed* and a text filter, kept across refreshes. Handy for seeing what an app still reaches: open it, then look at *Allowed*
* **Block the parent domain.** Tapping a domain like `ads.tracker.example.com` now also offers *Block tracker.example.com and all its subdomains*. It never offers a bare suffix such as `co.uk`
* **Fixed: DNS went out unencrypted between an update and the reboot.** The r15 fix got lost in a later release: the installer stopped the running dnscrypt-proxy again. It is left running once more and keeps DNS encrypted until you reboot
* **One config backup instead of a pile.** Every update used to add a dated `dnscrypt-proxy.toml-DD.MM.YYYY-HH_MM.bak`. Now there is a single `dnscrypt-proxy.toml.before-update`, replaced by each update, and the old dated copies are removed

---
## 2.1.18-r18

Upstream binary update, no module changes.

dnscrypt-proxy binary updated to the upstream CI build of commit [139e66d](https://github.com/DNSCrypt/dnscrypt-proxy/commit/139e66de37eb3056e43c17523a6fe3f5789db38a) ("Update deps")
DNS library updated (codeberg.org/miekg/dns v0.6.117); the legacy github.com/miekg/dns v1 is no longer included
QUIC / HTTP/3 library updated (quic-go v0.63.0)

---

## 2.1.18-r17

Friendlier to VPN apps, and two IPv6 fixes.

* **No more firewall lock while checking.** Android's firewall has one global lock. VPN apps such as WireGuard (`wg-quick`) run their firewall commands without waiting for it and fail outright if anyone holds it at that moment - *"wg-quick returned 4"* or *"124"*, a tunnel that will not start or stop. The watchdog and the WebUI checked the rules with commands that take the lock: measured, **282 times in 30 seconds** with the WebUI open. They now read the tables with `iptables-save`, which never takes the lock: **0**. Only real changes (repairs, switches) still take it, briefly
* The two one-time kernel probes (xt_owner, IPv6 NAT) are remembered for the boot - the WebUI status no longer repeats them on every refresh
* **Dual stack on mobile data.** IPv4-only mode switches off IPv6 router advertisements for new interfaces, and the mobile data interfaces created meanwhile kept that after switching to Dual or IPv6 compatible - no IPv6 on mobile data until a reboot (Wi-Fi was re-armed by Android). Switching back now restores them
* **System → IP mode:** the network row now describes the network in use (e.g. `rmnet_data1`: *IPv4 + IPv6*, tag *v4 + v6*) instead of every interface - the hotspot and the VPN no longer count - and its tag no longer reads *dual*, which looked like the Dual stack mode
* **New warning:** in Dual stack with a VPN that carries only IPv4 (for example a WireGuard config with only an IPv4 address), apps' IPv6 goes around the VPN and sites see your real IPv6 address. The System tab now says so and suggests IPv6 compatible, or IPv6 in the VPN config

## 2.1.18-r16

A small fix release, found while building a companion module (VPN for hotspot clients).

* **Fixed: the hotspot rule could be hooked in twice.** Android's firewall tool (`iptables`) has a global lock; while netd or another module held it, the module's "is the rule already there?" check failed and was read as *missing*, so the jump to `DNSC_HS_FWD` was added a second time (seen on the phone in both IPv4 and IPv6). Harmless for filtering, but wrong. Now:
  * every `iptables` / `ip6tables` call waits for the lock (`-w`, the form this device supports is detected once per boot) instead of failing at once
  * the hotspot jump is counted from one listing; a duplicate left by r15 is removed on the next watchdog tick and logged as `hotspot: removed N duplicate … jump(s)`
  * the uninstaller waits for the lock too, so it can no longer stop half-way and leave rules behind
* **Fixed: the module could not be installed or updated while a hotspot was running.** The installer counted any running `dnsmasq` as a conflicting DNS app - including Android's own tethering DNS forwarder, which netd starts with every hotspot and which the hotspot protection relies on. Android's `dnsmasq` is now recognised and ignored; a `dnsmasq` from another module or app is still reported
* The installer banner showed a hard-coded old version number; it now reads the version from the module being installed

## 2.1.18-r15

### New: hotspot client protection

Devices on your Wi-Fi hotspot, USB or Bluetooth tethering can now get the same encrypted, filtered DNS as the phone. Two switches in **System → Hotspot**, both off by default:

* **Protect hotspot clients** - every DNS query a client sends, to any server (8.8.8.8, 1.1.1.1, a router preset…), is answered by the phone and goes through dnscrypt-proxy and your blocklists. The client does not notice: the answer comes back from the address it asked. IPv6 DNS from clients is refused so they use IPv4
* **Block DoT for hotspot clients** - blocks DNS-over-TLS (port 853). A phone with Private DNS on *Automatic* falls back to normal DNS and so to you; one with a Private DNS *hostname* set has no DNS until its owner switches it to Automatic or Off - which is why it is a separate switch

Clients that use the phone as their DNS server (the default everywhere) were already covered before this release: Android's tethering DNS forwarder sends their queries on from the phone itself, through the same redirect. The new switch closes the gap for clients with their own server.

* **Connected devices.** While a hotspot runs, the Dashboard shows a Hotspot card with the number of connected devices and each one's IP and MAC. The count comes from the Wi-Fi driver, so it matches Android's own "N devices connected" and drops the moment a device leaves; for USB and Bluetooth tethering it is an estimate from recent traffic
* Follows the tethering Android actually runs - the interface is taken from Android's own tethering rules, so it works with any interface name, on mobile data and with the phone itself on Wi-Fi. The rules go on within seconds of a hotspot starting and come off when it stops; the watchdog puts back anything Android removes
* Pause, failsafe and a stopped daemon affect clients exactly as they affect the phone. The rules live in their own chains (`DNSC_HS_PRE`, `DNSC_HS_FWD`), are removed completely when both switches are off, and on uninstall
* Status in **System → Hotspot** and **Firewall**: *protected*, *waiting* (on, no hotspot running), *dot only* (only the DoT block is on - clients with their own server still go around), *repairing*, *paused*
* New settings `HOTSPOT_DNS`, `HOTSPOT_DOT` (added to an existing settings file with `0`); new command `ctl.sh hotspot`
* Help: new section **12 · System - hotspot**, including what no DNS filter can see (a browser's own DNS-over-HTTPS)

### Fixed

* **DNS went out unencrypted between flashing an update and the reboot.** The installer stopped the running dnscrypt-proxy; its watchdog then tried to start it again from the old module folder, which the root manager had already replaced, and the failsafe opened DNS until the reboot. The running daemon is now left alone and keeps DNS encrypted until you reboot

## 2.1.18-r14

* **Fixed: IPv6 was not used after leaving IPv4-only mode.** Switching to IPv6 compatible or Dual stack gave the phone its IPv6 addresses back within seconds, but Android kept seeing the network as IPv4-only until Wi-Fi or mobile data reconnected, so sites reported "IPv6 not detected". The module now checks this after the switch and, only if Android missed it, reconnects the network in use for a moment by itself - also under a VPN. Each decision is logged as "IPv6 refresh: …"
* New command `ctl.sh net-refresh-v6` for the same check by hand

## 2.1.18-r13

A bug-fix release. Every fix was reproduced first - on the phone or in a test harness that runs the module under both Android's own shell (mksh + toybox) and KernelSU's busybox - and verified after. Nothing to configure: settings, lists and resolvers carry over.

### dnscrypt-proxy

* Binary built from the current upstream `main` branch - it reports **2.1.19**, which is not yet a tagged release. The configuration format is unchanged
* 2.1.19 matches suffix rules only at label boundaries; the WebUI's **Check** already worked that way, so both now agree

### Fixed

* **Blocklist sources showed no rule count and no date.** Android's shell (mksh) treats `|` inside `${var%…}` as "or", so the `date|count` of every cached source came out empty. The WebUI now shows "N rules · date" for each source again
* **Reloads never reached dnscrypt-proxy from the watchdog.** KernelSU runs module scripts with its busybox, whose `pkill -x` compares against the daemon's full path and matched nothing - every list reload from the sdcard or a custom-list rebuild turned into a restart. Processes are now found by name in `/proc`, which works with every toolset and skips zombies. The installer had the same problem and could not stop the running daemon on an update
* **The WebUI stayed blank while DNS was down.** The Google font was loaded with an `@import` that held back the page's script until the request finished - with no DNS, until it timed out. The font now loads in the background; the page works instantly with or without it
* **The watchdog could hang forever without busybox.** Android's own `nc` only uses `-w` for connecting, so a UDP health check never returned. The right option is now picked per tool, with `timeout` as a second guard
* **Firewall repair put rules in the wrong order.** When Android removed only part of the redirect, the missing rule went back above the bootstrap exemptions, which then never matched. Exemptions are now re-seated on top whenever the redirect is repaired
* **Pause left a partial redirect in place.** While paused, any leftover rule is now removed, not only a complete set
* **A restart could be reported as done before the daemon was back.** A finished DNS-over-TCP connection on port 5354 counted as "listening"; only real listeners count now
* **An update could look finished right after it started**, and the WebUI stopped following it. The start is now marked until the update has taken over. Stopping an update now really stops it, including its downloads, and releases its lock
* **A failed custom-list rebuild was reported as applied.** Removing the last custom rule with no source selected is now possible (the result is an empty list), and a list from before r13 no longer trips the "list would shrink" guard
* **Updating the module erased `allowed-ips.txt` and `blocked-ips.txt`.** Both are now kept like the other lists
* **Uninstall could switch Android Private DNS on** for someone who had it off. The original setting is now recorded at the first install, whatever it was, and restored exactly
* A `dnscrypt-proxy.toml` from the sdcard with the other IP mode's listener (for example `[::1]` in IPv4 mode) no longer keeps the daemon from starting
* Error text from a process that exited mid-check could end up in the WebUI's data
* The watchdog's health-check count missed queries sent while the daemon was starting, which inflated Total slightly

### Faster

* **Restart, IP mode switch and new resolvers**: back in ~1–3 s instead of up to 15 - the WebUI now wakes the watchdog instead of waiting for its next 10-second tick
* **"Starting…" after a restart** now lasts about as long as dnscrypt-proxy actually needs (2–3 s) instead of ~10 s more
* **Check a domain** answers in well under a second instead of 3–6 s

### WebUI

* New **Starting…** banner while dnscrypt-proxy is fetching its resolvers' certificates, instead of a false "Nothing resolves"
* **One action at a time**: while a command runs, other buttons are dimmed and ignored - including taps made while the screen was busy, which Android used to deliver all at once afterwards (switching IP mode several times in a row, each one restarting the daemon)
* **Android Private DNS**: when it is on (it goes around the module), System shows a **Turn off** button. Also `ctl.sh private-dns-off`
* "Last Snapshot" is shown in the phone's time instead of UTC
* The banner no longer shows "0 total · 0 blocked" while dnscrypt-proxy's statistics are not available yet
* Every action reports a failure or timeout instead of leaving the page half-updated
* Help updated

## 2.1.18-r12

The biggest release so far: a new WebUI, blocklist sources, IPv6 support, domain tools, resolver choice and a rebuilt core. Settings, custom lists and cached data carry over from earlier versions automatically.

### Resolvers

* Updated `public-resolvers.md` and `relays.md` to the current signed lists (521 → 776 resolvers). Several stamps had changed since the shipped copy, including Quad9's, which now declares DNSSEC
* Default resolvers are now Cloudflare, Quad9 and **Mullvad (non-filtering)**. The previous default, `mullvad-base-doh`, filters ads and trackers by itself - redundant next to the blocklists. Anyone still on the old default is moved over; a selection you made yourself is kept, with refreshed stamps
* Checked against dnscrypt-proxy 2.1.19 (not yet released): its configuration is unchanged, so the module will take the new binary without changes

### WebUI

* Rebuilt on the root manager's own `ksu.exec` bridge. The busybox HTTP server on `127.0.0.1:5556` is gone - it had no authentication, and any app on the phone could reach it
* Four tabs: **Dashboard**, **Tools**, **System**, **Log**
* A status banner that says what is actually going on: Protected, Nothing resolves, Not responding, Paused, Failsafe
* **System** shows every process with its PID and uptime, both health checks, every firewall rule and kernel feature, each as a live check
* Actions: Restart daemon, Reload lists, Reapply rules, Run checks
* Settings are switches that apply immediately - no more editing a file and rebooting
* **Log** viewer with level and source filters
* Tapping any domain on the dashboard offers Allow, Block and Check
* Every button shows it was pressed, pulses while its command runs, and ignores repeated taps; a thin bar under the header shows the phone is working
* The watchdog's own health-check queries are subtracted from the statistics and hidden from the lists
* "?" became **Help**, rewritten to explain every section and function

### Blocklists

* Choose any combination of sources: OISD (Small, Big, NSFW Small, NSFW), HaGeZi (Light to Ultimate, Threat Intelligence), add-ons (pop-up ads, scams, gambling, NSFW, Xiaomi / Samsung / TikTok trackers, URL shorteners) and your own URLs in plain, hosts or AdBlock format
* Lists are merged, deduplicated, and subdomains already covered by a blocked parent are removed; `custom-blocked-names.txt` is always added on top
* Every source is cached. A failed download falls back to its last good copy instead of silently dropping out of the list; each source shows updated / cached / failed
* Automatic update: off, daily or weekly, with the next run shown
* Editing the custom list rebuilds the blocklist from the cache within a minute - no download, and deleted lines are really removed
* Custom rules are kept exactly as written. The old `*.` prefixing broke `=exact` rules and turned `ads.*` into a match on everything containing "ads."
* The blocklist count no longer includes comment lines, and the error-page check on downloads now works with Android's grep

### Tools

* **Check a domain**: verdict, the exact rule that matches (including a blocking parent), which list it came from, and the live answer from dnscrypt-proxy
* **My rules**: allow and block lists with one-tap removal, applied immediately
* **Resolvers**: 16 well-known resolvers plus a search of all 700+, with protocol, logging, filtering and DNSSEC decoded from each signed stamp, a latency test, and a configuration check before applying - with automatic rollback if dnscrypt-proxy does not come up

### IPv4 / IPv6

* New **IP mode**: IPv4 only (default, as before), IPv6 compatible (for IPv6-only / 464XLAT carriers), Dual stack
* In the IPv6 modes, IPv6 DNS is redirected into the proxy as well; the kernel's IPv6 NAT support is detected, and without it the modes run "limited" with IPv6 DNS dropped rather than leaked
* Switching is immediate, without a reboot
* Replaces `IPV6_KILL` and the self-lifting `IPV6_AUTO_LIFT` heuristic; old settings are migrated

### Pause protection

* Pause for 5, 15 or 60 minutes for Wi-Fi login pages, with a countdown and Resume. Ends by itself, and after any reboot

### Reliability

* **Health checks**: a local liveness query every 30 s restarts a daemon that holds its port but stopped answering (at most 5 times in 15 minutes); a real lookup every 60 s tells "working" from "no upstream"
* **Reloads are confirmed**: after a SIGHUP the module waits for dnscrypt-proxy to acknowledge it, and restarts it if it does not
* The failsafe no longer fires on an intentional restart, which opened a few seconds of plaintext DNS on every restart
* A daemon that is running but cannot reach upstream stays fail-closed instead of briefly dropping the redirect
* A crash loop (e.g. a broken config) retries once a minute instead of every 10 seconds
* All intervals use time since boot. A wrong clock at boot showed a 20,718-day uptime and could postpone the failsafe indefinitely
* The sdcard mirror now works: `mtime_of` and `seed_sdcard` were called but never defined, so edits made on the sdcard were never copied in
* Health-check probes only trust a netcat that supports UDP and has answered before, so a limited busybox can never trigger a false "hung"
* Blocklist rebuilds are locked against each other and refuse a result that would halve the list when the sources have not changed

### Under the hood

* New structure: `sh/common.sh`, `sh/rules.sh`, `sh/blocklist.sh`, `sh/tools.sh`, `sh/resolvers.sh`, and `ctl.sh` - a command-line interface for everything the WebUI does
* The watchdog no longer fetches metrics or polls the screen state; the WebUI reads them only while it is open
* The settings file is parsed instead of executed: only known keys with plain values are accepted
* Updates keep your allow list and chosen resolvers (both used to be reset by every flash)
* Consistent log format with levels

### Upgrade notes

* Flash over the previous version and reboot. The first blocklist update downloads your sources into the new cache; until then the previous list stays in use
* The WebUI needs SukiSU / KernelSU, or MMRL / KSU WebUI Standalone on Magisk. The module itself works without it
* Private DNS, IPv6 and firewall handling are unchanged in the default IPv4 mode

---

## 2.1.18-r11.6

Fixes the long-standing problem where a reboot or flashing another module left the device with no DNS until this module was reflashed.

### Startup

* Pinned the three configured resolvers as `[static]` stamps and disabled the remote source lists, so the daemon starts with no source download, no bootstrap DNS and no network at all
* Set `netprobe_timeout = 0`, which was costing a guaranteed 60-second stall on every boot because the probe was aimed at a port-53 address this module redirects into dnscrypt-proxy itself
* Moved the config, resolver cache and blocklist from `/storage/emulated/0` to `/data/adb/dnscrypt-proxy`, ending the race with the FUSE storage stack that left the redirect installed with no daemon behind it
* Added a sdcard mirror at `/storage/emulated/0/dnscrypt-proxy` that syncs editable files inward on change, restarting the daemon for a config edit and reloading it for a list edit
* Killed any leftover dnscrypt-proxy at startup, so a module update no longer leaves the previous binary holding `:5354`
* Cut the failsafe grace period from 180 to 90 seconds
* Added a config check at flash time, so a broken toml is reported during install instead of black-holing DNS until the failsafe fires

### DNS rules

* Removed the boot-time port-53 DROP rule, which could never match because nat OUTPUT rewrites the port before filter OUTPUT sees the packet
* Added a real leak guard scoped to non-loopback output, catching port-53 traffic that escaped the redirect
* Exempted only root-owned traffic to the three bootstrap resolvers rather than all of uid 0, so the module's own `curl` still resolves through the proxy
* Switched rule installation from `-A` to `-I OUTPUT 1` so the redirect sits above netd's rules
* Re-verified the rules every tick against a sentinel from nat, filter and ip6tables, instead of only inside a branch that required the daemon to already be listening
* Extended the QUIC block to IPv6, which was previously unblocked the moment the IPv6 killswitch lifted
* Extracted all iptables rules into `rules.sh`, shared by `post-fs-data.sh`, `service.sh` and `uninstall.sh`

### IPv6

* The killswitch no longer lifts itself on a heuristic; auto-lift is opt-in via `IPV6_AUTO_LIFT` and off by default
* Made enforcement idempotent, so it no longer rewrites sysctls, calls `resetprop` and rebuilds loopback rules every 60 seconds when nothing has changed
* Left per-interface `disable_ipv6` alone by default, since forcing it is an endless tug-of-war with the modem's rmnet contexts and the ip6tables DROP policy already guarantees what it was meant to; `IPV6_PER_IFACE_ENFORCE` restores the old behaviour

### Health check

* Replaced the `-resolve` check, which ran a second dnscrypt-proxy against the same cache files and could corrupt the `public-resolvers.md` / `.minisig` pair into a state only a reflash could clear
* The probe now sends a raw DNS query straight to `127.0.0.1:5354`, needing no resolver tool and no NAT redirect
* The monitoring-API liveness check no longer overrules a failed DNS probe; it is used only on a device with no way to ask a DNS question

### Blocklist

* A changed `custom-blocked-names.txt` is merged into the live blocklist within a minute, deletions included, instead of waiting for a full re-download

### Logging and cost

* Fixed rotation writing to an unlinked inode, which left the new log empty and never reclaimed the space
* Moved rotation onto a timer, since it previously only ran when starting the daemon and a healthy device never reached that branch
* Raised the budget to 1500 lines, configurable via `LOG_KEEP_LINES`
* Cached the blocklist line count instead of running `grep -cv` over a 7.6 MB file every 10 seconds
* Dropped `dumpsys power` polling from every tick to once a minute

### Uninstall and install

* `private_dns_mode` is restored to its pre-install value instead of always being set to `opportunistic`
* Fixed the `getevent` handler leaking a process after the conflict prompt
* New settings are appended to an existing settings file on upgrade rather than overwriting it
