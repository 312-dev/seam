# Seam Plus: architecture (research and design)

Research date: 2026-11-28. Nothing built, no accounts created, nobody contacted.

Evidence tags used throughout:

- **[Doc]** stated in the cited official documentation, fetched today.
- **[Schema]** read from Railway's public GraphQL introspection or OIDC discovery document today
  (no login needed). Shows that an operation exists, not who is allowed to call it.
- **[Src]** read in the project's source code at HEAD today (mautrix repos, tailscale/tailscale,
  railwayapp/cli).
- **[Forum]** community post, not vendor documentation.
- **[Recalled]** from general knowledge, not re-fetched today.
- **[Inferred]** my reasoning. Each one has an experiment in section 7.

---

## 1. Overview

### 1.1 The shape in one paragraph

312.dev runs a small **control plane** on a Seam-only Cloudflare account. The customer's whole
**stack** (homeserver, database, bridges, and a `seam-agent`) runs in a Railway project in the
customer's own Railway account, billed by Railway. The control plane's job is narrow: sign the
customer in with Railway, create the project once, publish a signed catalogue of bridge versions,
and show status. Everything that touches messages, bridge sessions, Tailscale or secrets is done
inside the stack by `seam-agent`. Bridge traffic to WhatsApp, Google and the rest never leaves
Railway directly: each bridge is configured to use a SOCKS5 proxy served by the agent, and the agent
only forwards through an embedded Tailscale node whose exit node is a device the customer owns.

### 1.2 Diagram

```mermaid
flowchart LR
  subgraph CUST["Customer devices"]
    APP["Seam app (plain Matrix client)"]
    BROWSER["Browser: seam.312.dev"]
    EXIT["Exit node on their tailnet: Apple TV, router, NAS, PC, phone"]
  end

  subgraph CF["312.dev control plane (Seam-only Cloudflare account)"]
    SITE["Website + API Worker"]
    OAUTH["OAuth callback"]
    DO["Stack Durable Object: agent channel, job state"]
    WF["Workflows + Queues: provisioning, notices"]
    D1[("D1: accounts, stacks, health, encrypted tokens")]
    CAT["Signed catalogue (R2)"]
    ECHO["Egress echo endpoint"]
    PUSH["Seam push gateway Worker"]
  end

  subgraph RW["Customer's Railway project (their account, their bill)"]
    AGENT["seam-agent: tsnet node, gated SOCKS5, config renderer, health, updater"]
    HS["Homeserver: tuwunel + volume"]
    PG[("Postgres + volume")]
    B1["mautrix-whatsapp"]
    B2["mautrix-gmessages"]
    B3["mautrix-signal"]
    B4["more bridges"]
  end

  RAILAPI["Railway OAuth + GraphQL API"]
  TS["Tailscale coordination + DERP"]
  NETS["WhatsApp, Google, Meta, Signal, ..."]

  BROWSER --> SITE
  SITE --> OAUTH --> RAILAPI
  WF --> RAILAPI
  AGENT -- "outbound WebSocket: health, commands" --> DO
  AGENT -- "pull signed catalogue" --> CAT
  AGENT -- "project token: deploy, roll back" --> RAILAPI
  APP -- "Matrix client-server API (HTTPS)" --> HS
  HS -- "event_id_only push" --> PUSH
  HS <--> B1 & B2 & B3 & B4
  B1 & B2 & B3 & B4 -- "SOCKS5 over Railway private network" --> AGENT
  B1 & B2 & B3 & B4 --> PG
  AGENT -- "WireGuard via tailnet" --> EXIT --> NETS
  AGENT -. "probe through exit node" .-> ECHO
  AGENT --- TS
```

### 1.3 The five decisions that shape everything else

1. **Tailscale runs in userspace inside the agent, as a library (tsnet).** Railway containers have
   no `/dev/net/tun` and no `NET_ADMIN` [Forum, several threads], so there is no kernel tunnel and no
   iptables. tsnet documents exit-node use for its own dials [Src].
2. **The kill switch is a gate in the agent's proxy, not a firewall.** Bridges are given only a
   proxy to reach the outside. mautrix's bridgev2 refuses to start if a proxy is configured and the
   network connector cannot honour it [Src], which is the fail-closed property we need.
3. **Updates are pulled by the agent from a signed catalogue.** The control plane publishes; it does
   not push into customer projects. A compromised control plane cannot ship an arbitrary image
   without also holding the offline signing key.
4. **The control plane aims to keep no Railway write token after provisioning.** The agent holds a
   project-scoped Railway token that lives in the customer's own project. This depends on three
   unverified API permissions (section 7); the fallback is an encrypted refresh token.
5. **Bridge login happens in Seam, with the bridge bot.** QR codes, phone codes and cookies never
   pass through 312.dev.

### 1.4 The three findings that could change the plan

- **Railway's Acceptable Use Policy** prohibits "running bots or scrapers that violate applicable
  terms of service" and "operating proxies or anonymization services", and says to "ask us before
  deploying" when unsure [Doc]. Unofficial-client bridges plausibly fall under the first. This is
  the largest platform risk and needs an answer from Railway before any build.
- **Google Messages and Signal bridges have no proxy support at HEAD** [Src]. Without TUN there is
  no transparent way to force their traffic through the exit node. They need a small patch
  (carried or upstreamed) before they can ship under the egress rule.
- **Whether an API template deploy earns the kickback is not documented.** The documented, safe
  path is the customer clicking the template's deploy button.

---

## 2. Component design

### 2.1 Sign in with Railway

**Flow** (authorization code + PKCE, confidential web client):

| Step | Detail | Evidence |
|---|---|---|
| Discovery | `https://backboard.railway.com/oauth/.well-known/openid-configuration` | [Doc] |
| Authorize | `GET https://backboard.railway.com/oauth/auth` with `response_type=code`, `client_id`, `redirect_uri` (exact match), `scope`, `state`, `code_challenge` (S256), `prompt=consent` | [Doc] |
| Token | `POST https://backboard.railway.com/oauth/token`, `client_secret_basic` or `client_secret_post`; returns `access_token`, `id_token` (ES256), `expires_in: 3600`, `scope` | [Doc], [Schema] |
| Userinfo | `GET https://backboard.railway.com/oauth/me` returns `sub`, `email`, `name`, `picture` | [Doc] |
| JWKS | `https://backboard.railway.com/oauth/jwks` | [Schema] |
| PAR | `POST /oauth/request` returns a `request_uri`; keeps parameters out of browser history | [Doc] |
| API | `https://backboard.railway.com/graphql/v2`, `Authorization: Bearer <access token>` | [Doc] |

**Scopes.**

- `openid` is required and gives the stable `sub`. `email`, `profile` add claims. [Doc]
- `offline_access` issues refresh tokens, and only takes effect together with `prompt=consent`. [Doc]
- `workspace:viewer|member|admin` grant that role on the workspaces the user ticks on the consent
  screen. Workspace scopes also require `email` and `profile`. [Doc]
- `project:viewer|member` grant that role on the projects the user ticks. [Doc]
- The requested scope is a ceiling: the token never exceeds the user's real role. [Doc]
- The discovery document also lists `project:admin`, `notifications` and `ssh_keys`, which the docs
  pages do not describe. [Schema] Treat as undocumented.
- Discovery also advertises the device-code grant, token exchange and dynamic client registration
  (`POST /oauth/register`, rate limited). [Schema], [Doc]

**Consent.** The screen names the app and the permissions, and the user picks which workspaces or
projects to share. A returning user may be auto-approved with no screen, "even when they want to
change which resources they share", unless `prompt=consent` is sent. [Doc]

**Token lifetimes.** Access tokens last 1 hour and are opaque. Each new refresh token has a fresh
1-year life. Refresh tokens rotate: every refresh response carries a `refresh_token` that "may
initially match the previous value but will eventually be new"; using an old rotated token fails and
forces re-authentication. At most 100 refresh tokens per user authorization; the oldest are revoked
beyond that. [Doc]

Design consequence: refreshes for one customer must be serialised (one Durable Object per stack does
the refresh and stores the new token before anything else uses it), or a race loses the token.

**Can a `workspace:member` token create a project and deploy a template?**

- The operations exist: `projectCreate(input: {name, workspaceId, ...})`, and
  `templateDeployV2(input: {templateId!, serializedConfig!, projectId, environmentId, workspaceId,
  stageOnly})` returning `{projectId, workflowId}`. [Schema]
- Railway's own CLI deploys templates this way: it queries `template(code) { id serializedConfig }`
  and calls `templateDeployV2`. [Src: railwayapp/cli `src/commands/deploy.rs`]
- The docs say a scoped token "can do what a user with that role could do in the dashboard or API".
  [Doc] A workspace member can create projects in the dashboard, so this should work. **[Inferred]**
  The OAuth pages only show read queries; no page states it for mutations.
