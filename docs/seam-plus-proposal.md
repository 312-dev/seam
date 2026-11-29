# Seam Plus: proposed architecture

Status: proposal, 2026-11-28. Nothing built. Not legal advice: points marked [Counsel] need a
lawyer. Full research behind it:
- `seam-plus-architecture.md` (components, provisioning, updates, observability, 12 unverified
  facts with the experiment that settles each)
- `seam-plus-scenarios.md` (about 100 scenarios, liability strategy, precedents, design checklist)
- `seam-plus.md` (the concept) and `seam-plus-vpn-coexistence.md`

## What the customer experiences

1. On seam.312.dev they click **Deploy on Railway** (the public template button), which creates
   their Seam server in their own Railway account. Railway bills them; 312.dev earns the template
   kickback.
2. **Sign in with Railway** scoped to that one project is their only login to Seam Plus.
3. **Connect Tailscale**: they approve a Tailscale login link, then pick an exit device they own
   (Apple TV, router, NAS, PC or phone running Tailscale's app) plus a fallback.
4. In the Seam app they sign in to their new server and add networks by talking to each bridge bot
   (QR codes and codes stay between Seam, their server and the network; 312.dev never sees them).
5. The website shows health, updates, bridge settings (guided toggles, later a raw editor) and an
   advanced troubleshooting page with Railway and Tailscale details.

## Architecture

```mermaid
flowchart LR
  subgraph Customer devices
    App[Seam app\nplain Matrix client]
    Exit[Exit device\nTailscale app]
  end
  subgraph Customer Railway project
    HS[tuwunel homeserver\nfederation off]
    PG[(Postgres)]
    B[Bridges\nproxy only]
    A[seam-agent\ntsnet + gated SOCKS5\nhealth, backups, updates]
  end
  subgraph 312.dev Seam-only Cloudflare
    W[Website + API\nSign in with Railway]
    D[(D1 + Durable Object per stack\ntokens encrypted)]
    C[Signed catalogue\ndigest-pinned images]
    P[Push gateway\nevent_id_only]
  end
  App <--> HS
  HS <--> B
  B -->|SOCKS5| A
  A -->|tailnet| Exit -->|home IP| Nets[WhatsApp, Meta, Telegram, ...]
  A -->|pull| C
  A -->|health, no content| W
  W -->|provision via OAuth| HS
  HS --> P --> App
```

Key decisions:
1. **Everything runs in the customer's project.** tuwunel homeserver, Postgres, bridges, and a
   small `seam-agent`. 312.dev runs only the website, catalogue and push gateway.
2. **Tailscale lives inside the agent as a library (tsnet)**, because Railway containers have no TUN
   device. The agent exposes a SOCKS5 proxy; bridges reach the internet only through it.
3. **Kill switch = a gate in that proxy.** It forwards only when an exit node is set, online, and a
   probe through it shows a non-datacenter IP. mautrix bridgev2 refuses to start if a proxy is set
   and cannot be honoured, and its `proxy.lookup_url` lets the agent return 503 while paused, so the
   bridges fail closed.
4. **Updates are pulled, not pushed.** The agent pulls a signed catalogue of digest-pinned images.
   A compromised 312.dev control plane cannot ship an image without the offline signing key.
   Rollout in rings (canary, then all), health-gated, automatic rollback with a pre-update database
   snapshot, nightly window, pause and pin per customer.
5. **312.dev aims to hold no deploy token after setup.** Target: the agent holds a project-scoped
   Railway token inside the customer's project; 312.dev keeps none. Fallback (until three API
   permissions are tested): an encrypted `project:member` refresh token, disclosed as "managed mode".
6. **Observability without content.** The agent reports health only: homeserver up, each bridge
   connected or logged out, exit node status, last bridged-message time. Alerts as an in-Seam notice
   from a "Seam Plus" bot plus email. Logs never include message content.
7. **Backups by the agent** (Railway volume backups need the Pro plan), encrypted, to the
   customer's own storage target, with tested restore.

