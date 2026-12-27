<p align="center"><img src="readme-banner.png" alt="DNSCrypt Proxy Arm64"></p>

<p align="center">
  <img src="https://img.shields.io/badge/ARM64-only-green?style=flat-square" />
  <img src="https://img.shields.io/badge/v2.1.22--r2-blue?style=flat-square" />
  <img src="https://img.shields.io/badge/SukiSU%20%2F%20KernelSU%20%2F%20Magisk-compatible-brightgreen?style=flat-square" />
  <img src="https://img.shields.io/badge/WebUI-built%20in-00ff88?style=flat-square" />
</p>

# DNSCrypt-Proxy Android - arm64

Encrypted DNS for the whole device. Every app's DNS goes through [dnscrypt-proxy](https://github.com/DNSCrypt/dnscrypt-proxy), encrypted, to resolvers you choose - with ad and tracker blocking, leak protection from the first second of boot, and a WebUI that shows and controls everything.

<img width="300" alt="dnscrypt-proxy WebUI" src="https://raw.githubusercontent.com/nikakvo/dnscrypt-proxy-android-arm64-only/main/dnscrypt-proxy.jpg" />

---

## Features

- **Encrypted DNS for every app** - a transparent iptables redirect, nothing to configure per app
- **No leak window** - DNS is locked down at boot before the network is up; a leak guard drops anything that escapes
- **Blocklists** - OISD, HaGeZi, add-ons and your own URLs, merged and deduplicated; your custom list is always added on top
- **Tools** - check why a domain is blocked and by which list, allow or block with one tap, or type (or paste a link) straight into your allow and block lists
- **Resolvers** - pick from 700+ public resolvers, see what each one declares (no-log, filtering, DNSSEC), test latency
- **IPv4 / IPv6 modes** - strict IPv4, IPv6-compatible for IPv6-only carriers, or full dual stack - switchable live
- **Hotspot clients** - devices on your hotspot get the same encrypted, filtered DNS, even with their own DNS server set; optional DoT block; connected devices shown live
- **Wi-Fi login pages** - hotel and airport login pages load by themselves: only Android's network check and the login page use the network's own DNS until you are logged in; **Pause** (5 / 15 / 60 minutes) for anything else
- **Self-healing** - a watchdog restarts a hung daemon, restores firewall rules Android removes, and never leaves the phone without internet

---

## How it works

```
App DNS request (port 53)
      ↓
iptables redirect → 127.0.0.1:5354
      ↓
dnscrypt-proxy: allow list → blocklist → cache
      ↓
encrypted (DoH / DNSCrypt) → Cloudflare · AdGuard · NextDNS
```

- Android's Private DNS is switched off at install (it would bypass the module) and restored on uninstall; if it gets switched on again, **System** offers a one-tap **Turn off**
- QUIC (UDP/443) is blocked by default so browsers cannot use their own built-in DoH (a VPN server on UDP port 443 needs it off)
- Resolvers are pinned as signed stamps - the daemon starts with no download and no bootstrap DNS

---

## Requirements

| | |
|---|---|
| CPU | arm64 |
| Root | SukiSU Ultra or KernelSU (WebUI built in) · Magisk (WebUI via MMRL or KSU WebUI Standalone) |
| Android | 9+ |

---

## Installation

1. Flash `dnscrypt-proxy-vX.X.X.zip` in your root manager
2. The installer checks for conflicting DNS modules and apps (AdAway, RethinkDNS, NextDNS, Blokada, …)
   - found → it asks before removing them *(VOL UP = yes · VOL DOWN = abort)* → reboot and flash again
   - none → done in one flash
3. Reboot
4. Open the WebUI - the banner should say **Protected**

---

## WebUI