- Also present: `serviceCreate` (with `source.image`, `variables`, and `templateId` +
  `templateServiceId`), `serviceInstanceUpdate` (including `source.image`, `healthcheckType`
  HTTP/TCP/EXEC, `restartPolicyType`, `region`, `ipv6EgressEnabled`, `preDeployCommand`),
  `serviceInstanceDeployV2`, `serviceInstanceRedeploy`, `deploymentRollback`, `deploymentRestart`,
  `variableUpsert`, `variableCollectionUpsert` (`skipDeploys`), `volumeCreate`,
  `volumeInstanceBackupCreate|Restore|ScheduleUpdate`, `serviceDomainCreate`, `customDomainCreate`,
  `serviceInstanceLimitsUpdate` (`memoryGB`, `vCPUs`), `projectTokenCreate`,
  `notificationRuleCreate`. [Schema]

**Does an API deploy count for the kickback?** Not documented. The kickback page says a kickback
applies when a published template is "deployed into other users' projects", and is computed from
"the proportional resource usage cost of your template's services". [Doc] `templateDeployV2` carries
the `templateId`, and `serviceCreate` can attach a `templateId`/`templateServiceId`, so attribution
is plausibly by template identity, not by how the deploy was triggered. **[Inferred]**

**Kickback terms** [Doc]: 15% of usage, plus 10% for answering users in the Template Queue (25%
total; a template with no questions gets the full 25%). The template must be published to the
marketplace, original, and within the Fair Use Policy and Terms. Earnings default to Railway
credits; cash through Stripe Connect in $100 to $10,000 withdrawals.

**Can new users sign up inside the flow?** Not documented for third-party apps. Railway's CLI source
says it "uses a single OAuth flow for both sign-in and sign-up" and that this is "handled entirely
server-side" [Src], and `railway.com/auth.md` says `railway login` "both signs in an existing user
and creates a new account". [Doc] So the authorize endpoint probably offers sign-up. **[Inferred]**
A brand-new account still has to pick a paid plan before the stack fits (section 2.3).

**API rate limits** [Doc]: Free 100 requests/hour; Hobby 1,000/hour and 10/second; Pro 10,000/hour
and 50/second. Headers `X-RateLimit-Limit|Remaining|Reset`, `Retry-After`. Whether the bucket is per
token, per user or per workspace is not stated. Design for the worst case: no polling of Railway by
the control plane (the agent reports health; Railway webhooks report deploy status).

**Two provisioning paths.** Build path B first because every step is documented; move to A once the
experiments pass.

| | Path A: API deploy | Path B: deploy button, then sign in |
|---|---|---|
| Customer steps | One consent screen | Click "Deploy on Railway", then sign in and tick the new project |
| Scopes | `openid email profile offline_access workspace:member` | `openid email profile offline_access project:member` (one project) |
| Kickback | Unverified | Documented |
| Power granted to 312.dev | Whole workspace (member) | One project |
| Sign-up, plan choice | Our flow has to detect and guide | Railway's own UI does it |

### 2.2 Railway as the runtime

**Networking facts.**

- Private network: every service in an environment is on an encrypted WireGuard mesh, reachable at
  `<service>.railway.internal`; TCP and UDP both work; projects and environments are isolated from
  each other; private traffic is not billed as egress. Environments created after 2025-10-16
  resolve to IPv4 and IPv6, older ones IPv6 only. [Doc]
- Outbound IPv6 is opt-in per service (`ipv6EgressEnabled`). [Doc], [Schema]
- Static outbound IPs are Pro only; SMTP is blocked below Pro. [Doc] Neither matters here.
- No `/dev/net/tun`, no `NET_ADMIN`, no privileged mode: a feature request from 2026-03 is "under
  review" with no staff answer, a Pro user's `mknod /dev/net/tun` failed, and template authors work
  around it with userspace builds. [Forum] Railway's docs do not state the runtime's capability set
  at all. Treat TUN and iptables as unavailable.
- One poster in that request reports Tailscale's userspace stack on Railway is "fundamentally broken
  for HTTP responses >4KB". [Forum] One report, unconfirmed, but it is a direct threat to this
  design and is experiment E2.
- Limited Trial accounts have restricted outbound networking and ports. [Doc]

**Platform facts.**

- Regions: `us-west2`, `us-east4-eqdc4a`, `europe-west4-drams3a`, `asia-southeast1-eqsg3a`. A
  volume follows its service's region; moving it means a migration with downtime. [Doc]
- Volumes: one per service; no replicas with a volume; redeploying a volume-backed service causes
  brief downtime even with a healthcheck; 3,000 IOPS; default size 5 GB on Hobby, 50 GB on Pro;
  volumes per project 10 on Hobby, 20 on Pro; live resize on Hobby and Pro; non-root images may need
  `RAILWAY_RUN_UID=0`. [Doc]
- Backups: daily (kept 6 days), weekly (27 days), monthly (89 days), manual; incremental, billed at
  volume rates; restore creates a new volume and a staged change. [Doc] Which plans include them is
  not stated on the backups page; the auto-update page implies Pro.
- Healthchecks run at deploy time only: "Railway does not monitor the healthcheck endpoint after
  the deployment has gone live". The previous deployment stays active until the new one passes.
  [Doc] Ongoing health is therefore the agent's job.
- Webhooks: deployment status changes, volume usage alerts, CPU/RAM alerts; JSON POST with `type`,
  `details`, `resource`, `severity`, `timestamp`; creatable through the notification-rule mutations.
  [Doc]
- Railway has its own Docker image auto-update: Docker Hub and GHCR only; semver tags (patch, or
  minor and patch) or re-pushed non-semver tags; maintenance windows (weekends, 02:00 to 06:00 UTC,
  anytime, custom); a volume backup before each update on Pro; detection cached "up to a few
  hours". [Doc] Useful as a fallback, not as the main mechanism (no staged rollout, no health gate).
- Template updates do not propagate to Docker-image services: "there is no mechanism to check
  Docker images for updates" for deployed templates. [Doc] So updating is ours to build.

**Acceptable use.** The AUP's "other abuse of the platform" list includes "cryptocurrency mining",
"torrenting", "operating proxies or anonymization services", "running bots or scrapers that violate
applicable terms of service", "reselling compute resources" and "evading usage or billing limits".
[Doc] It says nothing about long-running workloads, Matrix servers or VPN clients. Reading:

- An always-on homeserver is ordinary use.
- The agent's SOCKS5 listener is reachable only on the project's private network and serves only
  the customer's own bridges. That is not "operating a proxy service" in any normal sense, but the
  wording is broad. [Inferred]
- Bridges log in to third-party networks with unofficial clients, which those networks' terms
  generally forbid. A reviewer could call that "bots ... that violate applicable terms of service".
  [Inferred] Railway may delist the template (ending kickbacks) or suspend customer projects.

### 2.3 Cost of an always-on stack

Prices [Doc]: RAM $10 per GB-month, CPU $20 per vCPU-month, volume $0.15 per GB-month, egress $0.05
per GB. Hobby is $5/month and includes $5 of usage; Pro is $20 and includes $20. Free (0.5 GB RAM
per service, 1 volume of 0.5 GB, services sleep) and Trial cannot hold the stack. **Hobby is the
minimum plan.**

Memory figures below are my estimates, not measurements [Inferred]; experiment E7 replaces them.