Bridges at launch: those with native proxy support, WhatsApp, Messenger/Instagram, Telegram. Later:
Google Messages and Signal (need a small proxy patch, carried or upstreamed), LinkedIn and Discord
(extra leak checks). iMessage out of scope.

## Gates before any product code (Phase 0)

| # | Question | Why it can stop the plan |
|---|---|---|
| 1 | **Does Railway accept this workload?** Its acceptable use policy bans "running bots or scrapers that violate applicable terms of service" and "operating proxies or anonymization services", and says to ask before deploying | A no means a different host |
| 2 | **Does userspace Tailscale with an exit node hold up on Railway?** One report of failures on responses over 4 KB | If it breaks, no exit-node design on Railway |
| 3 | **Does a 24-hour soak through a home exit node show zero direct flows?** (Railway flow logs) | Proves the kill switch |
| 4 | **Do API template deploys earn the kickback, and must the template be public?** | Private templates earn nothing, which forces a public listing |
| 5 | Can the agent hold its own project token (self-driving mode)? | Decides whether 312.dev must store deploy tokens |
| 6 | Real monthly cost (estimated 7 to 12 USD on Hobby; kickback about 1 to 3 USD per customer) | Business model |

If gate 1 or 2 fails: keep the agent, catalogue and control plane, and move the runtime to a host
with TUN and customer-owned accounts. Nothing else in the design depends on Railway specifically.

## Liability position

- **The customer is the operator.** Their Railway account, their Tailscale, their logins, their
  data. 312.dev publishes software and provides a management service on their instruction
  [Counsel: terms with authorisation, customer warranty to follow each network's terms, indemnity,
  no SLA, limitation of liability, DPA].
- **Data minimisation is the defence.** 312.dev holds a Railway identity and email, stack metadata,
  health, and (in managed mode only) an encrypted token. No messages, no bridge sessions, no
  QR codes. Say plainly that in managed mode 312.dev could technically deploy code into the project,
  and how that power is constrained (signed images, audit log).
- **Comply fast.** Decide in advance, per network, what happens on a cease and desist: disable that
  bridge in the catalogue within a set time. Continuing after notice is what created liability in
  *Facebook v. Power Ventures*.
- **Language rules.** Never "unofficial WhatsApp", "evade", "avoid bans", or residential-IP
  framing. Describe egress as "traffic leaves from your own network". Store listings and the app UI
  stay network-neutral, with a plain "Get a server" link.
- **Paperwork before launch.** Seam Plus terms, a privacy notice for the service (the published
  policy covers the Android app only), a law-enforcement policy, an abuse and DMCA contact,
  federation off by default, 18+ [Counsel]. Consider cyber and E&O insurance.

## Biggest risks (from the scenario playbook)

1. Railway objects to the workload (critical).
2. Control-plane breach leaking deploy tokens (critical; mitigated by self-driving mode and signed
   images).
3. Kill switch leaking a datacenter IP (until gate 3 passes).
4. A network's cease and desist or lawsuit against 312.dev.
5. Customers blaming Seam for bans that happen to every unofficial client.
6. Bad fleet update losing data (Hobby has no volume backups).
7. Economics: cents per customer against hours of support.
8. Bus factor of one, and dependence on mautrix's upstream.
9. Stores linking the app to the service.
10. Missing legal paperwork today.

## Build phases

- **Phase 0:** the gates above, including writing to Railway and (optionally) Tailscale
  partnerships. No product code.
- **Phase 1 (MVP):** Seam-only Cloudflare control plane, Railway template (tuwunel, Postgres,
  seam-agent), Tailscale login link with one fallback exit node, gated proxy, three bridges, signed
  stable-channel updates with rollback, health and alerts, advanced page, managed mode disclosed.
- **Phase 2:** Google Messages and Signal, LinkedIn and Discord, raw config editor, staged
  percentage rollout and beta channel, self-driving mode, export everything, end-to-bridge
  encryption by default, leak audit, public status page.
- **Phase 3:** native bridge login screens in Seam, homeserver sign-in via Railway OIDC, optional
  federation and custom domains, a second hosting target with TUN.