| Tab | What's there |
|---|---|
| **Dashboard** | Live stats, a **Hotspot** card with connected devices while a hotspot runs, blocklist status, **Update Blocklist** with the source picker, cache, resolvers, top domains, recent queries (filter *Blocked* / *Allowed*, search). Tap any domain → Allow / Block / Check, or block its parent domain |
| **Tools** | **Check a domain** (verdict, matching rule, which list, live answer) · **My rules** (allow / block) · **Resolvers** |
| **System** | **Pause protection** · live status of every process, health check and firewall rule · **IP mode** · **Hotspot** · actions (restart, reload, reapply rules, run checks) · settings |
| **Log** | Module and dnscrypt-proxy log, filterable by level and source |

A full explanation of every section is in the WebUI under **Help**.

---

## Blocklists

Pick any combination under **Sources**:

| Group | Lists |
|---|---|
| OISD | Small · Big · NSFW Small · NSFW |
| HaGeZi | Light · Normal · Pro · Pro++ · Ultimate · Threat Intelligence mini / medium |
| Add-ons | Pop-up ads · Fake & scam · Gambling · NSFW · device trackers (Xiaomi, Samsung, TikTok, Apple, Amazon, Windows / Office, Huawei, OPPO / Realme, Vivo) · Badware hosters · URL shorteners |
| Your own | any `https://` list - plain domains, hosts or AdBlock format |

On **Update** the selected lists are downloaded and verified, merged, deduplicated, subdomains already covered by a blocked parent are dropped, `custom-blocked-names.txt` is added on top, and dnscrypt-proxy reloads with no downtime.

- Each list is cached. If a download fails, its last good copy is used - a list never silently disappears
- **Automatic update**: off / daily / weekly, with the next run shown in the WebUI
- **Custom list**: `/sdcard/dnscrypt-proxy/custom-blocked-names.txt` - edits apply within a minute, deletions included, no download needed. Block and Unblock in the WebUI apply at once

Rule syntax:

```
example.com        example.com and all subdomains (same as *.example.com)
=example.com       example.com only
ads.*              names starting with "ads."
*tracker*          names containing "tracker"
# comment
```

---

## IP modes

| Mode | IPv6 | IPv6 DNS | AAAA | For |
|---|---|---|---|---|
| **IPv4 only** (default) | blocked (carrier VoLTE / MMS excepted) | - | blocked | strongest leak protection |
| **IPv6 compatible** | on | via the proxy | blocked | IPv6-only carriers (464XLAT) |
| **Dual stack** | on | via the proxy | answered | full IPv6 |

Switch in **System → IP Mode**, applied immediately. **IPv4 only** blocks IPv6 in the firewall, not in the kernel: the carrier's own service networks (VoLTE and Wi-Fi calling, MMS, emergency calls) are often IPv6-only, so they are found through Android and left open - calls stay on 4G/5G and mobile data keeps working during calls. Apps cannot use those networks, so nothing leaks. The IPv6 modes need IPv6 NAT in the kernel (`CONFIG_IP6_NF_NAT`); without it they run *limited* - IPv6 DNS is dropped instead of redirected, with no leak.

---

## Hotspot

Devices connected to your phone - Wi-Fi hotspot, USB or Bluetooth tethering - that use the phone as their DNS server are covered automatically. Two switches in **System → Hotspot** (both off by default) go further:

| Switch | What it does |
|---|---|
| **Protect hotspot clients** | Every DNS query from a client, to any server (8.8.8.8, 1.1.1.1, …), goes through dnscrypt-proxy and your blocklists |
| **Block DoT for hotspot clients** | Blocks port 853. Private DNS *Automatic* on a client falls back to you; a Private DNS *hostname* leaves that client without DNS until it is switched off |

While a hotspot runs, the Dashboard shows how many devices are connected, with IP and MAC - the same count Android shows. A browser with its own DNS-over-HTTPS provider set (Brave, Chrome, Firefox) cannot be filtered by any DNS module.

---

## Resolvers

Default: **Cloudflare · AdGuard DNS (unfiltered) · NextDNS** - three companies, none of them filter (the blocklists do that) and all declare no query logs.