| Service | RAM (est.) | CPU avg (est.) | Volume |
|---|---|---|---|
| tuwunel (RocksDB cache capped) | 150 to 250 MB | 0.02 vCPU | 2 GB |
| Postgres (bridges' data) | 80 to 150 MB | 0.01 | 2 GB |
| seam-agent (tsnet + proxy) | 60 to 100 MB | 0.01 | 0.5 GB |
| 4 mautrix bridges at 50 to 100 MB | 200 to 400 MB | 0.03 | none |
| **Total** | **0.5 to 0.9 GB** | **about 0.07** | **4.5 GB** |

| Line | Low | High |
|---|---|---|
| RAM | $5.00 | $9.00 |
| CPU | $1.00 | $2.00 |
| Volumes | $0.70 | $0.70 |
| Egress (2 to 10 GB; all bridge traffic leaves Railway toward the exit node) | $0.10 | $0.50 |
| **Usage** | **$6.80** | **$12.20** |
| Customer pays (Hobby: $5 covers the first $5 of usage) | about $7 | about $12 |
| 312.dev kickback at 15% to 25% of usage | $1.00 | $3.05 |

The kickback is thin: about $1 to $3 per customer per month. Whether usage paid from the plan's
included credit counts toward the kickback is not documented.

### 2.4 Tailscale inside the stack

**Where it runs.** In `seam-agent`, as an embedded tsnet node (Go library), not as a `tailscaled`
sidecar per bridge. One tailnet device per customer, one place that owns the exit-node preference.

**What is confirmed.**

- Userspace mode exists for exactly this case: no `/dev/net/tun`; `tailscaled` acts as a SOCKS5 or
  HTTP proxy for other processes (`--tun=userspace-networking --socks5-server=... 
  --outbound-http-proxy-listen=...`). It needs no `NET_ADMIN`. [Doc]
- "SOCKS5/HTTP proxies now allow connecting via subnet routers & exit nodes when run in
  userspace-networking mode" (Tailscale 1.20 release notes). [Doc]
- tsnet documents it directly: set `ExitNodeID` through `Server.LocalClient().EditPrefs`, then
  "Dials of addresses outside the tailnet then go through the exit node." tsnet also has
  `Server.Loopback()`, a built-in SOCKS5 listener. [Src: `tsnet/tsnet.go`]
- Tailscale's SOCKS5 server implements UDP associate. [Src: `net/socks5/socks5.go`]
- Name resolution for user dials uses the tailnet DNS configuration first, then the exit node's DoH
  proxy when one is active, then the host resolver. [Src: `net/tsdial/tsdial.go`]
- Userspace exit routing is layer 4: TCP and UDP only, connections are re-originated, ping is the
  only ICMP. [Doc] Fine for bridges.

**Login-link capture.**

- `tailscale up --json` prints two JSON blocks: first `{"AuthURL": "https://login.tailscale.com/a/...",
  "QR": "data:image/png;base64,...", "BackendState": "NeedsLogin"}`, then `{"BackendState":
  "Running"}` once someone visits the URL. `BackendState` can also be `NeedsMachineAuth`. The docs
  warn the JSON "format is subject to change". [Src: `cmd/tailscale/cli/up.go`], [Doc]
- With tsnet the agent does the same through the LocalAPI client: start an interactive login, read
  the auth URL from the status or the IPN notification stream, and watch the backend state.
  [Src, same mechanism the CLI uses] [Inferred for the exact tsnet call sequence]
- The agent sends the URL to the control plane only for the signed-in owner's session, and it is
  shown once. Treat it as sensitive: whoever approves it joins the stack to *their* tailnet, and
  could then be the stack's exit node.

**After joining.**

- The node is a user-owned device with the customer's tailnet access. The agent enforces isolation
  itself: its proxy refuses any destination in `100.64.0.0/10`, `fd7a:115c:a1e0::/48`, RFC 1918,
  link-local and `*.railway.internal`; it never calls `Listen`, and sets shields-up, so nothing on
  the tailnet can connect in. Only the agent process can reach the tailnet at all; bridges cannot.
- Key expiry: 180 days by default, 1 to 180 configurable; on expiry connections stop; the fix is a
  re-auth or "Disable Key Expiry" on the device in the Machines page. [Doc] The agent reads its own
  key expiry from status, warns 14 and 3 days ahead through the Seam Plus bot and by email, and
  offers a fresh login link.
- Device approval: `NeedsMachineAuth` means an admin must approve the device. The agent shows a link
  to the Machines page and waits.
- Tailnet Lock: a new node shows "Locked out" until signed with `tailscale lock sign nodekey:<key>`
  from a signing device; `tailscale lock status` on the locked node prints the exact command. [Doc]
  The agent reads the lock status through the LocalAPI and shows that command. [Inferred: the JSON
  form is not documented]
- Exit nodes: a device advertises ("Run as exit node" in the apps, `--advertise-exit-node` on
  Linux) and is then allowed under Machines > Edit route settings > "Use as exit node". By default
  any tailnet user may use it; a custom policy must grant `autogroup:internet`. [Doc] The agent lists
  peers offering an exit node from its own status and the customer orders them.

**How bridge traffic reaches the exit node.** Each bridge is a separate Railway service, so the
proxy listens on the private network (`seam-agent.railway.internal:1080`), with a per-bridge
username and password so the agent can attribute and police traffic per bridge.

Proxy support per bridge, read from source at HEAD on 2026-11-27 [Src]:

| Bridge | How it takes a proxy | Notes |
|---|---|---|
| mautrix-whatsapp | Generic bridgev2 `proxy.url` / `proxy.lookup_url` | Covers pre-login, websocket and media clients. Keep `proxy_only_login: false`. |
| mautrix-meta (Messenger, Instagram) | Generic `proxy` | Set `proxy_media: true` and `proxy_e2ee: true`; both default to false. |
| mautrix-twitter | Generic `proxy` | Calls `RequireProxy()`. |
| mautrix-telegram | Its own `network.proxy` (`type: socks5`, `address`, credentials) | Used for the MTProto dialer and resolver. |
| mautrix-discord (legacy, not bridgev2) | `bridge.proxy` URL | |
| mautrix-linkedin | `HTTP_PROXY` / `HTTPS_PROXY` env (`http.ProxyFromEnvironment`) | No generic proxy interface, so no refuse-to-start guard. |
| mautrix-slack | Env proxy seen in one media client only | Needs a closer read before listing. |
| **mautrix-gmessages** | **None** | Builds clients from shared settings with no proxy set. |
| **mautrix-signal** | **None** | Custom transport with Signal's CA, no proxy field. |

The generic mechanism [Src: `bridgev2/proxy.go`, `bridgev2/networkinterface.go`, `bridge.go`]:

- Top-level config `proxy: { url, lookup_url }`. `url` accepts `socks5://`, `socks5h://`, `http://`.
- `lookup_url` makes the bridge `GET <lookup_url>?reason=login|connect` and expect
  `{"proxy_url": "..."}`; any non-2xx or an empty value is an error and the connection is not made.
- A connector opts in by implementing `ProxyingNetwork`. "The bridge refuses to start if a proxy is
  configured and the network connector doesn't implement this, so that traffic isn't silently sent
  without the proxy."

For Google Messages and Signal the options are: a roughly ten-line patch each (call
`settings.WithProxy(...)` where the HTTP clients are compiled and implement `SupportsProxy()`),
carried in Seam's own image builds and offered upstream; or wait for upstream. Environment variables
do not work for them: their transports never set `Proxy`. [Src] `LD_PRELOAD` tricks do not work on
Go binaries.

**The kill switch without iptables.** Four layers, strongest first:

1. **Gate at the proxy (always on).** The agent's SOCKS5 server only dials when the egress state is
   `ARMED`: exit node preference set, that peer online, and a probe through it has passed within
   the last 90 seconds. In any other state it refuses new connections and closes existing ones, so
   bridges drop to "transient disconnect" and retry. The agent serves `lookup_url` too, and answers
   503 while disarmed, so proxy-aware bridges do not even attempt a connection.
2. **The probe.** Through the exit node, the agent fetches the control plane's echo endpoint, which
   returns the observed IP and ASN (Cloudflare Workers expose the client ASN on the request
   [Recalled]). It fails if the IP equals the stack's own direct Railway egress IP or the ASN is a
   known hosting network. This is the VPN-coexistence document's rule: measure the egress, do not
   trust configuration.
3. **Refuse-to-start (bridgev2 generic proxy).** A bridge without proxy support cannot be started
   with a proxy configured, so a catalogue mistake fails loudly instead of leaking.
4. **Leak audit.** Railway exposes `networkFlowLogs` per service with `direction`, `dstAddr`,
   `dstPort` and `peerKind` (service, internet, DNS). [Schema] A bridge service should show zero
   egress flows with peer kind "internet". The agent checks this on a schedule and pauses the
   bridge and alerts if it ever sees one. Plan availability and retention are unknown.

One leak path to close in code: in userspace mode Tailscale dials non-tailnet addresses straight
from the host when no exit node route is installed [Src: the dialer only uses netstack for peers and
installed routes]. So "exit node cleared" would turn the embedded node into a direct dialer. The
agent's gate exists for exactly this; it must check the preference immediately before each dial and
subscribe to preference changes. A stronger option, if Railway allows unprivileged user namespaces
(unknown), is to run each bridge in an empty network namespace whose only way out is a relay to the
proxy; that would be a real network-level kill switch. Experiment E1 settles whether it is possible.

**Health-checking and failover.**

- Signals: the peer's online flag in the netmap (lags), a Tailscale ping to the exit node (liveness
  and latency), and the end-to-end probe every 60 seconds and on every netmap change.
- Failover follows the customer's order. Switching closes all proxied connections first, so no
  connection straddles two exit IPs.
- Hysteresis, because a hopping egress IP is itself suspicious to the bridged networks: stay on a
  fallback at least 10 minutes, return to the primary only after it has been healthy 5 minutes, at
  most 4 switches per hour, then hold and alert. A phone as exit node goes last in the order.
- No reachable exit node: state `PAUSED`, bridges idle, one notice explains what resumes them.

### 2.5 Homeserver

