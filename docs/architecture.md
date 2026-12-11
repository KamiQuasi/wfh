# WFH Home Network Architecture Documentation

This document summarizes the target architecture for the `wfh` home network segmentation and
administration plan ([`PLAN.md`](../PLAN.md)) and serves as the companion guide to the
LikeC4 architecture-as-code model in [`architecture/`](../architecture/).

---

## Quick start: viewing & validating the LikeC4 diagrams

The architecture model lives in [`architecture/`](../architecture/) as a standalone LikeC4
project (`wfh-network`).

```bash
# 1. Interactive browser preview (live-reloads as you edit .c4 files)
#    Uses the Makefile wrapper to avoid LikeC4's LLM API key auto-detection quirk.
make arch

# 2. Validate syntax, semantics, and diagram layouts (CI-ready)
make arch-validate

# 3. Format .c4 files canonically
make arch-format

# 4. Build a static browsable site or export diagrams
make arch-build
make arch-export-png
likec4 export drawio architecture -o docs/diagrams
```

### GitHub Pages publishing

[`.github/workflows/pages.yml`](../.github/workflows/pages.yml) automatically validates the
LikeC4 model on pull requests and publishes the static site to **GitHub Pages** on pushes to
`main` (or manual `workflow_dispatch`).

One-time GitHub repository setup:
1. Open **Settings → Pages** in your GitHub repository.
2. Under **Build and deployment**, set **Source** to **GitHub Actions**.
3. Push to `main` (or run the workflow manually) — diagrams will be live at
   `https://<user>.github.io/<repo>/`.

### AI tooling (LikeC4 MCP Server & Agent Skills)