Change them in **Tools → Resolvers**. Protocol, logging, filtering and DNSSEC are decoded from each resolver's signed stamp in the official [public-resolvers](https://github.com/DNSCrypt/dnscrypt-resolvers) list. **Only resolvers that declare no logs are offered** - in the list, in the search and when applying. A new selection is checked by dnscrypt-proxy before it is used, and rolled back automatically if the daemon does not come up with it.

**Bootstrap.** When dnscrypt-proxy has to look up a server's own name (a resolver without an address in its stamp, a list download), it sends that one name as plain DNS to Cloudflare `1.1.1.1` / `1.0.0.1`, then Google `8.8.8.8` - never your queries. These three are the only plain DNS root may send directly; apps never can.

---

## Files

| Path | Purpose |
|---|---|
| `/data/adb/dnscrypt-proxy/` | Everything the module keeps, in one folder (below) |
| `/storage/emulated/0/dnscrypt-proxy/` | Editable copy - changes are picked up within a minute |
| `http://127.0.0.1:5555` | dnscrypt-proxy's own monitoring page - with a login (user `dnscrypt`, random password from the installer); the WebUI's **Monitor ↗** copies the password and opens the page in your browser, **System → Monitoring page** shows the user and the password |

```
/data/adb/dnscrypt-proxy/
├── dnscrypt-proxy.toml   the daemon's config
├── settings.conf         module settings (all changeable in the WebUI)
├── lists/                your custom, allow and IP lists, the built blocklist, download cache
├── resolvers/            the public resolver list
├── logs/                 dnscrypt-proxy.log, action.log
├── state/                runtime files, cleared at every boot
└── backup/               the config as it was before the last update
```

Settings, custom list, allow list, IP lists, chosen resolvers and cached blocklists are all kept across module updates.

---

## Command line

Everything the WebUI does is available from a root shell (e.g. Termux):

```sh
su -c '/system/bin/sh /data/adb/modules/dnscrypt-proxy-android/ctl.sh status'
```

| Command | |
|---|---|
| `status` · `probe` | full state · run the health checks now |
| `restart` · `reload` · `reapply-rules` | daemon and firewall actions |
| `check D` | is domain D blocked, by which rule and list |
| `allow D` · `unallow D` · `block D` · `unblock D` | your rules |
| `update start` · `sources-set A,B` | blocklists |
| `resolvers-set A,B` · `resolvers-test A,B` | resolvers |
| `ipmode-set ipv4\|compat\|dual` | IP mode |
| `pause MIN` · `resume` | pause protection |
| `private-dns-off` | switch Android Private DNS off |
| `monitor-login` / `monitor-password-new` | login of the monitoring page / a new random password |
| `hotspot` · `set HOTSPOT_DNS 1` · `set HOTSPOT_DOT 1` | hotspot clients: state and devices · the two switches |
| `log N` | last N log lines |

`ctl.sh help` lists everything.

---

## Verify

On **dnsleaktest.com** → Extended test:

- No entries from your ISP or carrier ✅
- Cloudflare / AdGuard / NextDNS (or your chosen resolvers) ✅
- No IPv6 address in IPv4-only mode ✅ (VoLTE keeps working - its network is not one apps can use)

---

## With a VPN