| | tuwunel | conduwuit | Synapse | Dendrite |
|---|---|---|---|---|
| Status | Active; "official successor to conduwuit"; 1.9.1 in 2026-09 (release listing seen in search results, not opened) | Archived in 2025 [Recalled] | Reference server, active | Maintenance mode [Recalled] |
| Footprint | One Rust binary, embedded RocksDB, no separate DB | Same family | Python plus Postgres; several hundred MB and up [Recalled] | Go plus Postgres |
| Appservices | Registration by admin command (immediate), config file, or `appservice_dir`; `receive_ephemeral`; `device_management` (MSC4190); `msc3202_transaction_extensions` with to-device [Doc] | Similar, frozen | Everything, the reference for mautrix docs [Doc] | Basic [Recalled] |
| Websocket appservices | Not a homeserver feature anywhere open: the mautrix config says the server side is "only implemented by mautrix-wsproxy, mautrix-asmux (deprecated), and hungryserv (proprietary)" [Src] | same | same | same |
| Media | Local directory provider by default; S3 storage providers configurable [Doc] | Local | Local or S3 module | Local |
| Federation | `federation.enable`; turning it off after install is discouraged [Doc] | | | |
| Push | Standard HTTP pushers; `push.notification_path` default `/_matrix/push/v1/notify` [Doc] | | | |
| Backups | Online RocksDB backup via `database.backup.path` and `database.backup.keep` [Doc] | | pg_dump | pg_dump |
| Outbound proxy | `[global.proxy]`, or `HTTP_PROXY`/`ALL_PROXY` env [Doc] | | | |

**Choice: tuwunel.** It is the only maintained option that is light enough to bill a customer a few
dollars a month, and its appservice surface covers what bridgev2 needs. conduwuit is dead upstream;
Dendrite is not being developed; Synapse roughly doubles the bill and needs its own Postgres tuning.
The cost of the choice, already recorded in `embedded-bridges.md`: there is no migration path from a
tuwunel database to Synapse, so this is a long-term commitment per customer.

Settings for a single-customer server:

- **Websocket appservices are not needed.** Homeserver and bridges share the private network, so the
  ordinary HTTP push from homeserver to `http://bridge-<name>.railway.internal:<port>` works.
- **Memory.** The RocksDB cache defaults to 128 MB + 64 MB per CPU core [Doc]; cap
  `rocksdb.cache_capacity_mb` and lower `cache.capacity_modifier` for a one-user server.
- **Federation: off by default, chosen at setup.** A bridge inbox does not need it, it adds memory,
  CPU and attack surface, and tuwunel discourages flipping it later. Offer "enable federation" as an
  explicit setup option for people who want this to be their main Matrix account. Seam is
  multi-account, so a customer can keep a federated account elsewhere.
- **Registration off**; the agent creates the owner account, the Seam Plus bot and the notices room.
- **E2EE.** Rooms can be encrypted between Seam and the bridge (end-to-bridge encryption). mautrix
  documents this for Synapse only [Doc]; tuwunel documents the two building blocks, MSC4190 device
  management and MSC3202 with to-device delivery [Doc]. Whether they work together with bridgev2 is
  experiment E7. If it passes, turn it on by default (`encryption.allow`, `default`, `msc4190`).
  Either way the bridge sees plaintext; this protects the homeserver database and gives Seam's
  `event_id_only` pushes nothing readable.
- **Media.** Hobby volumes default to 5 GB [Doc], and bridged media fills that. Options in order:
  an S3 storage provider pointed at a Railway bucket in the same project; a retention job run by the
  agent; later, bridgev2 `direct_media` for connectors that support it.
- **Push.** The owner's Seam app registers an `event_id_only` pusher at the Seam push gateway
  (`SEAM_PUSH_GATEWAY_URL` in the app; a Cloudflare Worker, not yet deployed; Firebase for Play,
  APNs for iOS). The homeserver calls it directly from Railway. That is a datacenter IP talking to
  312.dev, which the egress rule does not cover. The gateway sees room ids, event ids and unread
  counts, never content.
- **Server name and reachability.** The Seam app needs public HTTPS to the homeserver, so it gets a
  Railway domain. A Matrix server name can never change, so do not use the generated
  `*.up.railway.app` name as the server name if migration matters. Recommended: a 312.dev-issued
  hostname on a dedicated Seam Plus domain, DNS-only CNAME to Railway (312.dev never terminates
  TLS), or the customer's own domain. Free plan has no custom domains [Doc]; Hobby limits unverified.
- **Backups.** Nightly `database.backup` to the volume plus Railway volume backups where the plan
  has them; "export everything" (section 6) for off-platform copies.

### 2.6 Bridge catalogue

One manifest per bridge, in a Seam-only Git repository, compiled into a signed catalogue.

```yaml
id: whatsapp
name: WhatsApp
upstream: https://github.com/mautrix/whatsapp
kind: bridgev2                     # bridgev2 | legacy
channels:
  stable: { version: "v26.11", image: "ghcr.io/<seam-org>/bridge-whatsapp@sha256:..." }
  beta:   { version: "v26.12-rc1", image: "ghcr.io/<seam-org>/bridge-whatsapp@sha256:..." }
resources: { memory_mb: 96, memory_limit_mb: 384, cpu: 0.25, volume: none }
database: { engine: postgres, per_bridge_role: true }
appservice:
  id: whatsapp
  bot_localpart: whatsappbot
  user_namespace: "@whatsapp_.*"
  port: 29318
  ephemeral_events: true
  msc4190: true
egress:
  policy: exit_required            # exit_required | exit_preferred | direct_allowed
  mechanism: bridgev2_proxy        # bridgev2_proxy | network_config | env | unsupported
  forced_keys:                     # the agent re-asserts these after every merge
    proxy.lookup_url: "{{agent}}/v1/egress/lookup?bridge=whatsapp"
    network.proxy_only_login: false
login:
  where: in_seam                   # in_seam (bridge bot) | website (provisioning API, later)
  flows:
    - { id: qr, label: "Scan a QR code", needs: [phone_camera] }
    - { id: phone, label: "Pairing code", needs: [phone_number] }
  note: "Keep the phone online at least once every 14 days."
settings:                          # the guided UI: simple toggles
  - { key: backfill, path: backfill.enabled, type: bool, default: true, label: "Import recent history" }
  - { key: history_days, path: network.history_sync.max_initial_conversations, type: int, default: 50 }
  - { key: status_broadcasts, path: network.enable_status_broadcast, type: bool, default: false }
raw_yaml: { allowed: true, locked_paths: [homeserver, appservice, database, proxy, provisioning.shared_secret] }
health:
  status_endpoint: true            # bridge posts state changes to the agent
  connected_states: [CONNECTED, BACKFILLING]
update:
  db_migration: forward_only
  min_upgrade_from: "v0.12.0"
  changelog_url: https://github.com/mautrix/whatsapp/releases
```

Version strings, digests and the `settings` paths above are illustrative; the real paths come from
each bridge's example config at the pinned version.

**Config layering.** Catalogue base for that version, then guided settings, then the customer's raw
YAML overlay, then the forced keys (homeserver address, appservice tokens, database URI, proxy,
provisioning secret). The raw editor can change anything except the locked paths; an edit to a
locked path is rejected with the reason. Every apply keeps the last known good config, and a crash
loop after an apply reverts to it automatically.

**Getting config into a bridge.** Railway has no shared files between services. The bridge's start
command fetches its rendered config from the agent over the private network with a per-bridge
bootstrap secret, then runs the bridge with config self-update disabled. The upstream images already
have a shell and `wget`, so no custom image is needed for bridges that have proxy support [Inferred].
bridgev2 also has an `env_config_prefix` option [Src] as an alternative.

