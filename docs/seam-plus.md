# Seam Plus: hosted bridges with home egress (concept)

Status: concept, researched 2026-11-28. Nothing built. Companion to `embedded-bridges.md`, which
records why bundling a server and bridges into the app itself was shelved.

## The model

- The Seam apps stay plain Matrix clients, the same build on Play, the App Store, F-Droid and
  source. Nothing about hosting, bridging or networking ships in them.
- Seam Plus is a service sold on the website. Each customer gets a Matrix homeserver and bridges
  (WhatsApp, Google Messages, Messenger, LinkedIn and so on). iMessage is out of scope: it needs a
  Mac.
- The bridges' traffic to the bridged networks must never leave from a datacenter IP, which those
  networks flag and ban. It leaves through a device the customer owns, via their own Tailscale
  tailnet. If none of their chosen devices is reachable, bridging pauses (a firewall kill switch on
  the bridge host drops anything not going through the exit node).
- Preferred ownership: the stack runs in the customer's own hosting account, so they are the
  operator and hold their own data; 312.dev publishes the software, provisions it and wraps it in a
  management UI.

## Tailscale side

### What Tailscale offers third parties (checked 2026-11-28)

- **OAuth apps** (authorization code flow, GA 2026-11): limited to one tailnet. "The OAuth app and
  every user who authorizes through it must belong to the same tailnet." Not usable as a public
  "Connect your Tailscale" button. Their device scope only mints one single-use auth key.
- **OAuth clients**: scoped API credentials the customer would have to create in their admin console
  and paste into our site.
- **Workload identity federation**: a tailnet trusts an outside OIDC issuer, so no secrets change
  hands, but the customer fills in a Trust credentials form once.
- No documented partner or multi-tenant OAuth. Worth raising with Tailscale partnerships
  (https://tailscale.com/contact/partnerships); Grok Bot reportedly uses OAuth apps across users.

### Chosen flow: Tailscale's own login link

1. The customer clicks "Connect Tailscale" on the website.
2. Their bridge host runs `tailscale up` with no key, which prints a login URL; the site opens it.
3. They sign in to Tailscale and approve: the host joins their tailnet as one of their devices.
   No API token or key is stored by 312.dev, and they revoke it by removing the device.
4. The host reads the approved exit nodes from its own `tailscale status`, the site lists them, and
   the customer picks a primary and fallbacks.
5. The host sets the exit node and the kill switch, health-checks the exit nodes and fails over in
   the customer's order.

To handle:
- As a user-owned device the host inherits the customer's access to their tailnet. The host's
  firewall allows only the exit-node path to the internet and nothing else on 100.64.0.0/10, in
  both directions; an optional policy snippet tags it internet-only.
- Node key expiry (180 days by default): ask the customer to disable expiry for this device, or
  send a fresh login link to reconnect.
- Tailnet Lock: the new node needs signing by a trusted device; detect it and show the steps.
- Each exit device needs "Run as exit node" turned on and approved once in the admin console.

### Exit devices

Tailscale documents exit nodes on Linux, macOS, Windows, Android, iOS and tvOS. An Apple TV, router,
NAS or always-on PC is the best egress (always on, no battery). A phone works but costs battery and
data, and on iPhone it occupies the single VPN slot, conflicting with any other VPN app. See
`seam-plus-vpn-coexistence.md` for the per-VPN handling if a phone is the egress.

Why not have the Seam app itself be the egress: on iPhone the only always-on mechanism is a packet
tunnel Network Extension, which turns Seam into a VPN app for App Review, competes for the one VPN
slot, and Apple TN3120 says "Do not use a packet tunnel provider to host a network listener or proxy
server." Leaving egress to Tailscale's own apps avoids all of that.

## Hosting side

Requirement: one click, the customer owns the account and data, 312.dev takes a share of the
hosting spend, and 312.dev can push updates and run a management UI.

| Platform | Customer owns it | One-click | 312.dev's share | Manage by API |
|---|---|---|---|---|
| Railway | yes, billed by Railway | template button | template kickback, 15% base up to 25% of usage (was briefly 50%) | "Login with Railway" OAuth, `project:member` on projects the user picks |
| DigitalOcean | yes | Marketplace 1-Click | none on Droplet apps; License Add-Ons sell a licence billed by DO | OAuth API including `droplet:create` |
| Vultr | yes | Marketplace | no cut taken, no documented paid-app route | API keys only |
| PikaPods, Elestio | no, they host it | yes | about 20% to app authors | little room for our own UI |

Preferred: **Railway**. Deploy the template into the customer's account (they pay Railway, 312.dev
earns the kickback), then "Login with Railway" for that project so the website can redeploy new
images, edit bridge config and show status. A Stripe subscription for the management service can
sit on top if the kickback is not enough. Confirm current kickback terms and Railway's acceptable
use for always-on bridge workloads before committing.

## Open questions

- Which homeserver: tuwunel (Rust, light) or Synapse; cost of an always-on stack on Railway.
- Whether to ask Tailscale for a partner integration.
- Legal review of the marketing wording and the "customer is the operator" terms.
- Whether a 312.dev-hosted tier (confidential VMs, sealed session keys, no message history) is ever
  offered for customers who will not hold a hosting account.