Works alongside WireGuard and other VPNs. Remove the `DNS =` line from the tunnel config so dnscrypt-proxy stays in charge - its encrypted queries then travel inside the tunnel. With [WG Shield Arm64](https://github.com/nikakvo/wg-shield-arm64) (kernel WireGuard without an app) there is nothing to remove: it ignores that line, and **System → VPN** shows *Through WG Shield* with the tunnel's name.

Encrypted DNS hides *what you look up*; your carrier still sees which IP addresses you connect to. A VPN hides that. For apps that connect to hard-coded IP addresses and never use DNS, see the companion module [ipset-arm64](https://github.com/nikakvo/ipset_arm64). Android's VPN covers only the phone's own apps - to send your **hotspot devices** through the VPN too, see [VPN Hotspot Arm64](https://github.com/nikakvo/vpn-hotspot-arm64).

---

## The networking set

Five modules built to work together - each one works on its own, and each adds a layer for the phone **and everyone on its hotspot**:

| | Module | What it adds |
|---|---|---|
| 🟢 | **DNSCrypt Proxy Arm64** *(this module)* | Encrypted DNS with ad / tracker blocklists - for the phone and for hotspot devices, even those with their own DNS server set |
| 🔵 | [ipset-arm64](https://github.com/nikakvo/ipset_arm64) | IP blocklists (FireHOL, Spamhaus) in the kernel - stops apps and devices that connect to hard-coded IP addresses, which DNS blocking cannot see |
| 🟡 | [VPN Hotspot Arm64](https://github.com/nikakvo/vpn-hotspot-arm64) | Sends hotspot, USB and Bluetooth devices through the phone's VPN, with kill switch - Android's VPN only covers the phone's own apps |
| 🩵 | [WG Shield Arm64](https://github.com/nikakvo/wg-shield-arm64) | Always-on kernel WireGuard for the phone, with kill switch - no app; this module's queries travel inside its tunnel |
| 🩷 | [LAN Cloak Arm64](https://github.com/nikakvo/lan-cloak-arm64) | What the local network sees of the phone: clean DHCP, no announcements |

```
device on your hotspot  /  app on the phone
   │  DNS      → DNSCrypt Proxy   encrypted, filtered
   │  traffic  → ipset            listed networks dropped
   │  hotspot  → VPN Hotspot      into the tunnel (kill switch)
   ▼  tunnel   → WG Shield        kernel WireGuard, always on - or any VPN app
internet
```

- **Order is fixed and checked** by each module: DNSCrypt's hotspot filter → ipset → VPN Hotspot → Android. Nothing reaches the VPN around the two filters
- **With the whole set**, hotspot devices get your filtered DNS (DNSCrypt's own queries travel inside the tunnel), your IP blocklists and your VPN exit - on Wi-Fi and on mobile data
- **WG Shield never sets DNS** - DNS stays with this module; the System tab shows the tunnel its queries use
- **LAN Cloak** hides the phone on the Wi-Fi network itself (DHCP, announcements) and never touches DNS; the System tab shows its state
- **VPN apps stay happy** - none of the modules holds Android's firewall lock while checking, so WireGuard (`wg-quick`) and other VPN apps connect and disconnect without errors
- **On its own** it encrypts and filters DNS for the phone and hotspot devices; their other traffic goes out as Android sends it.

**Tested together** on a Poco F6 Pro (vermeer), Xiaomi.eu ROM (HyperOS 3, Android 16), kernel [GKI_Kernel_SukiSU](https://github.com/nikakvo/GKI_Kernel_SukiSU) (SukiSU Ultra), with WG Shield, WireGuard (kernel backend) and v2rayNG; hotspot devices: a Windows laptop and a stock Android phone. Other devices should work but are not tested - reports welcome.

---

## Uninstall

Remove the module in your root manager and reboot. All firewall rules are removed, IPv6 and Android Private DNS are restored, and the module's files are deleted (the folder on the sdcard after you unlock the phone).

---

## Notes

- Built and tested on a Poco F6 Pro with a [GKI_Kernel_SukiSU](https://github.com/nikakvo/GKI_Kernel_SukiSU) kernel, SukiSU Ultra and [Xiaomi.eu](https://xiaomi.eu/community/)
- Blocklists by [OISD](https://oisd.nl) and [HaGeZi](https://github.com/hagezi/dns-blocklists) · proxy by [DNSCrypt](https://github.com/DNSCrypt/dnscrypt-proxy)

---
  ## License

  The module's scripts and WebUI are [MIT](LICENSE). The bundled binary and the blocklists keep their own licenses - see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
  
---

*Maintained by Tears Burn · [GitHub](https://github.com/nikakvo)*