**Login steps** [Src: each connector's login flows]:

| Bridge | Flows | In Seam (bridge bot) |
|---|---|---|
| WhatsApp | QR; phone-number pairing code | QR arrives as an image in the bot DM |
| Google Messages | QR; Google account pairing with emoji confirmation | QR or emoji prompt in the DM |
| Signal | QR (linked device) | QR in the DM |
| Messenger / Instagram | Browser cookies; credential and two-factor steps | Paste cookies to the bot |
| Telegram | Phone number then code (and password); QR | Typed in the DM |
| LinkedIn | Cookies and headers; or username and password with a code | Typed or pasted in the DM |
| Discord (legacy) | QR or token | QR in the DM |

Default: all logins in Seam, in the bot DM. The website only says "open Seam and message
@whatsappbot". Later, Seam can render the same flows natively through the bridgev2 provisioning API
(`/_matrix/provision/v3/login/flows`, `.../login/start/{flowID}`, `.../login/step/...`), which
accepts the user's own Matrix access token (`allow_matrix_auth: true`) [Src]. Still no 312.dev in
the path.

**Adding a bridge.**
1. Customer picks it in the dashboard; the control plane tells the agent.
2. The agent creates a Postgres role and database, generates `as_token`, `hs_token`, the
   provisioning secret and the proxy credentials, and renders config and registration.
3. The agent registers the appservice with tuwunel by admin command, which takes effect immediately
   and replaces an existing registration with the same id [Doc].
4. The service is created in Railway from the pinned image (`serviceCreate` with `source.image`,
   and `templateId`/`templateServiceId` so usage stays attributed to the template [Inferred]).
5. The bridge starts, the agent waits for an appservice ping and a first status report, then the
   Seam Plus bot invites the customer to the bridge bot.

**Removing a bridge.** Ask whether to log out of the network first (recommended, removes the linked
device on the remote side); stop the service; unregister the appservice; optionally drop the
database and delete the ghost rooms; delete the Railway service.

**Secrets per bridge.** All generated and stored inside the stack by the agent, encrypted at rest
with a key held in a Railway variable on the agent service. None are sent to the control plane.
Remote-network sessions (WhatsApp keys, cookies, Signal identity) live only in the bridge database.

### 2.7 Auto-updates

**Principles.** Images pinned by digest, mirrored to a Seam-owned GHCR organisation. Agents pull a
signed catalogue; nothing is pushed. Every update is health-gated and reversible where the database
allows.

| Concern | Design |
|---|---|
| Channels | `stable` and `beta` per stack, overridable per bridge. |
| Pinning | `image@sha256:...` in the catalogue. Whether Railway's `source.image` accepts a digest reference is unverified (E6); fallback is an immutable per-release tag. |
| Signing | The catalogue is signed with a key that never lives on Cloudflare (CI with a hardware-backed or broker-held key). The agent has the public key built in and rejects anything else. |
| Staged rollout | Rings: 0 = 312.dev's own canary stacks; 1 = beta channel; 2 = stable at 5%, 25%, 100%. The catalogue carries the percentage; an agent is in the cohort when `hash(stack_id, release_id) mod 100 < pct`. Bake time between steps; the control plane halts the release automatically when the failure or rollback rate reported by agents crosses a threshold. |
| Update windows | Customer-chosen local window, default 03:00 to 05:00. Security-flagged releases may ignore the window but never an explicit pin. |
| Pre-flight | Egress armed or bridge already paused; a database dump of that bridge's Postgres database; for the homeserver, a RocksDB backup; note the current deployment id. |
| Apply | The agent, using its project token, sets the new image and triggers a deploy (`serviceInstanceUpdate`, `serviceInstanceDeployV2`). |
| Health gate | Within 5 minutes: Railway deployment status `SUCCESS`, appservice ping OK, and each logged-in user back to a connected bridge state. Deployment statuses include `CRASHED`, `FAILED`, `SUCCESS` [Schema]. |
| Rollback | `deploymentRollback(id)` to the recorded deployment [Schema]. mautrix database migrations are forward-only, so if the new version migrated the schema the agent also restores the pre-flight dump. Messages that arrived in between are re-fetched by the bridge's own backfill where the network supports it. |
| Migrations | The manifest states `forward_only` or `compatible` and a minimum version to upgrade from; the agent steps through intermediate versions when needed. Homeserver updates use a slower ring schedule and are never automatic across a version flagged as a format change. |
| Changelog | Each release has customer-facing notes. The Seam Plus bot posts "scheduled for tonight" and "updated" notices in Seam; the dashboard shows history per service. |
| Opt-out | Per stack or per bridge: pause for N days, pin a version, or manual only. Pinned bridges get a warning when the network is known to reject old clients (WhatsApp does this on a schedule of weeks to months [Recalled]). |
| The agent itself | Updated the same way by its own previous version, with Railway's deploy-time healthcheck as the gate: a new agent that fails its healthcheck never replaces the old one [Doc]. Keep the agent's state in Postgres so it has no volume and the swap has no downtime [Inferred]. Railway's built-in image auto-update is the fallback if the agent can no longer update itself. |

### 2.8 The control plane (Seam-only Cloudflare account)

| Piece | Cloudflare product | Holds |
|---|---|---|
| Website and dashboard | Workers static assets | Nothing. |
| API and OAuth callback | Worker | Session cookies (HttpOnly, SameSite=Lax), PKCE verifiers and state in a short-lived store. |
| Account and stack records | D1 | Railway `sub`, email, name; stack id; Railway project, environment and service ids; channel; update window; agent public key; health snapshots. |
| Encrypted token store | D1 rows, envelope encryption | Refresh tokens only when the customer's mode needs them (section 3.2). |
| Per-stack coordinator | Durable Object (one per stack) | The agent's WebSocket, the command queue, serialised token refresh. |
| Provisioning and repair | Workflows (durable steps, retries, `waitForEvent`) [Doc] | Step state, no secrets in step output. |
| Fan-out | Queues | Email and notice jobs. |
| Catalogue | R2 + Worker | Signed catalogue, changelogs. Public. |
| Egress echo | Worker route | Nothing; logging disabled on this route. |
| Deploy events | Worker route receiving Railway webhooks | Deployment status per service. |
| Status page | Static site on a separate hostname | Aggregates only. |
| Push gateway | Separate Worker (the app's existing design) | FCM and APNs credentials. |

**Encrypted token storage.** Each token is encrypted with AES-256-GCM under a fresh data key; the
data key is wrapped by a key-encryption key held as a Worker secret, versioned for rotation; the
associated data binds the ciphertext to the stack id and field name so rows cannot be swapped.
Cloudflare Secrets Store is in open beta and is account-level [Doc], so it suits the key-encryption
key and the OAuth client secret, not per-customer tokens.

**Operations secrets.** The Cloudflare API token, the OAuth client secret, the key-encryption key
and the email provider key go in through the secrets broker and are set with `wrangler secret`
from the broker's environment, never written to disk. The catalogue signing key stays out of
Cloudflare entirely.

**Logging rules.** Allow-list structured fields only. Never log request or response bodies,
`Authorization` headers, GraphQL variables, OAuth codes or tokens, auth URLs, or IP addresses from
the echo endpoint. Railway GraphQL errors are mapped to codes before logging.

### 2.9 seam-agent (inside the customer's project)

One small Go service. It owns:

- **Tailscale:** the embedded tsnet node, login link, exit-node selection, key-expiry and lock
  detection.
- **Egress:** the gated SOCKS5 server and `lookup_url` endpoint, the probe, failover, the leak audit.
- **Bridge lifecycle:** config rendering, appservice registration, database roles, secrets.
- **Updates:** catalogue verification, cohort decision, pre-flight, apply, health gate, rollback.
- **Health:** receives bridge status posts, checks the homeserver, reports enumerated states.
- **The Seam Plus bot:** notices in the customer's own Matrix room.
- **Export and diagnostics.**

Channel to the control plane: one outbound WebSocket to the stack's Durable Object, authenticated
with an Ed25519 key the agent generates on first boot and registers with a one-time enrolment token
passed as a template variable. No inbound port is needed for control. The agent accepts a small,
fixed command set (section 3.3) and refuses anything else.

---

## 3. Data and trust boundaries

### 3.1 Who holds what

| Data | Customer's Railway project | 312.dev control plane | Railway | Tailscale | Bridged networks |
|---|---|---|---|---|---|
| Message content, media | Yes (homeserver DB, bridge DB, media store) | **Never** | Hosts the volumes | No | Yes, as always |
| Contacts, phone numbers, room names | Yes | **Never** | Hosts | No | Yes |
| Bridge sessions (WhatsApp keys, cookies) | Yes (bridge DB) | **Never** | Hosts | No | Their side |
| Matrix access tokens, E2EE keys | Yes | **Never** | Hosts | No | No |
| Appservice tokens, DB passwords | Yes (agent store) | **Never** | Hosts variables | No | No |
| Bridge login QR codes and codes | In the Matrix room only | **Never** | No | No | Yes |
| Logs (may contain room ids, user ids) | Yes (Railway logs) | **Never ingested** | Yes | No | No |
| Railway identity (`sub`, email, name) | n/a | Yes | Yes | No | No |
| Railway refresh token | n/a | Only in "managed" mode, encrypted | Issuer | No | No |
| Railway project token | Yes (agent variable) | Passes through once at setup, not stored | Issuer | No | No |
| Project, environment, service ids | Yes | Yes | Yes | No | No |
| Which bridges are enabled, versions | Yes | Yes (needed for updates and status) | Yes | No | No |
| Health states and timestamps | Yes | Yes (enumerated values only) | Partly | No | No |
| Tailscale node key | Yes (agent state) | **Never** | Hosts | Public half | No |
| Tailscale auth URL | Generated here | In transit to the owner's browser, not stored | No | Yes | No |
| Exit-node device names | Yes | In transit to the dashboard, not stored | No | Yes | No |
| Customer's home IP | Agent sees it | In transit on the echo route, not stored or logged | Sees tunnel endpoints | Yes | Yes (that is the point) |
| Push metadata (room id, event id, counts) | Yes | Push gateway, transient | No | No | No |
| Billing, payment | No | **Never** | Yes | No | No |

### 3.2 What the control plane can do, by mode

| Mode | Token kept by 312.dev | What a compromised or malicious control plane could do |
|---|---|---|
| **Self-driving (target)** | None, or `project:viewer` | Send the agent only its fixed commands. Cannot read variables, deploy images or read volumes. Cannot ship code without the offline signing key. |
| **Managed (fallback and MVP)** | `project:member` refresh token for one project | Everything a project member can: read variables (all in-stack secrets), deploy any image with the volumes attached, read logs. In practice full access to the customer's data. |
| **Path A provisioning** | `workspace:member`, ideally discarded after setup | The same across every project in that workspace. |

This has to be said plainly in the product: while 312.dev holds a member-level token, "we cannot
read your messages" is a policy, not a technical guarantee. Self-driving mode is what makes it
technical, and it depends on E5 (project token powers) and E9 (what a viewer can read).

### 3.3 The agent's command set

Start Tailscale login; report exit nodes; set exit-node order; add, remove, pause or resume a
bridge by catalogue id; apply guided settings or a raw overlay; set channel, window and pins; check
for updates now; roll back service X to its previous release; regenerate a registration; start an
export; produce a diagnostics bundle. No command carries an image reference, a shell command or a
URL to fetch code from. Images come only from the signed catalogue.

Things the control plane still controls even in self-driving mode, to be honest about: it serves
the website's JavaScript, it can send any of the commands above (for example pause a bridge or apply
a config overlay), it sees which bridges a customer runs, and it issues the Seam Plus hostname's
DNS record.

---

## 4. Provisioning sequence

Path B (documented steps only), with the Path A difference noted.

```mermaid
sequenceDiagram
  autonumber
  actor C as Customer
  participant W as seam.312.dev
  participant R as Railway
  participant A as seam-agent
  participant T as Tailscale
  participant S as Seam app

  C->>R: Deploy template (button). Sign up or sign in, choose Hobby or Pro
  R-->>A: Base stack starts: tuwunel, Postgres, seam-agent
  C->>W: Sign in with Railway (project:member, offline_access, prompt=consent)
  W->>R: Code exchange, /oauth/me, list shared projects
  W->>R: Find the Seam Plus project, set enrolment token variable, create webhook
  A->>W: Enrol: one-time token + new public key
  W->>R: projectTokenCreate, hand token to agent as a variable, forget it
  A->>A: Configure homeserver, create owner account, bot and notices room
  C->>W: Connect Tailscale
  W->>A: start-tailscale-login
  A->>T: Interactive login
  A-->>W: Auth URL (owner session only)
  C->>T: Approve device
  A-->>W: Running (or needs approval / locked out, with instructions)
  A-->>W: Exit nodes on offer
  C->>W: Choose primary and fallbacks
  A->>A: Set exit node, probe, arm the gate
  C->>W: Add WhatsApp
  A->>R: Create bridge service from pinned image
  A->>A: Register appservice, render config
  C->>S: Sign in to the homeserver, message the bridge bot, scan QR
```

Step notes:

1. **Plan check.** Query the workspace's plan after sign-in. Trial or Free: explain that Hobby is
   the minimum and link to Railway's upgrade page. Limited Trial cannot work at all (restricted
   outbound network) [Doc].