Per the [LikeC4 AI Tools guide](https://likec4.dev/tooling/ai-tools/), this model can be
queried directly by AI assistants:

- **MCP Server (stdio or HTTP):**
  ```bash
  likec4 mcp architecture
  # or HTTP transport on localhost:33335
  likec4 mcp --http architecture
  ```
  This exposes graph queries (`find-relationships`, `query-incomers-graph`, `query-by-tags`,
  `removal-impact`, etc.) over the VLANs, services, and hardware in `architecture/`.
- **Agent Skills (DSL reference for AI editors):**
  ```bash
  npx skills add https://likec4.dev/
  ```
- **IDE Extension:** Open any `.c4` file in VS Code / Cursor with the official LikeC4 extension
  for live side-by-side diagram previews and automatic MCP registration.

---

## Diagram catalog (`architecture/views.c4`)

| View ID | Type | Title | What it shows |
|---|---|---|---|
| `index` | Element view | **1. Home Network Landscape** | End-to-end overview of household actors, segmented client zones, UniFi core, hosted platforms (k3s, NAS, HAOS, DMZ), UPS, and external cloud services. |
| `services_platform` | Element view | **2. Services Platform (k3s, NAS, HAOS & SSO)** | Detailed service topology: kube-vip/MetalLB VIPs, Traefik + Authentik forward-auth, Google OAuth brokering, dual AdGuard Home + `adguardhome-sync`, cert-manager, Longhorn, Immich, Jellyfin, Home Assistant, and monitoring/ntfy. |
| `network_segmentation` | Deployment view | **3. VLAN Segmentation & Deployment Map** | All 9 VLANs (`Mgmt`, `Servers`, `Trusted`, `Kids`, `Work`, `IoT`, `Media`, `Guest`, `DMZ`) and how physical hosts and k3s/NAS/HAOS workloads map onto them. |
| `physical_power` | Deployment view | **4. Physical Cabling, Office Trunk & UPS/PoE Power** | Physical switch/trunk topology, 2× Cat 6a office trunks, the UCG Ultra 1 GbE LAN inter-VLAN link, and how the UPS backs the 4× Pi 5s and APs via US-48 PoE. |
| `backups_pipeline` | Element view | **5. 3-2-1 Vendor-Diverse Backups & Kids Drive Pull** | Tier 1 NAS ZFS/sanoid, Tier 2 Cloudflare R2 (independent vendor), Tier 3 Google One / LLC Shared Drive, scheduled UniFi API/SCP backup pull, and the zero-inbound kids Drive-pull workflow. |
| `remote_and_games` | Element view | **6. Remote Access, Public Immich & Game Servers** | WireGuard VPN Server + split DNS, grey-cloud TCP 443 for `immich.<domain>`, Option A (Tailscale ACL) vs. Option B (DMZ UDP) for Luanti/Veloren, and the optional WireGuard-to-VPS edge proxy (`edgeVps`, tagged `#future`). |
| `flow_sso_login` | Dynamic sequence | **7. Flow: Whole-Home SSO Login** | Step-by-step sequence for a family member authenticating to `*.home.<domain>` via AdGuard DNS, Traefik forward-auth, Authentik, and Google OAuth2. |
| `flow_kids_save` | Dynamic sequence | **8. Flow: Kids School Laptop Zero-Inbound Save** | Step-by-step sequence showing how kids save schoolwork from unmanaged laptops to Google Drive → NAS `rclone` pull → Immich external library → parallel Tier 2/3 encrypted offsite backups. |
| `policy_matrix` | Deployment view | **9. Zone Firewall Policy — Allowed Flows** | The UCG Ultra zone-based-firewall allowlist rendered as tagged `#allowed-traffic` relationships (with `proto` metadata) between the 9 VLANs and WAN ingress/egress. Any flow not shown is denied. |

> **Drill-down views:** `"implicitViews": true` is enabled in `architecture/likec4.config.json`,
> so clicking any compound element (`networkCore`, `k3s`, `nas`, `haos`) in the LikeC4 viewer
> opens an auto-generated scoped view of its internals.

---

## Architecture summary

### 1. Physical topology & power domain (`physical_power`)

- **Core rack:** ISP static IPv4 uplink connects to the **UCG Ultra** (2.5 GbE WAN, 4× 1 GbE LAN),
  trunked at 1 GbE into the **US-48-500W PoE** switch (48× 1 GbE PoE+, 2× 10G SFP+, L2-only).
- **PoE-powered k3s cluster:** All **4× Raspberry Pi 5** nodes (`10.10.4.100–.103`) carry
  **1TB NVMe + PoE HATs** and draw power directly from the US-48 PoE.
- **UPS + NUT protection:** A single ~1500VA / 900W+ pure sine wave UPS powers the UCG Ultra,
  US-48-500W (and therefore all 4× PoE-powered Pis + UniFi APs), NAS NUC, and HAOS NUC.
  **NUT clients** on all 4 Pis, the NAS NUC, and the HAOS NUC trigger clean shutdowns before
  battery exhaustion to protect `etcd`, Longhorn, and ZFS.
- **Office-above-garage trunk:** Two Cat 6a runs (10G-capable cabling) feed a fanless UniFi
  managed PoE+ switch in the office closet (1G right-sized today due to the UCG Ultra's 1 GbE
  inter-VLAN ceiling; ready for 2.5G/10G upgrades later).

### 2. VLAN & Zone-Based Firewall segmentation (`network_segmentation`)

All inter-VLAN traffic is **deny-by-default** at the UCG Ultra:

| VLAN | Zone | Subnet | Policy Highlights |
|---|---|---|---|
| 1 (Default) | **Mgmt** | `10.10.5.0/24` | Untagged native management for UniFi gear; reachable only from admin IPs on Trusted (443/22) and narrow Servers monitoring/backup pulls. |
| 4 | **Servers** | `10.10.4.0/24` | 4× Pi 5 k3s nodes (`.100–.103`), kube-vip VIPs, NAS NUC, HAOS NUC. HA initiates control into IoT and Media. |
| 10 | **Trusted** | `10.10.10.0/24` | Personal phones, Fedora NUC desktops, Bazzite PC. Reaches Servers (53, 443, SMB/NFS), Media (casting/mDNS), and IoT (setup/Matter). |
| 15 | **Kids** | `10.10.15.0/24` | School-managed laptops (treated as unmanaged). AdGuard DNS (WAN 53/853 blocked) + WAN only by default (Option A); optional `443 → Traefik VIP` only with Option B. |
| 20 | **Work** | `10.10.20.0/24` | Corporate Fedora laptop only. **Strictly internet-only** with public DNS (`1.1.1.1`) — zero lateral access in either direction. |
| 30 | **IoT** | `10.10.30.0/24` | Appliances, plugs, bulbs, PoE lights. AdGuard DNS (WAN 53/853 blocked); cannot initiate local connections. |
| 40 | **Media** | `10.10.40.0/24` | Smart TVs & Android TV. AdGuard DNS (WAN 53/853 blocked) + `443 → Traefik VIP` (Jellyfin via Quick Connect) + mDNS casting from Trusted. |
| 50 | **Guest** | `10.10.50.0/24` | Captive portal, client isolation, rate-limited, public DNS, WAN-only. |
| 70 | **DMZ** | `10.10.70.0/24` | Isolated zone for optional public UDP game servers (`30000` / `14004`, Option B); zero access to internal VLANs. |

### 2.5. Zone-based firewall policy modeled in LikeC4 (`policy_matrix`)

Following LikeC4's deployment-model guidance for firewalls and allowed traffic:

- The UCG Ultra is modeled as a **`firewall` deployment node** (distinct from generic `hardware`).
- Every allow rule from the PLAN.md firewall matrix is a **deployment relationship tagged
  `#allowed-traffic`**, carrying a `proto` metadata key (e.g., `udp/tcp/53`, `tcp/443`, `tcp/445, tcp/2049`).
  Denied-by-default flows are deliberately not drawn — their absence *is* the policy.
- `deployment view policy_matrix` shows only the VLAN boundary nodes + `*.ispWan` and renders
  exclusively `#allowed-traffic` edges (`exclude * -> * where tag is not #allowed-traffic`), so the
  picture is the allowlist and nothing else. Kids/Guest/Work egress stays HTTPS-with-filtered-DNS only;
  Kids Option B and DMZ Option B are encoded inline with `proto` metadata.

### 3. Services, SSO & resilient DNS (`services_platform`, `flow_sso_login`)

- **Floating VIPs:** **kube-vip** (or MetalLB L2) provides stable `10.10.4.x` VIPs for Traefik
  and primary AdGuard Home.
- **Ingress & TLS:** **Traefik** serves all internal services at `*.home.<domain>` and public
  `immich.<domain>` using certs issued by **cert-manager** (Cloudflare DNS-01).
- **Whole-home SSO:** **Authentik** (`auth.home.<domain>`) acts as both local IdP (passkey-only
  admin accounts) and Google OAuth2 broker (published OAuth app, email allowlists enforced in
  Authentik enrollment flows). Native/plugin OIDC for Immich, Grafana, Jellyfin (Quick Connect
  on TVs), and Home Assistant (HACS `hass-oidc-auth`), plus Authentik's embedded forward-auth
  outpost for everything else.
- **Resilient DNS:** Primary **AdGuard Home** on k3s (`externalTrafficPolicy: Local` so client
  IPs are preserved for per-client rules) + secondary **AdGuard Home** on the HAOS NUC (survives
  k3s outages), kept identical by **`adguardhome-sync`**. Serves `*.home.<domain>` and split-DNS
  `immich.<domain> → Traefik VIP` on LAN and WireGuard.
- **Household AI Agents (Hermes Agent):** Isolated **one namespace, one pod, one Longhorn RWO
  PVC (`/opt/data`) per family member** (`hermes-<member>.home.<domain>`, internal-only via
  Traefik + Authentik OIDC/per-user policy). Every pod sets `automountServiceAccountToken: false`,
  uses a separate spend-capped OpenRouter/LLM API key, and enforces a per-namespace
  `NetworkPolicy` blocking all RFC1918 and link-local egress so an agent shell cannot pivot into
  internal LAN/cluster services.

### 4. Remote access, public Immich & game servers (`remote_and_games`)

- **WireGuard VPN Server on UCG Ultra** (not Teleport) pushes both AdGuard DNS IPs so remote
  family devices get full split DNS and `auth.home.<domain>` SSO.
- **Public Immich (`immich.<domain>`):** Grey-cloud Cloudflare A record + port-forward
  `TCP 443 → Traefik VIP`. Avoids Cloudflare free-tier's **100 MB request body limit** (which
  breaks large mobile video uploads), while split DNS keeps LAN/VPN uploads local without hairpinning.
