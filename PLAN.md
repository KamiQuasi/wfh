# Home Network Segmentation & Administration Plan

Status: draft plan — created 2026-12-03, revised 2026-12-11
Working directory: `/home/ldary/Projects/wfh` (intended to become the network-as-code repo for this effort)
Architecture diagrams: [`architecture/`](./architecture/) (LikeC4 model) and [`docs/architecture.md`](./docs/architecture.md)

Goal: segment home life from work life at home, while building a solid, well-managed
home network — whole-home authentication, guest access, shared storage, secure limited
public exposure, web traffic monitoring/filtering, and everything managed as code.

## Constraints & decisions already made

- **Hardware available:** UniFi UCG Ultra (WAN 2.5 GbE receives ISP static IP; LAN ports are 1 GbE),
  UniFi US-48-500W PoE switch (48× 1 GbE PoE RJ45, 2× 10G SFP+, 2× 1G SFP),
  Archer AXE95 WiFi AP (non-UniFi — to be retired), 4 Intel NUCs (1 spare, 2 Fedora desktops,
  1 NAS/media host running Jellyfin + Immich), 4× Raspberry Pi 5 (8GB, 1TB NVMe + PoE HAT —
  powered via PoE from the US-48, existing k3s cluster via PiClusterChef, k3s v1.32.3,
  Pis currently at `10.10.4.100–.103`), Bazzite PC desktop, kids' school laptops
  (school-managed — this plan treats them as unmanaged devices, see Kids' school laptops section).
- **Add UniFi AP(s) and retire the Archer AXE95.** The Archer AXE95 can't do per-SSID VLAN tagging;
  WiFi segmentation requires proper APs. Once UniFi APs are online, retire the Archer cleanly
  rather than repurposing it as a dumb Guest AP (keeps RF/channel management, client isolation,
  and Guest portal unified in UniFi).
- **External exposure:** VPN + selective public apps (not VPN-only, not broad public presence).
- **Pi cluster:** keep k3s as the services platform.
- **Home Assistant:** yes, as the IoT control plane.
- **Domain:** personal domain exists, DNS on Cloudflare (existing cert-manager issuer in PiClusterChef).
- Existing repo `PiClusterChef` (Ansible) is the starting point for cluster management.

## Target architecture

Everything routes through the **UCG Ultra** (inter-VLAN routing, zone-based firewall, WireGuard
VPN server, port forwarding). The **US-48-500W PoE** handles per-port VLANs and supplies PoE to
the **4× Pi 5 k3s cluster** (via NVMe+PoE HATs), **UniFi AP(s)**, and PoE lights. The **k3s cluster**
is the services platform (SSO, VIPs, DNS, ingress, monitoring). The **spare NUC** runs Home
Assistant OS (IoT control plane + secondary AdGuard Home). The **NAS NUC** stays as storage +
Jellyfin/Immich. The `wfh/` repo is the single source of truth for network-as-code, automation,
and LikeC4 architecture diagrams (`architecture/`).

### VLAN & IP plan

Keep `10.10.x.0/24` blocks. Keep **Mgmt on UniFi Default VLAN 1** (untagged native on switch/AP
trunks) for clean device adoption and factory-reset recovery without Management Network Override
friction. The Pis already live on `10.10.4.x`, so **VLAN 4** is the Servers VLAN — they keep
their IPs (no cluster re-IP):

| VLAN | Name    | Subnet         | Contents                                         |
|------|---------|----------------|--------------------------------------------------|
| 1    | Mgmt (Default) | 10.10.5.0/24 | UCG Ultra, US-48, UniFi APs, office switch (untagged native) |
| 4    | Servers | 10.10.4.0/24   | k3s Pis (`.100–.103`), k3s VIPs, NAS NUC, HAOS NUC |
| 10   | Trusted | 10.10.10.0/24  | Phones, NUC desktops, Bazzite PC, personal devices |
| 15   | Kids    | 10.10.15.0/24  | Kids' school laptops (unmanaged) — deny-by-default; max one rule: 443→Traefik VIP |
| 20   | Work    | 10.10.20.0/24  | Lenovo Fedora CSB work laptop only               |
| 30   | IoT     | 10.10.30.0/24  | Oven, fridge, dishwasher, plugs, bulbs, PoE lights |
| 40   | Media   | 10.10.40.0/24  | Smart TVs, Android TV devices                    |
| 50   | Guest   | 10.10.50.0/24  | Guest WiFi (portal, isolated, rate-limited)      |
| 70   | DMZ     | 10.10.70.0/24  | Game servers (Luanti/Veloren); optional future public-proxy entry |

> **Phase 1 subnet-collision note:** If your current flat Default VLAN 1 is already `10.10.4.0/24`,
> UniFi will not let you create VLAN 4 with the same subnet while VLAN 1 still holds it. During
> Phase 1, create **Trusted (VLAN 10)** first, put your admin laptop on a VLAN 10 port (with
> temporary Mgmt UI access), change Default VLAN 1 to `10.10.5.0/24` (re-adopting/renewing UniFi
> infra), then immediately create **Servers (VLAN 4, `10.10.4.0/24`)** and move the Pi ports onto
> VLAN 4. The Pis keep `10.10.4.100–.103` with zero cluster re-IP and zero lockout risk.

### Zone firewall policy (deny-by-default between zones)

| From ↓ / To → | WAN | Mgmt (VLAN 1) | Trusted (10) | Work (20) | IoT (30) | Media (40) | Servers (4) | Guest (50) | Kids (15) | DMZ (70) |
|---------------|-----|---------------|--------------|-----------|----------|------------|-------------|------------|-----------|----------|
| **Trusted**   | ✅  | 443/22 from admin host IPs only | — | ❌ | ✅ (setup/Matter/UIs; tighten to HA-only later) | ✅ (casting + mDNS) | ✅ 53 (AdGuard), 443, SMB, NFS | ❌ | ❌ | ❌ |
| **Work**      | ✅ (public DNS) | ❌ | ❌ | — | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **IoT**       | ✅ (block WAN 53/853) | ❌ | ❌ | ❌ | local-only | ❌ | 53 (AdGuard IPs) only; HA initiates inbound | ❌ | ❌ | ❌ |
| **Media**     | ✅ (block WAN 53/853) | ❌ | ❌ | ❌ | ❌ | — | 53 (AdGuard IPs) + 443 (Traefik VIP) only | ❌ | ❌ | ❌ |
| **Guest**     | ✅ (client isolation, public DNS) | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | — | ❌ | ❌ |
| **Kids**      | ✅ (block WAN 53/853) | ❌ | ❌ | ❌ | ❌ | ❌ | 53 (AdGuard IPs); optional 443→Traefik VIP only with Option B (default: deny 443) | ❌ | — | ❌ |
| **Servers**   | ✅  | limited (UniFi backup pull + exporter) | ❌ | ❌ | HA control ports only | HA control ports only (TVs/Android TV) | — | ❌ | ❌ | ❌ |
| **DMZ**       | ✅ (game ports only if public) | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | — |
| **WAN in**    | —   | ❌ | ❌ | ❌ | ❌ | ❌ | 443→Traefik VIP (grey-cloud), WireGuard UDP on UCG | ❌ | ❌ | UDP 30000/14004→DMZ game host (only if Option B) |

Key decisions baked in:

- **Work VLAN is internet-only.** No lateral movement in either direction — protects your home from
  the corp device and the corp device from your home. Work VLAN uses public DNS (e.g., `1.1.1.1`),
  *not* home AdGuard, so corporate traffic is never inspected or logged by home systems.
- **Explicit DNS rules + anti-bypass.** Because AdGuard Home lives in **Servers (VLAN 4)**,
  `Trusted`, `IoT`, `Media`, and `Kids` each get an explicit allow rule for **UDP/TCP 53 → both
  AdGuard IPs** (k3s VIP + HAOS IP). Block outbound `UDP/TCP 53` and `TCP 853` (DoT) to WAN from
  `IoT`, `Media`, and `Kids` so appliances/TVs cannot bypass filtering with hardcoded `8.8.8.8`.
- **Kids' school laptops are unmanaged.** The school's MDM is the endpoint authority. This
  plan gives them either zero LAN service access (Option A — public `immich.<domain>` via WAN +
  per-email Authentik allowlist / Immich local account) or exactly one LAN service rule
  (Option B — `443 → Traefik VIP` only). No SMB/NFS/SSH, no exceptions.
- **The DMZ finally earns its keep:** public game servers (Luanti/Veloren) land in VLAN 70.
  WAN→DMZ game ports only; DMZ→all internal VLANs denied. Game clients can't do SSO —
  access control is the game's own password/whitelist, unique to the game, never a family
  or IdP password.
- **IoT can't initiate anything local** (other than DNS queries to AdGuard). Home Assistant
  (in Servers) initiates connections into IoT and Media.
- **Media reaches Servers on 53 (DNS) and 443 (Traefik VIP) only** (Jellyfin via internal ingress),
  everything else via mDNS reflection.
- **Ingress from WAN:** only `TCP 443` (forwarded to the k3s Traefik VIP, grey-cloud DNS) and
  WireGuard UDP on the UCG itself (plus optional DMZ game UDP ports if Option B is chosen).

## Hardware additions

1. **1–2× UniFi APs** (U7 Pro, or U6+/U7 Lite per budget/house size) — unlocks per-SSID VLANs,
   PPSK, guest portal, and RADIUS later. Retire the Archer AXE95 cleanly once the UniFi APs are up.
2. **UPS** (~1500VA / 900W+ pure sine wave) for the UCG Ultra + US-48-500W PoE + NAS NUC +
   HAOS NUC, with **NUT** for graceful shutdown.
   - Because the **4× Raspberry Pi 5s run on NVMe + PoE HATs powered by the US-48**, putting the
     US-48 on the UPS automatically backs the entire k3s cluster and the UniFi APs!
   - Size the UPS for the US-48's real PoE draw (switch idle + 4× Pi 5s ~30–45W + APs ~20–30W)
     plus the gateway and NUCs; keep high-draw non-essential PoE lighting out of the critical
     battery budget (or shut down cleanly).
   - Install **NUT clients on all 4 Pis** as well as the NAS and HAOS NUCs so `etcd` and
     Longhorn volumes shut down cleanly well before battery exhaustion.
3. **Second disk for the NAS NUC if single-drive** (ZFS mirror) or a USB3 backup target.
   Documents/photos are the crown jewels — a single-NVMe NUC is the biggest real risk in the design.
4. **Office-above-garage small managed PoE+ switch** (5–8 ports, fanless; prefer UniFi-managed so
   it adopts into the same Network app). Feeds the office from the two Cat 6a trunks and carries
   PoE for the future AP and any PoE devices there.
   - **Right-size for today's bottleneck:** because the UCG Ultra's LAN ports and the US-48-500W's
     RJ45 ports are **1 GbE**, inter-VLAN traffic (`Trusted` → `Servers` / NAS) caps at ~1 Gbps
     today. A **1G fanless UniFi PoE+ switch** (e.g., USW-Lite-8-PoE or USW-Flex) is the sensible
     Phase 1 buy; only spend extra on a 2.5G office switch if you plan to pair it with the
     multi-gig gateway/core upgrades in the *Future upgrades* section.

## Software stack

| Concern | Choice |
|---|---|
| SSO / whole-home auth | **Authentik** on k3s — the household IdP **and** a broker for "Log in with Google" (Google OAuth2 source). Immich has an official Authentik OIDC integration; Grafana native OIDC; Jellyfin via SSO plugin (**Quick Connect** or local TV accounts for Smart TV / Android TV apps where browser OIDC redirects don't work); Home Assistant via HACS **`hass-oidc-auth`** (test HA Companion mobile app compatibility). Apps without OIDC go through Authentik's embedded forward-auth outpost in k3s — no separate proxy needed. Local passkey accounts stay for household/admin access. |
| k3s VIP / LoadBalancer | **kube-vip** (or **MetalLB** in L2 mode) providing stable floating VIPs in `10.10.4.0/24` for Traefik and AdGuard Home (k3s's built-in Klipper ServiceLB binds node IPs rather than floating VIPs). |
| Ingress / reverse proxy | **Traefik** (k3s ships it, exposed on its kube-vip/MetalLB VIP) + Authentik **forward-auth** (embedded outpost deployed as a k3s service) via Traefik middleware. All services — including Jellyfin/Immich on the NAS NUC — are reached through it at `*.home.<domain>`. |
| TLS | cert-manager with existing **Cloudflare DNS-01 issuer** (internal wildcard `*.home.<domain>` + public `immich.<domain>`). |
| DNS + filtering | **AdGuard Home**, two instances for resilience: one on k3s (on a stable VIP with **`externalTrafficPolicy: Local`** or `hostNetwork: true` so client source IPs aren't SNATed and per-client rules/logs work), one as an HAOS add-on. DHCP hands out both. Keep them in lockstep with **`adguardhome-sync`** (syncs blocklists + DNS rewrites). Internal zone `*.home.<domain>` → Traefik VIP, plus **split DNS** `immich.<domain>` → Traefik VIP on LAN/VPN. |
| IoT control | **HAOS on the spare NUC** (bare metal — full add-on support, cleanest USB passthrough if you add Zigbee/Thread later). |
| Storage for k3s | **Longhorn** on the Pi NVMe SSDs, 2-replica (protected by UPS + NUT graceful shutdown on all 4 Pis). |
| Monitoring | kube-prometheus-stack, `node_exporter` via Ansible on all hosts, `prometheus-unifi-exporter`, **Uptime Kuma**, alerts to phone via **ntfy**. |
| Household AI agents | **Hermes Agent** (`nousresearch/hermes-agent`, native ARM64) on k3s — **one isolated namespace/pod/PVC per family member** (starting with admin first). Reached internally only at `hermes-<member>.home.<domain>` via Traefik + Authentik OIDC/per-user policy, backed by Longhorn RWO volumes and strict `NetworkPolicy` blocking RFC1918 lateral movement. Separate spend-capped LLM API keys (e.g., OpenRouter) per member. |
| Backups | 3-tier 3-2-1 with vendor diversity — see "Backup tiers" below. `restic` everywhere; **sanoid/ZFS snapshots** on NAS; automated offsite to **Cloudflare R2** (encrypted); third copy on **Google One 5 TB** (if AI Pro upgrade is bought anyway) and/or **LLC Workspace Shared Drive** for LLC-scoped data. **UniFi backups:** UniFi OS doesn't natively push to SMB/NFS, so run a scheduled pull job (UniFi API or SCP from `/data/unifi/data/backup/autobackup`) onto the NAS. |
| Network-as-code | **Terraform (UniFi provider)** for VLANs/WLANs/port profiles (verify provider support for **Zone-Based Firewall** before codifying ZBF rules; fall back to UI + automated config export for ZBF if provider support lags), **Ansible** for hosts, **kustomize + helm** for k3s (Flux later if you want GitOps). |
| Remote access | **WireGuard VPN Server on the UCG Ultra** (standard WireGuard server — *not* Teleport, which doesn't let you push custom AdGuard DNS for split DNS and `*.home.<domain>`). Tailscale subnet-router on k3s as an alternative if client friction annoys people. |
| Public exposure | Only what needs shareable links: **Immich** at `immich.<domain>` via **port-forward 443 → Traefik VIP** with **grey-cloud Cloudflare DNS** (plus split DNS `immich.<domain> → Traefik VIP` via AdGuard on LAN/VPN so home/VPN uploads never hairpin). *Why grey-cloud direct 443 instead of Cloudflare Tunnel / orange-cloud proxy:* Cloudflare's free tier enforces a **100 MB max HTTP request body**, which breaks large mobile video uploads to Immich. (Cloudflare Tunnel remains an optional alternative only if you refuse to forward port 443 and accept the 100 MB external upload cap.) Everything else stays VPN/SSO-only. |

### Identity brokering — "Log in with Google"

Authentik runs on k3s at `auth.home.<domain>` (internal). A **Google OAuth source** (Directory →
Federation and Social login → New Source → Google OAuth Source) is added so family members sign
in with their Google accounts — Authentik enrolls them on first login and applies the same group
membership rules as local accounts, so brokered and local users get identical SSO access.

Google Cloud setup (one-time, ~15 min):

1. In the [Google Developer Console](https://console.developers.google.com/), create a project.
2. Configure the **consent screen**: *External* (unless you have Workspace, then *Internal*),
   app name `home`, basic `openid email profile` scopes only (no sensitive scopes → no Google
   verification required). **Publish** the OAuth app rather than leaving it in *Testing* mode
   (avoids Testing-mode token expiry/user quirks), and enforce the exact family email allowlist
   inside **Authentik's enrollment/flow policy** instead.
3. **Credentials → Create Credentials → OAuth Client ID → Web Application**, with:
   `Authorized redirect URIs: https://auth.home.<domain>/source/oauth/callback/google/`
   (note trailing slash; the slug must match the source slug in Authentik, `google` by default).
4. In Authentik: create the Google source with the Client ID/Secret, and add an **OAuth Source
   Property Mapping** `return {"username": info.get("email")}` if you want Google emails as usernames.
5. Flows → default-authentication-flow → edit the identification stage → add the Google source to
   **Selected Sources** so "Log in with Google" appears on the login page.

Reachability rules (this decides the exposure model):

- **On the home network or on WireGuard/Tailscale:** everything works — the browser reaches
  `auth.home.<domain>` (WireGuard pushes AdGuard DNS for split DNS), Google login round-trips fine.
- **Public, no VPN:** Google login only works if the browser can reach Authentik. That means
  publishing `auth.home.<domain>` through Traefik — hardened (passkey-only admin accounts,
  rate limiting, admin UI IP-restricted to the Mgmt/Trusted VLANs). Do this only if a household
  member refuses the VPN client; the default plan keeps WireGuard as the remote-access answer.
- Household **admin** accounts stay local + passkey in all cases; Google brokering is for family members.

## Backup tiers (3-2-1 with vendor diversity)

3-2-1 = 3 copies, 2 media, 1 offsite; here it also means **two vendors**, so a Google or
Cloudflare account problem can't take out both offsite copies.

| Tier | Target | Tool | What |
|---|---|---|---|
| 1 | NAS (ZFS mirror) | restic + sanoid snapshots | Everything; fast restores |
| 2 | **Cloudflare R2** (Standard for recent, Infrequent Access for archives) | restic (S3 backend) | Configs, DB dumps, photos, docs. ~$3–8/mo. Bucket-scoped API token, separate from DNS/tunnel credentials |
| 3 | **Google One 5 TB** (personal family data) and/or **Workspace Shared Drive** (LLC-scoped data) | rclone / restic-via-rclone | Third copy of photos/docs; ~$0 marginal if the $200/yr AI Pro upgrade is bought for the family anyway. LLC Shared Drive for LLC artifacts (org-owned, survives staff changes) |

Ground rules:

- Bulk re-downloadable media (movies) stays NAS-only — it would eat shared Google quota for
  zero recovery value.
- Backing up "photos" means the **original files on the NAS**, not Google Photos — Photos is
  the browsable family view, not the backup.
- Google One and Google Workspace are the same vendor — they don't count as two independent
  offsites. Tier 2 (R2, or B2 Object Lock for immutability) is the independent one.
- Google One backups ride a **personal user's OAuth token in the family group** — run them from
  a stable, dedicated account (with a published OAuth app to avoid 7-day Testing-mode expiry)
  and wire restic check-results into ntfy alerting; silent token expiry is the most common
  failure mode.
- LLC data vs personal data: keep LLC artifacts in the LLC Shared Drive; keep personal/family
  data out of LLC storage (ownership and governance hygiene).
- Verify with **restores, not just backups** — quarterly restore drill, see Phase 9.

## Reproducibility & automation (Ansible everywhere)

Goal: **any host can be rebuilt from zero to fully-converged in under an hour with one command**,
and the repo — not memory — is the runbook.

### Layers

1. **UniFi network** — Terraform (import existing state; codify VLANs/WLANs/port profiles, plus
   ZBF rules if provider supports them; otherwise automated config backup/export).
2. **OS + host config** — Ansible: timezone, users, SSH keys + hardening, unattended-upgrades,
   `node_exporter`, **NUT client** (including all 4 PoE-powered Pis), restic timers, VPN client,
   DNS resolvers.
3. **k3s apps** — kustomize/helm (Flux later); Pis rebuild from preseeded image + k3s config + overlays.
4. **Bootstrap/onboarding** — the one-time "seed" path for a box that has nothing yet (below).

### Onboarding: `ansible-playbook onboard.yml`

A single idempotent playbook applied to a fresh host that: creates admin users + SSH keys;
hardens SSH (no root, keys-only); sets timezone/NTP; installs unattended-upgrades and
`node_exporter` (+ promtail or equivalent log shipping); configures the restic client with
timers and repo credentials from sops/age; installs the **NUT client** (UPS-aware graceful
shutdown — critical for the PoE-powered Pis running `etcd`/Longhorn); optionally joins
WireGuard/Tailscale with a one-time token; registers the host in `inventory/hosts.yml`; and
prints the host's IPAM entry for `docs/ipam.md` (or commits it automatically). Re-running it is
also how config drift gets repaired.

### PXE / network installs

- **x86 NUCs / Bazzite PC:** a `dnsmasq` instance in **proxyDHCP** mode (works *alongside* the
  UCG's DHCP — UniFi stays the network's DHCP authority) plus `tftp` and nginx serving the
  Fedora `boot.iso` tree with **Kickstart** files. Bare NUC → PXE → unattended Fedora install
  with disk layout, packages, and a `%post` that pulls the repo and runs `onboard.yml`.
  One command per box: power on.
- **Pis:** Pi 5 supports EEPROM **network boot** — point it at the same dnsmasq for rescue
  netboot; for routine rebuilds, use `rpi-imager` with a preseeded NVMe image produced by
  `scripts/gen-image.sh` (hostname, user, SSH key baked in), then `onboard.yml` over SSH.
  That's 95% automated with far less complexity than full PXE for the Pis.
- **Rescue path:** add a `netboot.xyz` entry to the same dnsmasq config — invaluable when a
  disk dies.
- Alternatives documented but not the default: Foreman/MAAS (full lifecycle, too heavy here),
  or Fedora CoreOS for appliance-style roles.

### Secrets

`sops` + `age` for everything secret in git (API tokens, Authentik bootstrap creds, restic
keys); decryption only on the control machine or CI runner. No plaintext secrets, ever.
Ansible Vault is an acceptable fallback.

### Testing & drift

- **Molecule** tests for the Ansible roles, on ephemeral libvirt/incus VMs (conveniently
  seeded by the same PXE/Kickstart path) — Phase 9 progressive layer.
- Weekly **`ansible-playbook --check --diff`** in CI; alert on unexpected drift.
- **Restore drills, not backup-success drills:** quarterly, rebuild one NUC from PXE and
  restore one host's data from restic. Measure time-to-restore; record it in
  `docs/runbooks/`.
- **Semaphore** (lightweight Go scheduler/UI) if you want click-to-run Ansible; otherwise
  CLI + cron is fine to start.

### Rollout order — so this isn't "Phase 9 wishful thinking"

Scaffold the inventory and a first-draft `onboard.yml` in **Phase 0–1**; migrate each host
through `onboard.yml` during **Phases 2–8** (every cutover doubles as an onboarding rehearsal).
Keep **Phases 1–8 lean**: treat **PXE**, **Molecule**, and **Terraform import** as Phase 9
progressive hardening once VLANs, services, and backups are rock-solid.

## Kids' school laptops (VLAN 15 + Authentik scoping + Drive pull pipeline)

School-issued laptops/Chromebooks live behind the school's MDM — no admin rights, no agents, no
VPN. Everything here works from a browser or inside Google's perimeter; the plan applies
**network-level policy only**. Two complementary designs, both under a single school-email
allowlist discipline.

### A. Write path — "save my work to home" (no inbound access at all)

1. Kid creates/saves the image in **their school Google Drive** (Drawings, Docs, downloads).
2. Kid **shares a folder** (e.g., `homeworks-backups`) with the **family Google account**
   (Google One member — personal data stays personal, not LLC; Viewer is sufficient).
3. NAS runs `rclone sync` on a timer into `/mnt/nas/kids/<child>/drive`.
4. **Immich external library** watches that folder and auto-ingests into the kid's Immich user
   (per-child library, per-user storage quota; kids see only their own content + albums shared
   with them).
5. Tiered restic backups already cover the NAS → offsite (see Backup tiers).

Properties: zero open ports, no credentials typed on the school device, works from
school/library/anywhere, and the kid never holds family-infra credentials. Trade-offs: it's
batch (rclone cadence), and school Drive quotas/ToS apply on the source side. **Start here —
it needs nothing else exposed.**

### B. Read path — "let me browse/manage my family photos"

Pick one (default A):

- **Option A (default):** Kids VLAN has **no LAN service access** (only DNS to AdGuard + WAN).
  Kids use public `immich.<domain>` (Traefik 443 grey-cloud, see Phase 8 — or optional Cloudflare
  Tunnel if you accept the 100 MB upload limit) — works from anywhere, browser-only, and is
  compatible with the Immich mobile app.
- **Option B:** add **one** service rule — `Kids → Servers, dst = Traefik VIP, tcp/443` — and
  nothing else (never SMB/NFS/SSH; images are served only through the authenticated 443 VIP).
  Only worth it for on-LAN browsing of `home.<domain>` from the school devices; grants LAN
  position to an unmanaged school laptop, so prefer A.

Auth for either option:

- Kids get **Authentik accounts** in a dedicated **`kids` group** bound to Immich + Jellyfin
  only (never Grafana, HA, UniFi, or storage APIs). Immich: regular users with per-user quotas.
- **School Google as upstream IdP:** register a **second Google source** in Authentik (separate
  Google Cloud project; consent screen External, **published** with basic `openid email profile`
  scopes, and an **Authentik enrollment-flow policy allowlisting exactly those school emails**).
  **Never allowlist the whole school domain** — every student at that school could enroll.
- Off-LAN with Authentik unpublished: kids fall back to **Immich local accounts**. On-LAN
  (Option B), or if `auth.home.<domain>` is published hardened (see Identity brokering), kids
  pick "Sign in with school Google" and everything round-trips cleanly.
- Household admins keep passkey-only local accounts; Google brokering stays family/kid-scoped.

### Caveats

- **The school owns that identity** — it can be reset, reassigned, or killed at graduation.
  Run the rclone sync *now*; treat school Drive as transient transport and the NAS as the
  system of record. Sync before graduation or the data is unreachable.
- **Allowlist specific emails, never the domain**; re-audit the enrollment policy yearly
  (new kid, school change, graduation).
- Family-owned kid devices (tablets/phones) are ordinary family endpoints — Trusted VLAN with
  stricter per-client AdGuard rules (enabled by `externalTrafficPolicy: Local`) — and are **not**
  part of this school-laptop design.

## Game servers (Luanti / Veloren) — external access

### The constraint

Game protocols are raw **UDP** — Luanti is a custom protocol over UDP (default `udp/30000`,
see `doc/protocol.txt` upstream), Veloren is QUIC-based (default `udp/14004`, verify your
version). Everything front-door-shaped in this plan — Traefik, forward-auth, Authentik,
Cloudflare Tunnel — is TCP/HTTP and **cannot carry game traffic**; Cloudflare does not
proxy arbitrary UDP (Spectrum is a paid product). No SSO, no orange cloud, no reverse proxy.
The exposure model is **direct UDP port or VPN only**.

### Options

- **Option A — VPN-only, zero open ports (default for friends):** Tailscale ACL allows your
  friends' group → `udp/30000` (and/or `udp/14004`) on the game node only. Nothing published;
  no firewall exposure; griefers can't find it. Requires friends' machines to run the Tailscale
  client (fine for adults' laptops, not possible on school laptops). Family plays free.
- **Option B — public port forward (only if you want strangers to be able to join):** host in
  **DMZ (VLAN 70)**; UCG forwards `udp/30000`/`udp/14004` → the DMZ host; DMZ→all internal VLANs
  denied. `game.<domain>` as a **grey-cloud A record** → the static IP (never proxied). Home
  players reach it via NAT hairpin on the UCG or an AdGuard rewrite `game.<domain> → <host IP>`.
  Luanti/Veloren access control = **server password / whitelist, unique to the game** — never
  a family or IdP password. Whitelist player names, cap max players, vet mods, keep patched.

### Hosting & sizing

- **Luanti:** runs fine on a Pi 5 — k3s StatefulSet (single replica, world save on Longhorn +
  restic backup) or a plain DMZ host. Cheap, stable, family-proof.
- **Veloren:** much heavier (Rust, ECS world sim) — a Pi will cap out at small view distance
  and a couple of players. Run it on the Bazzite/desktop box while you play, or budget a
  dedicated always-on machine (see *Future upgrades*). Not a Pi-cluster candidate.
- Either way: the game host holds **nothing** worth stealing — DMZ isolation is the primary
  control, password/whitelist the secondary.

### Ops

- World saves → restic → NAS → R2/Google tiers (see Backup tiers).
- Monitoring: UDP-probe heartbeat (Luanti ships a python probe in its `doc/protocol.txt`;
  adapt it for Veloren) → push to Uptime Kuma → ntfy on failure. Do not rely on ICMP.
- Firewall: exactly one WAN rule to the DMZ host's game port(s); no hairpin of other services.
- Runbook: `docs/runbooks/game-server.md` (password rotation, whitelist edits, restore).

### Decision

Default to **Option A** (Tailscale ACL) — zero public surface, friend machines need one-time
install. Promote to **Option B** (DMZ + public UDP) only if you want unauthenticated public
discovery. Private friend groups: stay on A forever.

## Household AI agents (Hermes Agent on k3s)

Yes — **one isolated Hermes Agent (`nousresearch/hermes-agent`) per family member** fits cleanly
on the 4× Pi 5 k3s cluster (official images are built and tested for `arm64`, 32 GB total cluster
RAM). Start by deploying **your own agent first**, validate memory/auth/isolation, then add each
family member with a single Helm release.

### Architecture: one namespace & pod per person (not a shared multi-profile container)

Hermes supports running multiple profiles in one s6 container, *but* all profiles share one OS
process tree and filesystem — and a Hermes agent has a real shell (`terminal.backend: local`).
A prompt-injected turn or shell tool call in one profile could read another family member's
memories, sessions, or API keys.

Instead, isolate each household member at the **Kubernetes namespace boundary**:

- **Namespace:** `hermes-<member>` (labeled `pod-security.kubernetes.io/enforce=baseline`;
  Hermes's s6 entrypoint starts as root to fix `/opt/data` ownership, then drops to UID 10000
  `hermes`, so keep `allowPrivilegeEscalation: false`, `RuntimeDefault` seccomp, and drop all
  capabilities except `CHOWN, DAC_OVERRIDE, FOWNER, SETUID, SETGID`).
- **Hostname:** `hermes-<member>.home.<domain>` — single-level subdomain so it is covered
  automatically by the existing `*.home.<domain>` wildcard certificate (no extra cert needed).
- **Webapp + Authentik OIDC:** Enable Hermes's built-in **Webapp** (port `9120`, replacing the
  deprecated `9119` dashboard) with `webapp.host: 0.0.0.0`, `webapp.public_url`, and
  `dashboard.trusted_proxies` set to the k3s pod CIDR. Wire **native OIDC** to Authentik
  (`HERMES_DASHBOARD_OIDC_*`) **and** put a per-member **Authentik forward-auth policy** on each
  Traefik IngressRoute so only `<member>` (plus admin if desired) can reach their own instance.
- **Storage:** One Longhorn `ReadWriteOnce` PVC per member (`5–10 Gi` mounted at `/opt/data`
  for `state.db`, memories, skills, and sessions; `strategy: Recreate` so two pods never touch
  `/opt/data` concurrently). Longhorn block ext4 supports SQLite WAL cleanly (unlike NFS/SMB).
  Back up PVCs via Longhorn/restic → Tier 1/2/3 so personal agent memories survive rebuilds.
- **No Kubernetes API access:** `automountServiceAccountToken: false` on every agent pod.

### Security & cost guardrails (non-negotiable)

- **Internal-only — never expose publicly.** A Hermes agent is effectively an interactive remote
  shell (public Hermes endpoints were actively scanned and abused in mid-2026). Reachable only
  from `Trusted` (VLAN 10) and over **WireGuard VPN**. Do **not** expose Hermes to unmanaged
  school laptops on VLAN 15 (`Kids`); kids access their agent from family-owned devices on
  `Trusted` (or optionally via an allowlisted messaging bot like Telegram/Matrix/Discord).
- **Strict per-namespace `NetworkPolicy` (verify k3s built-in kube-router enforcement):**
  - **Ingress:** Traefik namespace → TCP `9120` (and `8642` OpenAI-compatible API if enabled) only.
  - **Egress:** `kube-dns` (UDP/TCP 53) + **public HTTPS (`TCP 443`) only**, explicitly
    **excluding all private/link-local ranges** (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`,
    `100.64.0.0/10`, `169.254.0.0/16`). A prompt-injected agent cannot reach other family agents,
    Authentik, the NAS, Home Assistant, or UniFi Mgmt.
  - *(Admin exception only: if you later want your own agent to call Home Assistant or a local
    LLM via MCP, add one narrow egress rule to that exact IP/port — never broad RFC1918.)*
- **Separate spend-capped API key per person:** Give each `hermes-<member>` Secret its own
  OpenRouter (or provider) API key with a hard monthly credit limit so a runaway loop or heavy
  experimentation can't burn the household budget. Pin a cost-effective default model via a
  chart init container (`hermes config set model.default ...`) and keep
  `tool_loop_guardrails.non_interactive_hard_stop_enabled: true` enabled.

### Sizing on the 4× Pi 5 cluster

| Profile | RAM limit | CPU limit | Browser tools (Chromium/Playwright) |
|---|---|---|---|
| Admin (`hermes-admin`) | 2–3 Gi | 2 cores | Optional (needs ≥2 Gi RAM; watch ARM64 Chromium quirks) |
| Family / Kids (`hermes-<name>`) | 1 Gi | 1–2 cores | Disabled by default (text/web-fetch/skills only) |

With 32 GB RAM across 4× Pi 5s, 3–5 family agents fit comfortably alongside core k3s services;
if multiple members want heavy headless browser automation or local LLM inference later, move
Hermes onto the dedicated x86 node in *Future upgrades*.

## Office-above-garage trunk & closet switch (design)

Two Cat 6a runs from the office above the attached garage to the US-48 — a premium trunk for a
home. Terminology: "Cat 6e" is **Cat 6a** (10GBASE-T capable to ~100 m). PoE rides the same
Cat 6a as data — no second wire family needed.

### Ground rules & current throughput reality

- **Wire count ≠ speed.** A second cable never makes one client faster. Speed is set by the
  port electronics (1G vs 2.5G vs 10G) and by how many *flows* run concurrently — LACP hashes
  each flow to one member link, so a single NAS→PC file copy maxes at one link's rate.
- **Current 1 GbE ceiling (important):** Today, two hardware limits cap `NAS (VLAN 4) ↔ Office
  desktop (VLAN 10)` transfers at **~1 Gbps** regardless of office switch speed:
  1. The **UCG Ultra** has **1 GbE LAN ports** (its 2.5 GbE port is WAN-only), and the US-48-500W
     is an L2 switch, so all inter-VLAN traffic hairpins through the UCG Ultra at 1 GbE.
  2. The **US-48-500W** has **1 GbE RJ45 ports** (its only 10G ports are 2× SFP+ uplinks).
  *Therefore, don't buy an expensive 2.5G/10G office switch expecting faster NAS transfers today* —
  it only pays off once paired with a multi-gig gateway + core aggregation switch (see *Future
  upgrades* below). Your Cat 6a cabling is already 10G-ready whenever you do upgrade.
- **LACP (802.3ad)** only when *both* ends are managed and configured for it (the US-48
  supports LAGs; the office switch must too). It buys aggregate bandwidth for many simultaneous
  flows (2×1G → 2 Gbps aggregate), never per-connection speed. Skip it until measured
  saturation justifies it. Never LACP into an unmanaged switch — you get one blocked link or a loop.
- **PoE is free on the trunk.** An AP or camera in the office can be fed from either run.

### Port-by-port plan

| Run | Role | Terminates at |
|---|---|---|
| A | Trunk uplink to the US-48 | US-48 1G RJ45 (or 10G SFP+ with RJ45 transceiver once upgraded) |
| B | Spare **or** second LACP leg | Same |

- Office desktop ports → **Trusted VLAN (10)** as access ports; the office switch uplink and
  AP port are **tagged trunks** with **Mgmt (VLAN 1) native untagged** and only the needed VLANs
  tagged (Trusted, Work, Kids, Guest — skip IoT unless the office AP needs to serve IoT devices).
- If the office switch is UniFi (adopted): assign port profiles (desktop access port, AP tagged
  trunk) so it shows up in the same controller as everything else. If it's generic managed:
  mirror the tags by hand and document in `docs/network-map.md`.

### PoE options for the office

1. **Small mains-powered managed PoE+ switch** (preferred if there's an outlet — e.g.,
   **USW-Lite-8-PoE** for 1G today, or **USW-Flex-2.5G-8-PoE** if future-proofing for 2.5G):
   AP + future PoE camera/lights drop into it locally instead of homerunning 50 m per device.
   Mini distribution point; 5–8 ports; fanless.
2. **UniFi Switch Flex** (PoE-powered from US-48, passes PoE to an AP/camera): runs off a single
   Cat 6a with no mains needed and stays silent — cleanest option if power is awkward or you only
   ever want an AP + 1–2 low-draw PoE devices.
3. **AP fed directly from the US-48's PoE** on Run A/B: fine for exactly one PoE device; stop
   applying this the moment you add a second.

### Pre-purchase checklist

- Verify US-48-500W uplink usage in the Network app (2× 10G SFP+, 2× 1G SFP)
- Confirm NUC NIC speeds (2.5 GbE on recent Intel NUCs — helpful to know for *Future upgrades*)
- Office switch: **USW-Lite-8-PoE** (right-sized 1G) vs **USW-Flex** (no outlet) vs
  **USW-Flex-2.5G-8-PoE** (future-proofed for multi-gig upgrade path)
- LACP decision after one week of observing real traffic (Uplink utilization in the Network app)
- Office AP placement survey *before* buying the AP — Run A/B + PoE plan is already AP-ready

## Implementation phases

### Phase 0 — Safety net (an evening)

Scaffold `wfh/` repo (layout below), export current UniFi config, verify NAS backups exist,
order hardware. Record the IP plan, LikeC4 architecture (`architecture/`), and current-state
map in `docs/`. Also scaffold the Ansible inventory and a first-draft `onboard.yml` (see
Reproducibility & automation) so it's ready when Phase 2 moves the first host.

### Phase 1 — UniFi foundation (a weekend)

Create all VLANs + DHCP scopes (with reservations for every fixed device), zone-based firewall
policies per the matrix (start in *monitor/log* mode), and port profiles on the US-48
(Mgmt, Trusted, Work, IoT-PoE, Media, Servers).
- **Safe cutover if flat LAN is currently `10.10.4.0/24`:** create `Trusted (VLAN 10)` first,
  move an admin laptop onto a VLAN 10 port, confirm UniFi UI access, re-IP Default VLAN 1 to
  `Mgmt (10.10.5.0/24)`, then create `Servers (VLAN 4, 10.10.4.0/24)` and move the Pis onto it.
- Set up a scheduled pull script (UniFi API or SCP) to copy UniFi auto-backups to the NAS.
- Keep one wired admin path always reachable so you can't lock yourself out.

### Phase 2 — Servers VLAN migration (an evening)

Move the Pis' switch ports to the `Servers` profile — IPs unchanged (`10.10.4.100–.103`), cluster
stays healthy, PoE uninterrupted (brief port bounce). Move NAS NUC and verify SMB/NFS from
Trusted still works. Install HAOS on the spare NUC in Servers. Configure NUT server on the UPS
host and **NUT clients on all 4 Pis**, NAS NUC, and HAOS NUC.

### Phase 3 — Work laptop (30 minutes, immediate win)

Dock port → `Work` profile (public DNS `1.1.1.1`). Verify: corp VPN connects, updates work, and
`nmap` of the local `10.10.x.0/24` ranges from the laptop shows nothing. WiFi side comes with the APs.

### Phase 4 — WiFi redo (a weekend)

Install UniFi AP(s), **disable Wireless Meshing** in UniFi settings (raises the per-AP SSID cap
from 4 to 8 so all 5 SSIDs work cleanly), and create SSIDs:
- **Home** (WPA3, 5/6 GHz + 2.4 GHz → Trusted)
- **Work** (WPA3 → Work)
- **IoT** (2.4 GHz only, WPA2 for compatibility → IoT)
- **Guest** (portal + client isolation + rate limit → Guest)
- **Kids** (WPA3 → Kids VLAN; optional time-of-day schedule for screen-time control)

*(Optional consolidation: if you want fewer SSIDs/beacons, `Work` and `Kids` can share a WPA2
PPSK SSID mapped to VLAN 20 / VLAN 15, while keeping `Home` on dedicated WPA3.)*

Migrate family devices to `Home`; **retire the Archer AXE95**. Flip firewall zones from
log-mode to enforce.

### Phase 5 — IoT migration (the slog — a weekend + follow-ups)

Re-onboard plugs/bulbs/appliances to the `IoT` SSID; PoE lights to the `IoT-PoE` port profile;
DHCP reservations for each. Set up Home Assistant, integrate everything, build dashboards.
Enable UniFi's **mDNS reflector** (Network → Settings → Services) across Trusted/IoT/Media.

### Phase 6 — Media VLAN (an evening)

TVs / Android TV devices to `Media`. Point Jellyfin apps at `jellyfin.home.<domain>` (using
**Quick Connect** or local TV accounts rather than browser OIDC). Test casting from Trusted
phones to Media TVs — the most common cross-VLAN pain point; budget time for it. Verify HA
control of TVs via the `Servers → Media` rule.

### Phase 7 — Services platform on k3s (2–3 weekends)

Deploy in order:
1. **kube-vip** (or **MetalLB** L2 mode) for stable `10.10.4.x` VIPs (Traefik + AdGuard)
2. **Longhorn** (2-replica on Pi NVMe SSDs)
3. **cert-manager** (existing Cloudflare DNS-01 issuer for `*.home.<domain>` and `immich.<domain>`)
4. **Authentik** (with published Google OAuth source + enrollment email allowlist policy)
5. **Traefik** + Authentik forward-auth embedded outpost
6. **AdGuard Home** on k3s (`externalTrafficPolicy: Local` on its VIP) + HAOS AdGuard add-on +
   **`adguardhome-sync`** (with `*.home.<domain>` and split-DNS `immich.<domain>` rewrites) →
   switch Trusted/IoT/Media/Kids DHCP DNS to both AdGuard IPs
7. **Uptime Kuma** + kube-prometheus-stack + `prometheus-unifi-exporter` + **ntfy** alerts
8. Wire **Immich** (native OIDC), **Grafana** (native OIDC), **Jellyfin** (SSO plugin + Quick
   Connect for TVs), and **Home Assistant** (HACS `hass-oidc-auth`) into Authentik
9. *(Optional Phase 7b — Household AI)* Deploy your personal **Hermes Agent** (`hermes-admin`
   namespace, Longhorn PVC, `NetworkPolicy`, Traefik + Authentik OIDC, spend-capped OpenRouter
   key); once validated, roll out isolated `hermes-<member>` Helm releases for other family members

From here, "whole-home authentication" is real: one login — Authentik passkey **or** Google —
for every service at `*.home.<domain>`.

### Phase 8 — Remote access & selective exposure (an evening)

Configure **WireGuard VPN Server on the UCG Ultra** (not Teleport) pushing both AdGuard DNS IPs
so VPN clients get full split DNS (`*.home.<domain>`, `auth.home.<domain>`, and direct-VIP
`immich.<domain>`). Port-forward **TCP 443 → Traefik VIP** with a **grey-cloud Cloudflare A
record** for `immich.<domain>` (avoids Cloudflare's 100 MB free-tier upload body limit while
split DNS keeps LAN/VPN uploads local), rate limiting enabled, SSO in front of anything else
exposed. Household members who won't use WireGuard get Immich **local accounts** or **share
links** — do not publish Authentik just for them unless you accept the hardening burden. Kids on
school laptops use `immich.<domain>` the same way (or Option B if Authentik stays internal).
The DMZ VLAN is reserved for game servers and future public-service hardening.

### Phase 9 — Codify & operate (ongoing)

Import UniFi state into Terraform (verifying ZBF provider support; keep automated config export
for anything not covered), extend Ansible roles to every host, deploy backup automation per the
Backup tiers section (restic timers, sanoid, ntfy alerting) plus a **quarterly restore drill**
(rebuild one host, restore one host's data). Layer on **PXE/Kickstart** and **Molecule** tests
as progressive enhancements once operations are steady. Maintain runbooks for every cutover (and
rollback) in `docs/runbooks/`.

## Future upgrades

Once Phases 1–9 are stable, these are the highest-leverage upgrade paths organized by bottleneck:

### 1. Breaking the 1 GbE inter-VLAN & NAS ceiling (2.5G / 10G path)

Right now, inter-VLAN transfers (`Trusted` desktops ↔ `Servers` NAS) are capped at ~1 Gbps by
the UCG Ultra's 1 GbE LAN ports and the US-48-500W's 1 GbE RJ45 ports. Your two Cat 6a office
trunks and likely 2.5 GbE NUC NICs are already ahead of the switching gear.

- **Gateway upgrade:** Replace the UCG Ultra with a **UniFi Cloud Gateway Max (UCG-Max)** (2.5 GbE
  WAN + 4× 2.5 GbE LAN) or **UCG-Fiber** (10G SFP+ WAN/LAN + 2.5 GbE). This removes the 1 GbE
  router-on-a-stick bottleneck immediately and adds faster WireGuard + full IDS/IPS headroom.
- **Core 10G/2.5G aggregation:** Add a **UniFi Switch Aggregation (USW-Aggregation, 8× 10G SFP+)**
  (or upgrade the core switch to a **Pro Max PoE** with 2.5G ports + L3 inter-VLAN routing).
  Connect the new gateway, the US-48's 10G SFP+ uplink, the NAS NUC (2.5G RJ45 SFP+ or USB4 10G
  adapter), and the office Cat 6a trunk (10GBASE-T SFP+) into the aggregation switch.
- **Office closet multi-gig switch:** Upgrade the office switch to a **2.5G PoE+ UniFi switch**
  (e.g., **USW-Flex-2.5G-8-PoE**). Combined with the gateway/aggregation upgrade, this unlocks
  full **2.5 Gbps `NAS ↔ office desktops`** and 2.5G backhaul for WiFi 7 APs without pulling
  any new cable.

### 2. WiFi 7 & 6 GHz coverage

- Upgrade or add **U7 Pro / U7 Pro Wall** APs backed by 2.5G PoE+ ports (via the upgraded office
  switch or a PoE+ injector/core switch) for clean 6 GHz spectrum and >1 Gbps wireless throughput
  in high-traffic areas (office, living room).

### 3. Compute, storage, and AI/media scaling

- **Dedicated multi-bay NAS (TrueNAS Scale / ZFS RAIDZ2):** If photo/video libraries outgrow a
  2-drive NUC ZFS mirror, move bulk storage to a 4–6 bay quiet NAS with ECC RAM and a 2.5G/10G
  NIC, keeping Immich/Jellyfin on fast NVMe cache/metadata vdevs.
- **Dedicated x86 compute / Proxmox node:** Add a beefier mini-PC or SFF box in `Servers` or
  `DMZ` for workloads that exceed Pi 5 limits — e.g., an always-on **Veloren** game server,
  hardware-accelerated **Immich machine learning** (GPU/iGPU), **Frigate NVR**, or local LLM
  experiments.

### 4. Smart home & physical security

- **Dedicated Zigbee / Thread (Matter) PoE coordinator:** Add a PoE coordinator (e.g., SLZB-06)
  on the IoT VLAN (or USB dongle on the HAOS NUC) to move sensors, switches, and bulbs off WiFi
  onto a fast, cloud-free local mesh.
- **Local PoE cameras (UniFi Protect or Frigate):** Add a dedicated **Cameras VLAN (e.g., VLAN 35)**
  with **zero WAN access**, PoE-powered from the US-48 or office switch, recording to a UNVR or
  UCG-Max/Fiber NVMe bay (or Frigate on the x86 node).

### 5. Edge ingress privacy, resilience, GitOps & identity maturity

- **WireGuard-to-VPS edge proxy (Pangolin or VPS + WireGuard + Traefik/Caddy):** If you later
  want to **hide your home static IP**, close port 443 on the UCG Ultra entirely, or absorb DDoS
  for public UDP game servers, place a ~$4–5/mo VPS at the edge. A WireGuard client on k3s (or
  the DMZ host) dials *out* to the VPS, which proxies custom-domain HTTPS (`immich.<domain>`)
  and/or UDP (`30000`/`14004`) back through the tunnel — with no Cloudflare 100 MB upload limit
  and full custom-domain TLS (unlike Tailscale Funnel, which is limited to `*.ts.net` and
  HTTP/TCP). Skipped for Phase 1 since you already have a static IP and only expose one app.
- **Dual-WAN failover (LTE/5G backup):** Connect a cellular backup modem to the UCG Ultra's
  secondary WAN port (port remapping) so WFH video calls stay alive if the primary ISP drops.
- **GitOps with Flux CD (or Argo CD):** Replace manual `kustomize`/`helm` applies with continuous
  reconciliation from git, encrypted with `sops`/`age`.
- **Immutable Tier 2 backups (Object Lock):** Enable Cloudflare R2 Object Lock or add a Backblaze
  B2 bucket with Object Lock retention so even compromised NAS credentials cannot delete offsite
  snapshots.
- **802.1X / RADIUS dynamic VLANs:** Pair UniFi RADIUS with Authentik LDAP/FreeRADIUS to assign
  VLANs per user/device dynamically instead of maintaining 5 separate SSIDs and static port maps.

## `wfh/` repo layout

```
wfh/
  .github/workflows/
    pages.yml          # validates LikeC4 on PRs & deploys static site to GitHub Pages
  Makefile             # make arch, arch-validate, arch-build, arch-mcp helpers
  README.md            # network map, VLAN table, how everything fits
  PLAN.md              # this file
  architecture/        # LikeC4 architecture-as-code model & views
    likec4.config.json
    specification.c4
    model.c4
    deployment.c4
    views.c4
  docs/                # architecture.md, ipam.md, network-map.md, runbooks/
  ansible/             # inventory + roles: common, node_exporter, nas, pis,
                       #   restic, nut + onboard.yml, playbooks/
  kubernetes/          # kustomize/helm: kube-vip, authentik, traefik, adguard,
                       #   monitoring, longhorn, cert-manager, hermes-user/
  terraform/           # unifi: networks, WLANs, port profiles, firewall
  kickstart/           # Fedora kickstart files (bare-metal/VM install)
  pxe/                 # dnsmasq proxyDHCP + tftp + netboot.xyz menu configs
  molecule/            # role tests on ephemeral libvirt/incus VMs
  scripts/             # gen-image.sh (Pi preseed), unifi-backup-pull, backup checks
```

## Known risks & mitigations

- **IoT re-onboarding** is the worst part of Phase 5 — do it device-by-device with a checklist.
- **mDNS/casting across VLANs** is flaky by nature; the reflector helps but test before
  promising the household casting works.
- **Corp laptop policy:** don't route its DNS through home AdGuard (privacy + avoids breaking
  corp resolvers). If you ever need work printing, add one narrow rule to a printer IP,
  nothing broader.
- **UCG Ultra throughput & 1 GbE LAN ceiling:** inter-VLAN routing is fine at 1 GbE, but avoid
  full IPS (bottlenecks) and don't expect >1 Gbps `NAS ↔ desktop` transfers until the gateway
  and core switch are upgraded (see *Future upgrades*). UniFi's DNS filtering tiers are partly
  subscription-gated; AdGuard covers the free gap.
- **PoE-powered Pis on UPS:** because the 4× Pi 5s draw PoE from the US-48, a hard switch power
  loss risks `etcd` and Longhorn corruption. Size the UPS for the full PoE load and verify NUT
  graceful shutdown triggers cleanly on all 4 Pis before battery exhaustion.
- **Cloudflare 100 MB body cap:** putting Immich behind Cloudflare's free orange-cloud proxy or
  Cloudflare Tunnel breaks >100 MB video uploads. Using grey-cloud direct 443 + internal split DNS
  avoids the cap and keeps home/VPN uploads local.
- **Single-disk NAS** — addressed under hardware additions; do it before Phase 7 makes Immich
  the family photo home.
- **Silent backup failure (Google tiers)** — Google One/Drive backups ride a personal-account OAuth
  token that can expire (especially if left in Google app Testing mode); a family member draining
  the pooled quota also starves backups. Publish the OAuth app, alert on restic check failures via
  ntfy, and audit Google storage quarterly. Google One and Google Workspace are one vendor — keep
  R2/B2 as the vendor-diverse tier.
- **Terraform ZBF provider lag** — verify Zone-Based Firewall resource support in the UniFi
  Terraform provider before importing firewall rules; keep automated UniFi config backups as the
  safety net.
- **School account lifecycle** — school Google accounts can be reset, reassigned, or killed at
  graduation; the rclone sync must run early and continuously, and the enrollment-flow email
  allowlist needs an annual audit. Remove a graduated kid's school address from the allowlist,
  and from any Authentik `kids` grants, in the same week.
- **Game servers are the softest public surface in the house** — game clients can't do SSO,
  so a public Luanti/Veloren is password-only exposed UDP. Keep it in the DMZ (nothing to
  steal), whitelisted, patched, unique password, monitored via UDP heartbeat, backups running.
  If that risk ever outweighs the fun, flip to VPN-only (Option A) — it's one Compose file
  and a tailnet ACL.
- **Hermes Agents carry a real shell & API keys** — never expose a Hermes Webapp/API publicly,
  never run multiple family members in one shared container, enforce per-namespace `NetworkPolicy`
  blocking RFC1918/link-local egress (verify k3s kube-router enforcement with a curl probe test),
  set `automountServiceAccountToken: false`, and assign each member a separate spend-capped
  OpenRouter/LLM key.
- **Lockout risk:** keep a wired admin path to the UniFi console working until VLANs and
  firewall rules are proven; follow the VLAN 1/10/4 cutover sequence in Phase 1; export UniFi
  config before every enforcement change.