2. **Region.** Suggest the region nearest the customer's home, since every bridge packet makes the
   round trip to the exit node.
3. **Secrets at deploy.** Database password and homeserver secrets are generated inside Railway by
   template variable functions [Recalled], not by 312.dev.
4. **Enrolment token.** One-time, 15-minute life, stored hashed. If the agent does not enrol in
   time the Workflow marks the stack "needs attention" and offers a retry.
5. **Owner sign-in to the homeserver.** MVP: the agent mints a single-use Matrix login token and the
   dashboard shows it as a QR code and deep link for Seam; it passes through the control plane
   once, with a 2-minute life. Later, to keep 312.dev out entirely: tuwunel's OIDC login with
   Railway as the identity provider, restricted to the owner's `sub` (Railway supports dynamic client registration [Doc]; tuwunel OIDC login is reported in its
   2026 release notes, which I saw only in search results; the combination is untested).
6. **No exit node yet.** Show per-device instructions (Apple TV, router, NAS, PC, phone), then poll
   the agent until one appears. Bridges cannot be started before the gate is armed.
7. **Path A difference.** Steps 1 and 3 collapse into one consent with `workspace:member`; the
   Workflow calls `projectCreate` then `templateDeployV2` with the enrolment token in the template
   variables. After the agent holds its project token, discard the workspace token.

---

## 5. Update sequence

```mermaid
sequenceDiagram
  autonumber
  participant CI as Catalogue CI (signing key)
  participant CP as Control plane
  participant A as seam-agent
  participant R as Railway API
  participant B as Bridge
  participant BOT as Seam Plus bot

  CI->>CP: Publish signed catalogue: release, digest, ring %, notes
  A->>CP: Fetch catalogue (hourly, and on "check now")
  A->>A: Verify signature. In cohort? Not pinned? Inside window?
  A->>BOT: "WhatsApp bridge updates tonight" + notes
  A->>A: Pre-flight: dump bridge DB, record current deployment id
  A->>R: Set image digest, deploy
  R-->>A: Deployment status (webhook via control plane, or query)
  A->>B: Appservice ping, wait for connected state
  alt healthy within 5 minutes
    A->>CP: Report success (version, duration)
    A->>BOT: "Updated to v26.11"
  else unhealthy
    A->>R: deploymentRollback(previous id)
    A->>A: Restore DB dump if the schema moved
    A->>CP: Report rollback (reason code)
    A->>BOT: "Update failed and was rolled back. Nothing for you to do."
  end
  CP->>CP: Aggregate results. Halt the release if rollbacks exceed threshold
```

Rules:

- One service at a time per stack; homeserver last and alone.
- Never update a bridge while the egress gate is in the middle of a failover.
- A halted release is marked in the catalogue; agents that have not started skip it, agents already
  on it stay unless it is flagged "recall", which triggers the rollback path.
- Three failed attempts on one release pins the previous version for that stack and raises a
  support flag on the dashboard.

---

## 6. Observability and troubleshooting

### 6.1 What Railway's API offers

All [Schema]; none of the permission levels are documented.

| Need | Operation |
|---|---|
| Deployment state | `deployments`, `deployment` with `status` (`BUILDING`, `DEPLOYING`, `SUCCESS`, `CRASHED`, `FAILED`, `REMOVED`, `SLEEPING`, ...), `canRollback`, `deploymentEvents` |
| Logs | `deploymentLogs(deploymentId, filter, limit, startDate, endDate)`, `buildLogs`, `environmentLogs`, `httpLogs`; entries have `message`, `severity`, `timestamp`, `attributes` |
| Metrics | `metrics(...)` with `CPU_USAGE`, `MEMORY_USAGE_GB`, `MEMORY_LIMIT_GB`, `DISK_USAGE_GB`, `NETWORK_RX_GB`, `NETWORK_TX_GB`, `BACKUP_USAGE_GB` |
| Cost | `usage`, `estimatedUsage`, `projectServiceUsage` |
| Network audit | `networkFlowLogs` with `direction`, `dstAddr`, `dstPort`, `peerKind`, `byteCount`, `dropCause` |
| Push events | Webhooks for deployment changes, volume usage, CPU and RAM alerts [Doc] |

Design: the control plane does not read logs at all. The dashboard shows metrics and estimated cost
by asking the agent (which queries with its project token) or, in managed mode, on demand while the
customer is looking at the page. Logs are opened in Railway through deep links.

### 6.2 Health model

| Component | States | Source |
|---|---|---|
| Stack | `ok`, `degraded`, `paused`, `down`, `unreachable` | Worst of the below; `unreachable` when the agent has missed 3 heartbeats |
| Homeserver | `up`, `starting`, `down` | Agent calls `/_matrix/client/versions` and an authenticated whoami |
| Database | `up`, `down`, `disk_high` | Agent connection check; Railway volume alert |
| Egress | `armed`, `failing_over`, `paused_no_exit_node`, `tailscale_needs_login`, `tailscale_key_expiring`, `tailscale_needs_approval`, `tailscale_locked_out`, `probe_failed_datacenter_ip` | Agent |
| Each bridge | `running`, `starting`, `crashed`, `update_pending`, `rolled_back` | Railway deployment status |
| Each bridge login | `connected`, `connecting`, `transient_disconnect`, `bad_credentials` (logged out), `unknown_error`, `not_logged_in` | bridgev2 `status_endpoint` posts to the agent [Src] |
| Last bridged | Timestamp to the minute, per bridge and direction | Outbound from `message_send_checkpoint_endpoint` [Src]; inbound from the newest row timestamp in the bridge database [Inferred] |
| Versions | Current, available, pinned | Agent and catalogue |

Only these enumerated states, counts and coarse timestamps leave the stack.

### 6.3 Alerting

| Event | In Seam (Seam Plus bot, arrives as a normal push) | Email | Dashboard |
|---|---|---|---|
| Bridge logged out by the network | Yes, with "message the bot to log in again" | After 24 h unresolved | Yes |
| No exit node, bridging paused | Yes, names the device that went away | After 1 h | Yes |
| Tailscale key expiring or login needed | Yes, 14 and 3 days ahead | Yes | Yes |
| Update scheduled, done, rolled back | Yes | Rollback only | Yes |
| Disk above 80% | Yes | Yes | Yes |
| Homeserver down or agent unreachable | Cannot (the bot lives in the stack) | **Yes, this is the dead-man alert** | Yes |