- **Game servers (Luanti / Veloren):** Raw UDP cannot pass through HTTP proxies/SSO.
  Default to **Option A** (Tailscale ACL to `udp/30000`/`14004`, zero open ports); promote to
  **Option B** (DMZ VLAN 70 + grey-cloud `game.<domain>`) only if unauthenticated public
  discovery is desired.

### 5. Backups & kids' zero-inbound save pipeline (`backups_pipeline`, `flow_kids_save`)

- **3-2-1 with vendor diversity:**
  1. **Tier 1:** NAS NUC ZFS mirror + Sanoid snapshots + local `restic` repos (plus scheduled
     API/SCP pull of UniFi auto-backups).
  2. **Tier 2:** Encrypted `restic` to **Cloudflare R2** (independent vendor, bucket-scoped token).
  3. **Tier 3:** Encrypted `restic`/`rclone` to **Google One 5 TB** (family data) and/or **LLC
     Workspace Shared Drive** (LLC-scoped artifacts only).
- **Kids' Drive-pull write path:** Kids share a school Google Drive folder (`homeworks-backups`)
  with the family Google account → NAS `rclone sync` pulls into `/mnt/nas/kids/<child>/drive` →
  Immich external library auto-ingests → covered automatically by Tier 1/2/3 backups. Zero
  open ports and zero family credentials on school laptops.

### 6. Model file layout (`architecture/`)

```text
architecture/
├── likec4.config.json  # Project metadata, implicitViews, default styles
├── specification.c4    # Element/relationship/deployment kinds (incl. firewall), zone colors, #allowed-traffic & #future tags
├── model.c4            # Logical actors, devices, network core, k3s, NAS, HAOS, DMZ/Veloren hosts, optional WireGuard-to-VPS edge (edgeVps, #future)
├── deployment.c4       # Physical hosts, VLANs, Cat 6a office trunks, UPS/PoE power paths, firewall allowlist (#allowed-traffic + proto metadata)
└── views.c4            # 9 curated views (element, deployment, dynamic sequence)
```