The bot runs inside the stack, so notices never pass through 312.dev and reach the phone through
the ordinary Matrix push path. Email is the only channel that works when the stack is down; the
address comes from the Railway `email` claim and can be changed. Email goes through a provider
account that is Seam-only.

### 6.4 Status pages

- **Per customer:** the dashboard home, driven by the health model.
- **Public:** a static page on its own hostname. Control plane and push gateway availability;
  per-bridge "known issue" banners (for example a network change that broke a bridge upstream, with
  the release paused); Railway and Tailscale status links. Aggregates only, no customer counts.

### 6.5 Privacy constraints

- Bridge and homeserver logs stay in Railway. Default bridge log level is `info`; at that level
  mautrix logs room ids, event ids and remote user ids, not message bodies [Recalled]. Debug level
  logs more and is time-boxed (below).
- The agent never forwards log lines. Its own logs contain states and ids only.
- The diagnostics bundle is built in-stack, redacts tokens and replaces phone numbers and user ids
  with stable hashes, and is downloaded by the customer, who chooses whether to send it.
- The echo route and the auth-URL relay are excluded from control-plane logging.

### 6.6 Advanced troubleshooting (power users)

A separate "Advanced" page, collapsed by default.

**Railway**
- Project, environment and service ids, each with a copy button and a deep link to that service's
  page in the Railway dashboard (Deployments, Logs, Metrics, Variables, Settings, Volume Backups).
- "Open logs" link per service; "Open a shell" shows the `railway ssh` command for that service
  with ids filled in (Railway documents shell and file access through its CLI [Doc]).
- Environment variables per service: names always, values masked. Reveal happens in Railway's own
  dashboard, not on seam.312.dev, so secret values never render on a 312.dev page.
- Current plan, region, estimated month-to-date cost per service.

**Tailscale**
- Node name, tailnet name, Tailscale IPs, client version, key expiry date.
- Current exit node, the fallback order, which ones are online, last successful probe time, observed
  egress IP class (residential, mobile, hosting) with the address partly masked, relay or direct
  path, round-trip time. (WireGuard's "last handshake" is the closest kernel-mode equivalent; in
  userspace the agent reports the last successful Tailscale ping and probe instead.)
- Buttons: re-run probe, switch exit node now, get a new login link, disconnect from Tailscale.
- Links to the device's page in the Tailscale admin console and to the key-expiry setting.

**Bridges** (per bridge)
- Version, image digest, channel, pin state; login state history for the last 7 days.
- Debug logging toggle with an automatic 1-hour expiry and a warning that debug logs can include
  more personal data and stay in Railway's log retention.
- Guided settings, and the raw YAML editor with locked paths shown read-only.
- "Regenerate registration": new `as_token` and `hs_token`, re-register with the homeserver,
  re-render config, restart the bridge. Does not touch the network login.
- "Restart", "Redeploy" (same image), "Roll back to version X" (lists versions the stack has run,
  flags which ones need a database restore and from which backup), "Pause updates".
- "Reset bridge": delete its database and ghost rooms after a typed confirmation.

**Stack**
- "Export everything": homeserver backup, a dump per bridge database, all configs and
  registrations, a version manifest, in one archive encrypted with a passphrase the customer types
  in the browser. Written to a bucket or volume in the customer's project and downloaded from
  there; it does not pass through 312.dev.
- "Download diagnostics" (section 6.5).
- "Disconnect 312.dev": revokes the stored Railway token if any, leaves the stack running on its
  own with updates still pulled from the public catalogue.
- "Delete stack": points to Railway's project deletion and reminds the customer to remove the
  device from their tailnet and unlink devices on each network.

---

## 7. Verified and unverified

### 7.1 Verified today

| # | Fact | Source |
|---|---|---|
| V1 | Railway OAuth endpoints, PKCE S256, client types, PAR, dynamic registration | https://docs.railway.com/integrations/oauth , https://docs.railway.com/integrations/oauth/quickstart , https://docs.railway.com/integrations/oauth/creating-an-app , https://backboard.railway.com/oauth/.well-known/openid-configuration |
| V2 | Scopes and consent behaviour; `offline_access` needs `prompt=consent`; workspace scopes need `email` and `profile` | https://docs.railway.com/integrations/oauth/scopes-and-user-consent , https://docs.railway.com/integrations/oauth/fetching-workspaces-or-projects |
| V3 | Access token 1 h; refresh token 1 year, rotating; 100 per authorization; old rotated token fails | https://docs.railway.com/integrations/oauth/login-and-tokens |
| V4 | GraphQL endpoint; rate limits 100 / 1,000 / 10,000 per hour and 10 / 50 per second | https://docs.railway.com/integrations/api |
| V5 | `templateDeployV2`, `projectCreate`, `serviceCreate`, `serviceInstanceUpdate`, `deploymentRollback`, `projectTokenCreate`, logs, metrics and `networkFlowLogs` exist with the fields listed | Introspection of https://backboard.railway.com/graphql/v2 (saved as `railway-schema.json` beside this file) |
| V6 | Railway's CLI deploys templates with `template(code)` then `templateDeployV2` | https://github.com/railwayapp/cli (`src/commands/deploy.rs`, `src/gql/mutations/strings/TemplateDeploy.graphql`) |
| V7 | Kickbacks: 15% plus 10% support bonus; marketplace-published only; credits by default, cash via Stripe | https://docs.railway.com/templates/kickbacks |
| V8 | Template publishing rules and limits; deployed Docker-image services get no template updates | https://docs.railway.com/templates/publish-and-share , https://docs.railway.com/templates/deploy |
| V9 | Pricing and plan limits | https://docs.railway.com/pricing/plans , https://docs.railway.com/pricing/free-trial |
| V10 | Private networking, outbound IPv6 opt-in, static IPs and SMTP Pro-only | https://docs.railway.com/networking/private-networking/how-it-works , https://docs.railway.com/networking/outbound-networking |
| V11 | Volumes, backups, healthchecks at deploy time only, regions, webhooks, image auto-updates | https://docs.railway.com/volumes/reference , https://docs.railway.com/volumes/backups , https://docs.railway.com/deployments/healthchecks , https://docs.railway.com/deployments/regions , https://docs.railway.com/observability/webhooks , https://docs.railway.com/deployments/image-auto-updates |
| V12 | AUP wording on proxies, bots, reselling | https://railway.com/legal/acceptable-use , https://railway.com/legal/fair-use |
| V13 | Tailscale userspace mode, SOCKS5 and HTTP proxy flags; exit nodes through those proxies since 1.20 | https://tailscale.com/docs/concepts/userspace-networking , https://github.com/tailscale/tailscale/wiki/Tailscale-1.20 , https://tailscale.com/docs/reference/kernel-vs-userspace-routers |
| V14 | tsnet exit-node support, `Loopback()` SOCKS5, DNS order, SOCKS5 UDP, `tailscale up --json` output | https://github.com/tailscale/tailscale (`tsnet/tsnet.go`, `net/tsdial/tsdial.go`, `net/socks5/socks5.go`, `cmd/tailscale/cli/up.go`) |
| V15 | Key expiry, Tailnet Lock signing, exit-node approval and `autogroup:internet` | https://tailscale.com/docs/features/access-control/key-expiry , https://tailscale.com/docs/features/tailnet-lock , https://tailscale.com/docs/features/exit-nodes/how-to/setup |
| V16 | bridgev2 generic proxy, refuse-to-start, `lookup_url` contract; per-bridge proxy support table; login flows; `status_endpoint`, checkpoints, provisioning API, `env_config_prefix` | https://github.com/mautrix/go (`bridgev2/proxy.go`, `networkinterface.go`, `bridge.go`, `matrix/mxmain/example-config.yaml`, `matrix/provisioning.go`) and https://github.com/mautrix/whatsapp , /meta , /gmessages , /signal , /telegram , /linkedin , /discord , /twitter |
| V17 | tuwunel appservice registration methods and MSC support; config options for federation, backup, media providers, push, proxy, RocksDB cache | https://matrix-construct.github.io/tuwunel/appservices.html , https://matrix-construct.github.io/tuwunel/configuration/examples.html |
| V18 | mautrix end-to-bridge encryption requirements (documented for Synapse) | https://docs.mau.fi/bridges/general/end-to-bridge-encryption.html |
| V19 | Cloudflare Workflows features; Secrets Store is open beta and account-level | https://developers.cloudflare.com/workflows/ , https://developers.cloudflare.com/secrets-store/ |

Community-only evidence: no TUN or `NET_ADMIN` on Railway
(https://station.railway.com/feedback/request-dev-net-tun-or-net-admin-capab-a9470a3f ,
https://station.railway.com/questions/access-to-tun-request-to-host-an-open-vpn-224464bb ,
https://station.railway.com/questions/railway-container-runtime-security-contr-4b9220b5).

### 7.2 Not verified, with the smallest experiment for each

| # | Open fact | Smallest experiment |
|---|---|---|
| E1 | Railway's runtime: is `/dev/net/tun` present, which capabilities, are unprivileged user namespaces allowed | Deploy one Alpine service whose start command prints `ls -l /dev/net/tun`, `grep Cap /proc/self/status`, `grep Seccomp /proc/self/status`, and the exit code of `unshare -Urn true`. Read the log. |
| E2 | tsnet with an exit node works on Railway, including large transfers; fail-closed when the exit node dies; direct dial when the preference is cleared | A 60-line Go program: tsnet + `Loopback()`, log the auth URL, set `ExitNodeID`, then `curl` an IP echo and a 100 MB file through the SOCKS port. Unplug the exit node and repeat; clear the preference and repeat. Three observations. |
| E3 | A `workspace:member` OAuth token can call `projectCreate`, `templateDeployV2` and `projectTokenCreate`; what the consent screen looks like; whether a logged-out new user can sign up inside the flow | Create an OAuth app in a test workspace, run the flow with a second account, issue the three mutations. Then open the authorize URL in a private window with a new email address. |
| E4 | An API template deploy earns the kickback; whether usage paid from included credit counts | Publish a trivial template, deploy it from a second paying account once by button and once by API, compare the Earnings page after a billing day. Also a direct question to Railway (for Grayson to send). |
| E5 | What a project token can do: change a service image, deploy, roll back, create a service, upsert variables, read `networkFlowLogs` | Mint a project token in the dashboard and try each mutation with the `Project-Access-Token` header. |
| E6 | `source.image` accepts `name@sha256:digest`; how rollback behaves for a volume-backed service whose new deployment fails its healthcheck | `serviceInstanceUpdate` with a digest reference; then deploy an image that fails its healthcheck on a service with a volume and watch which deployment ends up live. |
| E7 | tuwunel idle memory on Railway with the cache capped; end-to-bridge encryption with bridgev2 on tuwunel; `event_id_only` pushes reach a gateway | Deploy tuwunel plus mautrix-whatsapp, log in, read `MEMORY_USAGE_GB` after a day; enable encryption and send both ways; register a pusher against a request-catcher URL. |
| E8 | A proxy-configured bridge makes no direct internet connections; `networkFlowLogs` shows it; which plan has flow logs | With E7's stack, point `proxy.lookup_url` at an endpoint that returns 503, confirm the bridge stays disconnected, then query `networkFlowLogs` for that service. |
| E9 | What `project:viewer` can read (variables in particular) | With a viewer-scoped token, run `variables(...)` and `deploymentLogs(...)`. |
| E10 | Hobby-plan details: custom domain count, volume backups, buckets | Read the plan comparison in a Hobby workspace's settings. |
| E11 | Railway accepts this workload at all | Not an experiment: ask Railway, as their policy says to. |
| E12 | Egress IP class through a home exit node is reported correctly by the echo Worker | Request the echo endpoint from a home connection, a phone on cellular, and a Railway service; compare ASNs. |

Not settled by any experiment I can design from outside: how WhatsApp, Google and Meta score an
egress IP that changes between home broadband and a phone (open question 9 in the VPN document).

---

## 8. Open questions and risks

Ordered by how much they could change the plan.

1. **Railway policy.** The AUP's line on bots that violate third-party terms could end the product
   on this host: template delisted, kickbacks void, or customer projects suspended. Get an answer
   before building. If the answer is no, the architecture ports to any host with containers and a
   private network; with TUN available it gets simpler (kernel tunnel, real firewall kill switch).
2. **Userspace Tailscale on Railway.** One user reports large responses breaking. If E2 fails there
   is no Tailscale exit-node design on Railway at all, since TUN is not offered.
3. **Google Messages and Signal need patches.** Until proxy support lands upstream or in Seam's own
   builds, two headline bridges cannot honour the egress rule. Carrying patches means building and
   signing our own images for those bridges on every upstream release.
4. **The kill switch is cooperative.** Without a firewall, it relies on each bridge sending all
   traffic through its proxy setting. Known soft spots: Meta's media and E2EE toggles default to
   off; LinkedIn uses environment variables with no refuse-to-start guard; any future upstream code
   path that builds its own HTTP client. The leak audit (flow logs) is the backstop and is itself
   unverified.
5. **Kickback economics.** About $1 to $3 per customer per month, paid in credits by default, cash
   only above $100. It may not fund support. The earlier note about a separate subscription
   conflicts with "runs no billing of its own"; that is a business decision to revisit with numbers
   from E4 and E7.
6. **Trust claim versus token scope.** In managed mode 312.dev technically has full access to the
   customer's project. Self-driving mode fixes this but rests on E5 and E9. The marketing wording
   must match whichever mode ships.
7. **Customer plan friction.** A new Railway user must add a card and choose Hobby before anything
   works; Limited Trial accounts cannot run the stack. Expect drop-off at this step.
8. **Exit-node reality.** Many customers will only have a phone. iPhone exit nodes have tight
   memory and no documented battery figures (VPN document, section 5.2). Expect "paused" to be a
   common state and design the notices for it.
9. **Tailscale friction.** Key expiry at 180 days, device approval, Tailnet Lock and exit-node
   approval are four separate ways a customer gets stuck. Each needs a detected state and exact
   instructions. A partner integration from Tailscale would remove most of it; worth asking.
10. **Server name permanence.** The Matrix server name chosen at setup can never change, and tuwunel
    databases cannot be migrated to Synapse. Decide the hostname scheme before the first customer.
11. **Storage ceiling.** Hobby volumes default to 5 GB. Media must go to a bucket or be pruned from
    day one.
12. **Refresh-token rotation.** A lost race or a failed write after a refresh loses the token and
    forces the customer to sign in again. Serialise through the Durable Object and write before use.
13. **Railway API stability.** Much of this uses mutations that appear in the schema but not in the
    docs. They can change without notice. Pin to documented operations where a choice exists and
    add a canary that runs the full provisioning path daily.
14. **Legal.** Operator-of-record wording, the bridged networks' terms, and US state privacy duties
    for the identity and health data 312.dev does hold. Not researched here.
15. **Abuse.** A one-click stack that egresses from residential IPs is attractive for spam. One
    stack per Railway account, no bulk-send features, and bridge defaults that do not relay for
    other users.

---

## 9. Phased build plan

### Phase 0: settle the unknowns (no product code)

1. Ask Railway whether the workload is acceptable (E11) and how API deploys are attributed (E4).
2. Run E1 and E2. If userspace Tailscale with an exit node does not hold up on Railway, stop and
   revisit hosting.
3. Run E3, E5, E6, E9 to fix the provisioning path and the trust mode.
4. Run E7 and E8 for the homeserver choice, real costs and the leak audit.
5. Decide the hostname scheme and the business model with real numbers.

Exit criteria: a written yes from Railway, a 24-hour soak of one bridge through a home exit node
with zero direct flows, and a measured monthly cost.

### Phase 1: MVP

- Seam-only Cloudflare account: website, Sign in with Railway (Path B), D1, one Durable Object per
  stack, a provisioning Workflow, the echo route, the push gateway.
- Railway template: tuwunel, Postgres, seam-agent. Federation off, registration off.
- seam-agent: tsnet login link, exit-node selection with one fallback, gated SOCKS5 and
  `lookup_url`, probe, pause behaviour, key-expiry and approval detection.
- Bridges with native proxy support only: WhatsApp, Messenger and Instagram, Telegram. Guided
  settings for a handful of toggles; no raw editor yet.
- Login in Seam through the bridge bots.
- Updates: signed catalogue, stable channel only, canary ring plus all-at-once, health gate,
  image rollback with database restore, nightly window, pause and pin.
- Health model, Seam Plus bot notices, dead-man email.
- Advanced page: ids, Railway links, Tailscale status, restart, redeploy, roll back, diagnostics.
- Managed mode (encrypted `project:member` token), disclosed as such, unless E5 and E9 already
  allow self-driving.

### Phase 2

- Google Messages and Signal, through patched builds or upstream support.
- LinkedIn and Discord with the extra leak checks they need.
- Raw YAML editor with locked paths; regenerate registration; export everything.
- Staged percentage rollout with automatic halt; beta channel; changelog pages.
- Self-driving mode: project token in the agent, no stored member token.
- Media on a bucket; retention controls.
- End-to-bridge encryption on by default if E7 passed.
- Leak audit from flow logs; public status page.
- Path A (single consent, API deploy) if E3 and E4 passed.

### Phase 3

- Native bridge login screens in Seam through the provisioning API.
- Homeserver sign-in with Railway as the OIDC provider, removing the login token relay.
- Network-namespace jail for bridges if E1 showed user namespaces are allowed.
- Optional federation; customer-owned domains.
- A second hosting target with TUN, reusing the agent, catalogue and control plane.
- Tailscale partner integration if they offer one.
