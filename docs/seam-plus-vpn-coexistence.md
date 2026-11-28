# Seam Plus: supporting customers who already run a VPN

Research date: 2026-11-28. Every claim is tagged **[Doc]** (stated in the cited source), **[Forum]** (Apple DTS engineer or vendor staff on a forum, not formal documentation), or **[Inferred]** (my reasoning from documented behaviour, needs a device test before it is relied on).

## 1. Verdict table

| # | Customer's setup | Does Seam's phone egress work? | Egress IP the networks see | Recommended handling |
|---|---|---|---|---|
| 1 | **iPhone, no VPN** | Yes. Seam's packet tunnel is the only one. | Phone's Wi-Fi or carrier IP | Default flow. |
| 2 | **iPhone, DNS-only "VPN" app** (NextDNS, AdGuard DNS, 1.1.1.1 without WARP) | Not at the same time: those apps occupy the single packet tunnel slot. | n/a | Move the DNS service to a DNS profile (system "encrypted DNS", a different slot that coexists), then run Seam's tunnel. Seam's tunnel must not push its own DNS settings. Needs a test (section 2.4). |
| 3 | **iPhone, Tailscale, no exit node in use** | Not with Seam's own tunnel (one packet tunnel at a time). | Tailscale without an exit node leaves internet traffic on the local connection, so the IP is fine; the slot is the problem. | Use the customer's tailnet instead of Seam's tunnel: bridge VM uses an exit node they already run at home (best), or the iPhone set to "Run Exit Node". Manual setup in the Tailscale app and admin console. Or use another device. |
| 4 | **iPhone, Tailscale using an exit node** (home exit node, Mullvad add-on) | Phone cannot be the egress: running as and using an exit node are mutually exclusive. | n/a | Bridge VM uses the customer's home exit node directly (if it is a residential one). Otherwise desktop or another device. |
| 5 | **iPhone, commercial VPN app** (Mullvad, Proton, Nord, Express, Surfshark; all third-party packet tunnels) | No. Starting Seam's tunnel stops theirs and vice versa. No consumer split-tunnel-by-app exists on iOS. | If it did work it would be the VPN's datacenter IP, which defeats the purpose. | Egress from another device (desktop Seam, Android, a spare device at home). Second choice: time-share (Seam's tunnel when their VPN is off, bridges paused otherwise). Later option: import their WireGuard config into Seam's tunnel so Seam is their VPN client and the exit at once. |
| 6 | **iPhone, built-in IKEv2/IPsec VPN** (configured in Settings or by an app through `NEVPNManager`, "Personal VPN") | Yes, both stay up. Apple documents that a Personal VPN and one packet tunnel coexist. | Phone's real IP only if Seam's extension scopes its egress sockets to the physical interface; otherwise the IKEv2 server's IP. | Supported. Scope sockets to Wi-Fi or cellular in the extension; verify egress IP from the VM. |
| 7 | **iPhone, work VPN** (MDM-managed: device-wide, per-app, or Always-On) | Device-wide packet tunnel: no (same as 5). Always-On (supervised): no, it stops every other session. Per-app only: unconfirmed, Apple sources conflict. | Corporate egress | Do not fight it. Offer desktop or another personal device. Never suggest disabling a work VPN. |
| 8 | **Android, no VPN** | Yes. | Phone's IP | Default flow. |
| 9 | **Android, VPN on, lockdown off** | Seam's foreground service runs (it is not a `VpnService`), but its sockets go through the VPN by default. | VPN's datacenter IP until Seam is excluded | Ask the user to exclude Seam in the VPN app's split tunnelling (Mullvad, Proton, Nord, Express, WireGuard and Tailscale all expose per-app exclusion on Android). Verify by egress IP check, then go green. |
| 10 | **Android, always-on VPN with "Block connections without VPN"** | Excluding Seam now cuts Seam off entirely; binding to the underlying network also fails. | VPN's IP, or no connectivity | Tell the user plainly: either turn off the block switch and exclude Seam, or use another device, or accept VPN egress. |
| 11 | **Android, Tailscale without exit node** | Yes. Only tailnet routes go to the tunnel. | Phone's IP | No action; confirm with the egress check. |
| 12 | **Android, work profile VPN** | Yes for Seam installed in the personal profile: VPNs are per profile. | Phone's IP | No action. |
| 13 | **Desktop (Windows, macOS)** | Seam is an ordinary app. Desktop VPN apps usually have per-app split tunnelling, and the desktop is usually on home broadband. | Home IP when excluded or no VPN | Make the desktop the preferred egress whenever it is online. |

**Bottom line:** on iOS there is no supported way for a consumer app to run a second packet tunnel beside a third-party VPN app, and no way to exempt one app from someone else's tunnel. Coexistence is real only for built-in IKEv2 VPNs, DNS profiles and relays. For everyone else the answer is a different egress device, the customer's own tailnet, or Seam absorbing the VPN role. On Android coexistence is fine and the only issue is routing, which the customer can fix with a per-app exclusion unless lockdown is on.

## 2. iOS coexistence in detail

### 2.1 How many VPN-like things can run at once

- **[Doc]** `NETunnelProviderManager`: "VPN configurations created using NETunnelProviderManager are classified as regular enterprise VPN configurations (as opposed to the Personal VPN configurations created by NEVPNManager). Only one enterprise VPN configuration can be enabled on the system at a time. If both a Personal VPN and an enterprise VPN are active on the system simultaneously, the enterprise VPN takes precedence, meaning that if the routes for the two VPNs conflict then the routes for the enterprise VPN will take precedence. The Personal VPN will remain active and connected while the enterprise VPN is active and connected, and any traffic that is routed to the Personal VPN and is not routed to the enterprise VPN will continue to traverse the Personal VPN." https://developer.apple.com/documentation/networkextension/netunnelprovidermanager
- **[Forum]** Apple DTS (Matt Eaton): "only one NEPacketTunnelProvider can run on the system at one time because they are considered Enterprise VPNs ... Only one Personal VPN can claim traffic at one time." https://developer.apple.com/forums/thread/675507
- **[Doc]** `NEVPNManager.isEnabled`: "Only one Personal VPN configuration can be enabled simultaneously on the system." It also documents `NEVPNConfigurationChangeNotification` for detecting that your configuration was disabled. https://developer.apple.com/documentation/networkextension/nevpnmanager/isenabled
- **[Doc]** Tailscale agrees from the vendor side: "iOS and Android enforce a limit of running only one VPN at a time." https://tailscale.com/kb/1105/other-dns-servers

Every consumer VPN app in the question (Tailscale, Mullvad, Proton, Nord, WireGuard, the NextDNS app, 1.1.1.1) is a packet tunnel provider, so each competes with Seam for the one slot. "Personal VPN" in Apple's vocabulary means only the built-in IKEv2/IPsec client, not "a consumer's VPN".

### 2.2 What each API can and cannot do for a consumer App Store app

Source for the deployment column: Apple TN3134, https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment **[Doc]**

| Mechanism | Consumer device? | Coexists with another vendor's packet tunnel? | Useful to Seam? |
|---|---|---|---|
| `NEPacketTunnelProvider`, destination-IP routing | Yes | No, one enabled at a time | This is the current design. |
| `NEPacketTunnelProvider` in per-app mode | No: "per-app mode requires managed device" | n/a | No. |
| `NEAppProxyProvider` | No: "managed devices only" on iOS. "App Proxy configurations are created exclusively from `com.apple.vpn.managed.applayer` payloads" | n/a | No. |
| `NEVPNManager` Personal VPN (IKEv2/IPsec) | Yes | Yes, with one packet tunnel | Not as Seam's mechanism: it runs Apple's built-in client, there is no Seam code in the data path to forward the VM's traffic out of the phone. It matters only as the customer's VPN (row 6). |
| VPN On Demand (`isOnDemandEnabled`, `NEOnDemandRule*`) | Yes | No effect on the limit; rules apply to the enabled configuration | Useful to restart Seam's tunnel automatically, not to share the slot. |
| `includeAllNetworks`, `excludeLocalNetworks`, `excludeCellularServices`, `excludeAPNs`, `enforceRoutes` | Yes | These are properties of whichever VPN is running | Seam should leave `includeAllNetworks` and `enforceRoutes` off. When the customer's VPN sets them, they stop any app from scoping around it (section 3). |
| `NERelayManager` (iOS 17 relays, MASQUE/HTTP CONNECT proxies) | Yes (app-configurable; user enables) | It is a separate configuration type from VPN | Wrong direction: a relay sends the phone's traffic to a proxy. It gives Seam no long-running process on the phone. |
| `NEDNSSettingsManager` (system encrypted DNS) | Yes; user enables it in Settings | Separate slot | Not for Seam, but it is the escape hatch for DNS-only "VPN" users (row 2). |
| `NEDNSProxyProvider` | No: "supervised devices only" (or per-app on managed devices from iOS 16) | DTS says it "should be compatible" with a packet tunnel, https://developer.apple.com/forums/thread/92042 | No. |
| Content filter (`NEFilterDataProvider`) | Supervised, Screen Time child devices, or managed | n/a | No. |
| URL filter (iOS 26) | Yes | n/a | No, it only filters. |
| `NEAppPushProvider` (Local Push Connectivity) | Yes, but needs a special entitlement granted by Apple on request | Different provider type; coexistence with a VPN is not documented | See section 8.4. A long shot. |
| Always-On VPN | Supervised only | It stops everything else: "When the Always On VPN session activates, it specifically stops any existing sessions ... This includes sessions for normal VPN, Personal VPN, DNS proxy, and content filter." (DTS, thread 92042) | n/a |

Per-app VPN: **[Doc]** "The only way to configure Per-App VPN is by enrolling the device in a Mobile Device Management (MDM) system" (`NETunnelProviderManager` page). **[Forum]** Quinn (Apple DTS), asked how to let specific apps bypass a VPN: "the answer is 'No.' What you need here is per-app VPN ... and that's not supported outside of managed environments." https://developer.apple.com/forums/thread/125190

Per-app work VPN beside Seam's tunnel: unconfirmed. Eaton said a second vendor's per-app VPN would not start while a device-level enterprise VPN is connected (https://developer.apple.com/forums/thread/130626); Quinn said his understanding is that Personal and managed VPN are compatible but he had not researched it recently (https://developer.apple.com/forums/thread/112941). Treat as unknown until tested on a managed device.

### 2.3 A caution about the packet tunnel itself

**[Doc]** Apple TN3120 lists unsupported uses of packet tunnel providers, including: "Do not use a packet tunnel provider to host a network listener or proxy server. There is no reasonable alternative here ... This path is simply not a recommended use case for a packet tunnel provider or any other Network Extension." https://developer.apple.com/documentation/technotes/tn3120-expected-use-cases-for-network-extension-packet-tunnel-providers

Seam's iPhone design is an exit node, which is close to that description. Tailscale ships exactly this on iOS and tvOS ("Run Exit Node", https://tailscale.com/docs/features/exit-nodes/how-to/setup), so App Review has accepted it at least once, but Tailscale's tunnel is also a genuine VPN. **[Inferred]** A Seam tunnel that carries no traffic for the phone itself is more exposed to an App Review objection than one that is also a real VPN. This strengthens the "Seam absorbs the VPN role" option in section 8.1.

### 2.4 DNS-only users (NextDNS and similar)

- **[Doc]** `NEDNSSettingsManager`: the app defines a DNS configuration and "the user needs to enable it in the Settings app". It is a different configuration type from a VPN.
- **[Forum]** NextDNS's known-issues thread reports that when a VPN is connected the encrypted DNS profile is ignored in favour of the DNS server the VPN advertises. https://help.nextdns.io/t/35hlk1r/known-issues-with-iosmacos-system-encrypted-dns-doh-support
- **[Inferred]** If Seam's tunnel supplies no DNS settings and claims no default route, the system resolver (including the customer's DNS profile) should stay in effect. This must be tested with a NextDNS profile and test.nextdns.io before the app recommends it.

## 3. iOS without a Network Extension

### 3.1 Can an app's own sockets go around the user's VPN?

- **[Doc]** Apple, "Routing your VPN network traffic": "if an app creates a network connection that routes traffic over a specific network interface, called scoping, then it supersedes the system routing table." And for `enforceRoutes`: "This property supersedes the system routing table and scoping operations by apps." And for `includeAllNetworks`: "the system scopes network connections, with certain exceptions, to the VPN tunnel." https://developer.apple.com/documentation/networkextension/routing-your-vpn-network-traffic
- **[Forum]** Apple DTS: "it's perfectly feasible for clients to force traffic to run over a specific interface", and making a VPN the default route "won't affect traffic that's been forced to run over a specific interface." https://developer.apple.com/forums/thread/122330 . In a second thread an Apple engineer says `includeAllNetworks` "will solve the WhatsApp issue" (WhatsApp traffic leaving over cellular beside a VPN). https://developer.apple.com/forums/thread/134173
- The APIs: `NWParameters.requiredInterfaceType` ("An interface type to require on connections and listeners"), `prohibitedInterfaceTypes`, `requiredInterface` (https://developer.apple.com/documentation/network/nwparameters), or `IP_BOUND_IF` on BSD sockets.

So: **yes, when the user's VPN is an ordinary default-route tunnel, a socket scoped to Wi-Fi or cellular leaves by the real network. No, when the VPN sets `includeAllNetworks` or `enforceRoutes`.** Which vendors set those flags:

- Mullvad iOS does not set `includeAllNetworks` **[Doc]**: https://mullvad.net/en/blog/2025/3/26/why-we-still-dont-use-includeallnetworks
- ExpressVPN's "Advanced Kill Switch" and Proton's iOS kill switch behave like `includeAllNetworks` (no LAN access, no exceptions) but neither vendor names the API **[Inferred]**. https://protonvpn.com/support/what-is-kill-switch , https://www.expressvpn.com/support/knowledge-hub/how-to-use-split-tunneling-on-ios/
- Tailscale iOS: not documented either way.

### 3.2 Why this does not rescue the design

Scoping solves routing, not lifetime. With the user's VPN holding the packet tunnel slot, Seam has no process that stays alive:

- **[Forum, Apple DTS reference post "iOS Background Execution Limits"]** "Its default behaviour is to suspend your app shortly after the user has moved it to the background; this suspension prevents the process from running any code." The post states there is no general-purpose mechanism for "Running code continuously in the background", "at some specific time", or "periodically at a guaranteed interval", and that app refresh may grant no time at all. `BGProcessingTaskRequest` is "typically delivered overnight"; `BGContinuedProcessingTask` (iOS 26) only continues user-visible work the user started. https://developer.apple.com/forums/thread/685525
- **[Inferred, from general platform knowledge, not that post]** A background task assertion buys on the order of 30 seconds; silent pushes are rate-limited; PushKit VoIP pushes must report a call to CallKit. None of these can hold a relay open.
- The packet tunnel extension is the one consumer mechanism the system keeps running, which is why Tailscale and Seam both rely on it.

**[Inferred]** What scoping does buy:
1. **Row 6 (IKEv2 Personal VPN):** Seam's extension stays alive beside it and scopes egress to the physical interface.
2. **Foreground-only sessions:** while Seam is on screen, the main app can run the relay itself over scoped sockets, beside a VPN that lacks `includeAllNetworks`. That is enough for an interactive task such as the first bridge login or a QR-code pairing done from a residential IP, not for steady bridging.
3. **Cellular as a second path:** `requiredInterfaceType = .cellular` gives carrier egress even on Wi-Fi with a VPN up, at the cost of the customer's data plan.

## 4. What is the phone's egress IP when a VPN is on?

- Full-tunnel commercial VPN: the provider's datacenter IP. Routing bridges through it is no better than 312.dev's datacenter, and arguably worse because those ranges are shared with abuse traffic. **[Inferred]**
- Tailscale without an exit node: **[Doc]** "Without an exit node, traffic is routed only between devices in your tailnet, and public internet traffic uses the device's local connection." https://tailscale.com/docs/features/exit-nodes
- Tailscale using an exit node: the exit node's IP. **[Doc]** "Allow Local Network Access" only exempts the local LAN. Tailscale also states "Exit nodes only support one VPN at a time. The split tunnel workaround does not work for devices using exit nodes." https://tailscale.com/kb/1105/other-dns-servers

### Split tunnelling available to consumers on iOS

| Provider | iOS | Source |
|---|---|---|
| Mullvad | None. "Will you add split tunneling to the iOS / iPadOS app? It is not possible to do this currently." | https://mullvad.net/en/help/split-tunneling-with-the-mullvad-app **[Doc]** |
| Proton VPN | Not found in Proton's documentation for iOS; secondary sources say Windows and Android only. Unconfirmed. | https://protonvpn.com/support/protonvpn-split-tunneling |
| NordVPN | Not confirmed from Nord's own docs; secondary sources say no. Unconfirmed. | n/a |
| ExpressVPN | By destination only: individual IPv4 addresses, no domains, no ranges, no apps. Requires the Advanced Kill Switch off. | https://www.expressvpn.com/support/knowledge-hub/how-to-use-split-tunneling-on-ios/ **[Doc]** |
| Surfshark | "Bypasser" on iPhone since late 2024, by website. | https://www.techradar.com/pro/vpn/surfshark-launches-bypasser-for-its-iphone-vpn-app (press, not vendor doc) |
| Windscribe | None, citing iOS restrictions. | https://windscribe.com/knowledge-base/articles/why-doesn't-the-windscribe-ios-app-have-split-tunneling |
| Tailscale | No per-app control on iOS. | https://tailscale.com/kb/1105/other-dns-servers |

The reason is structural: a consumer packet tunnel routes by destination IP only (section 2.2). Destination-based exclusion cannot help Seam anyway, for two reasons. First, the destinations are WhatsApp, Google and Meta address space, which is large, shared and changing (ExpressVPN's own page warns the feature "will not work reliably for large websites"). Second and decisive: excluding destinations fixes routing but Seam still has no running tunnel while theirs holds the slot.

## 5. Tailscale-specific paths

### 5.1 Using the customer's tailnet instead of Seam's extension

Possible, with manual steps. Two shapes:

**A. Bridge VM joins the customer's tailnet.**
1. Customer creates an auth key in their admin console and pastes it into Seam (or Seam shows a login URL for the VM that the customer approves).
2. Customer picks the exit node: an existing home exit node, or the iPhone via Exit Node > Run Exit Node. **[Doc]** iOS, tvOS and Android can all advertise: https://tailscale.com/docs/features/exit-nodes/how-to/setup
3. Customer approves it: Machines > the device > "Edit route settings" > "Use as exit node". **[Doc]** same page. (`autoApprovers` in the policy file removes this step.)
4. VM runs `tailscale set --exit-node=<device>`.
- **[Doc]** "By default, any user in your tailnet can use a configured exit node"; a grant to `autogroup:internet` restricts it.
- **[Inferred]** The VM becomes a device inside the customer's private network. With a default allow-all policy it can reach their other devices and they can reach it. Seam should hand the customer a tag and a policy snippet that limits the VM to `autogroup:internet`, and the VM should run with shields up.

**B. Customer shares the exit node into a 312.dev tailnet.**
- **[Doc]** Sharing supports exit nodes: "Share the machine ... allowing the recipient to use it as an exit node. Ensure the Allow use as an exit node option is checked." A shared machine "can receive incoming connections ... but cannot start connections", which is the right direction. https://tailscale.com/docs/features/sharing
- **[Doc]** Blockers for a hosted service: "A machine cannot be shared with a tag or accessed by tagged machines on another tailnet, as only users can accept machine shares", and a shared node is visible only to the one recipient user. So each customer's VM would have to be logged in as a distinct human-style user, not a tagged server. Shape A is the practical one.

**Best case:** a customer who already runs an always-on exit node at home (Apple TV, NAS, Raspberry Pi, router). The VM uses that node. Residential egress around the clock, the phone is not involved, and the one-VPN limit never arises.

### 5.2 iPhone as exit node while using another exit node or VPN

- Another VPN: no, one packet tunnel (section 2.1).
- Another exit node: **[Doc, Android]** Tailscale v1.68.0: "Running as an exit node and using an exit node are now mutually exclusive". https://github.com/tailscale/tailscale/releases/tag/v1.68.0 . The same note is listed under Android, not iOS; I found no iOS statement. **[Inferred]** the same holds on iOS. So a customer who routes their iPhone through Mullvad-on-Tailscale or a home exit node cannot also offer the phone as an exit.
- Reliability of an iPhone exit node: Tailscale documents the tight memory budget for its iOS extension (https://tailscale.com/blog/go-linker); developers report about 50 MB for packet tunnels on recent iOS, which Apple does not publish (https://developer.apple.com/forums/thread/73148). I found no Tailscale documentation on battery cost or lock-screen behaviour of an iPhone exit node. Seam's own extension has the same constraint.

### 5.3 Can Seam drive the Tailscale app?

- **[Doc]** Shortcuts actions exist: Connect, Disconnect, Toggle, Get Status, Set Tailscale DNS, Use Exit Node, Stop Using Exit Node, Find Devices, Ping, Send File, Switch Accounts. "On iOS, you must unlock your device before using an exit node action." https://tailscale.com/docs/features/mac-ios-shortcuts
- There is **no** action for "Run Exit Node", and no documented URL scheme. Seam cannot invoke another app's Shortcuts actions silently in any case; the user would run a shortcut.
- The Tailscale HTTP API can create auth keys and approve routes, but only with the customer's API key or OAuth client. Asking a consumer to mint one is more friction and more trust than the manual steps.
- Verdict: the user does it by hand. Seam can deep-link to the admin console pages and verify each step from the VM side (did the node appear, is the exit node offered, what is the egress IP).

## 6. Android coexistence

- **[Doc]** One VPN at a time: "There's only one active service per user or profile. Starting a new service automatically stops an active service." Seam's foreground-service tunnel is not a `VpnService`, so it does not take the slot. https://developer.android.com/develop/connectivity/vpn
- **[Doc]** Default routing: "By default, all traffic from apps is forwarded through the VPN interface and it is not possible for apps to side-step the VPN." (`VpnService.Builder.allowBypass`) https://developer.android.com/reference/android/net/VpnService.Builder . So with a full-tunnel VPN up, Seam's sockets leave by the VPN.
- **[Doc]** Per-app exclusion is the VPN app's choice: "Denied applications will use networking as if the VPN wasn't running." (`addDisallowedApplication`). The lists are fixed when the interface is established, so the customer's VPN reconnects when they change it.
- **[Doc]** Lockdown: "When non-VPN traffic is blocked, apps that aren't in an allowed list or in a disallowed list lose their network connection." And: "Apps that bind to a specific network don't have a connection when somebody blocks traffic that doesn't go through the VPN." So with "Block connections without VPN" on, excluding Seam cuts it off, and binding does not help. ExpressVPN documents the same from the user side: https://www.expressvpn.com/support/troubleshooting/android-block-connections-without-vpn/
- **[Doc]** Bypass by binding (`ConnectivityManager.bindProcessToNetwork`, `Network.bindSocket`) works only if the VPN app called `allowBypass()` and lockdown is off. **[Inferred]** Most privacy VPNs do not call it, so Seam should attempt a bind to the underlying Wi-Fi or cellular `Network`, treat failure as normal, and fall back to asking for an exclusion.
- **[Doc]** Work profile: "Each user (or work profile) can run a different VPN app", so a work-profile VPN does not capture a personal-profile Seam.
- **[Doc]** Detection: `NetworkCapabilities.hasTransport(TRANSPORT_VPN)` on the active network ("Indicates this network uses a VPN transport"). https://developer.android.com/reference/android/net/NetworkCapabilities , https://developer.android.com/training/basics/network-ops/reading-network-state . It says a VPN is the default network for Seam, not what IP it exits from; pair it with the egress check in section 7.

## 7. Detection and customer-facing handling

### 7.1 The one check that matters: observed egress

The VM is the authority. Have the phone open an egress-path connection (the same socket options the relay uses) to an echo endpoint 312.dev controls, and classify the source address:

- ASN and hosting classification from a local database (MaxMind GeoLite2 ASN or IPinfo ASN, both downloadable, so no per-customer lookups leave 312.dev).
- Known lists: Apple publishes Private Relay egress ranges at https://mask-api.icloud.com/egress-ip-ranges.csv ; Mullvad publishes its relay list through its API.
- Result classes: residential or mobile carrier (green), hosting or VPN (red), unknown (amber, allow with a note).
- Re-run on every network change and periodically; a VPN can be switched on at any time.

This works identically on iOS, Android and desktop, and it is the only signal that measures what WhatsApp and Google will actually see.

### 7.2 Local hints (to explain the result, not to decide it)

- **iOS:** there is no supported API to ask "is some other VPN active". Seam can observe its own configuration: `NEVPNStatusDidChange`, and after `loadFromPreferences` whether `isEnabled` went false, which is the documented sign that the user enabled another VPN. `NWPathMonitor` can show an `.other` interface on the path (documented as "virtual networks or networks of unknown types"). Heuristics such as looking for `utun`/`ipsec` names or scoped proxy keys are in wide use but Apple DTS has warned that `utun` interfaces exist for non-VPN reasons (https://developer.apple.com/forums/thread/81150), so use them only to choose wording.
- **Android:** `TRANSPORT_VPN` (section 6), plus the result of the trial bind.
- **Seam cannot learn which VPN app it is** on iOS. On Android, package visibility rules limit this too. Ask the customer to pick their VPN from a list so the instructions can be specific.

### 7.3 Customer-facing states

1. **All clear:** "Your bridges go out through this phone's connection."
2. **Android, VPN detected, egress is a VPN address:** "Your VPN is routing Seam's bridge traffic through its servers, which messaging networks often flag. Exclude Seam from the VPN: [steps for the chosen VPN]. We will re-check automatically." Then a live re-check.
3. **Android, lockdown on:** "Your phone blocks all traffic outside the VPN, so Seam cannot be excluded while 'Block connections without VPN' is on. Choose: turn that switch off and exclude Seam; use another device; or keep VPN egress (higher risk of the network logging you out)."
4. **iPhone, another VPN took the slot:** "iPhone allows one VPN at a time, and [Seam's tunnel is off because another VPN is on]. Your bridges are paused, not disconnected." Options in order: use your computer; use another phone or a device at home; use your Tailscale network (if they picked Tailscale); switch Seam's tunnel back on now; datacenter egress (explicit opt-in with the risk stated).
5. **iPhone, IKEv2 VPN beside Seam, egress check red:** treat as a Seam bug in socket scoping, not a customer problem; fall back and report.

## 8. Other approaches

### 8.1 Seam becomes the customer's VPN client (largest win for row 5)

**[Inferred]** Since only one packet tunnel may run, the one that runs can do both jobs. Seam's extension could import a WireGuard configuration (Mullvad, Proton, IVPN and self-hosted WireGuard all issue them) and carry the phone's own traffic to the customer's VPN provider, while sending bridge traffic out of sockets scoped to the physical interface. The customer keeps their VPN, Seam keeps residential egress, and the tunnel is a genuine VPN in TN3120's terms. Costs: a WireGuard implementation inside the roughly 50 MB extension budget, support burden for someone else's VPN, loss of provider-app features (server picker, multihop, DAITA), and it does not cover Tailscale, NextDNS-app or work VPNs. For NextDNS the same trick is trivial: Seam's tunnel can carry DNS-over-HTTPS settings pointing at the customer's NextDNS endpoint.

### 8.2 Any of the customer's devices as egress (recommended baseline)

Treat egress as a pool: desktop Seam (best: usually home broadband, usually no lockdown, long uptime), Android phone, iPhone. The VM uses whichever is connected and classified residential, and pauses bridges when none is. An old Android phone left on home Wi-Fi with Seam installed is a zero-cost always-on exit and needs nothing but Seam.

### 8.3 The customer's router or home network

Nothing can be done with a stock router without installing software, which breaks the "only Seam" rule. Tailscale-capable routers and Apple TVs are covered by section 5.1.

### 8.4 Local Push Connectivity (`NEAppPushProvider`)

**[Doc]** A second kind of long-running extension on consumer iOS: "When a user's iOS device joins a Wi-Fi network that has an SSID matching a configured SSID ... the system launches your app extension", and it "continues to run in the background, as long as the device joins the matching SSID." https://developer.apple.com/documentation/networkextension/local-push-connectivity . In principle it could hold the relay while the phone is on home Wi-Fi, beside the customer's VPN. Against it: the entitlement must be requested from Apple; the documentation says to "limit your functionality within the push provider extension to delivering local notifications and CallKit alerts"; coexistence with a VPN and the ability to scope around it are undocumented. I would not plan on this. Listed for completeness.

### 8.5 Carrier-grade NAT and IPv6

- CGNAT is harmless here: the phone only makes outbound connections, and carrier CGNAT pools are among the least likely addresses to be blocked because one address fronts many real subscribers. **[Inferred]**
- IPv6-only cellular (NAT64/DNS64) is a real implementation trap: **[Doc]** Apple requires apps to work on IPv6-only networks and synthesises addresses only through the high-level APIs or `getaddrinfo`. The exit code in the extension must connect by hostname or through Network framework, not to raw IPv4 literals on BSD sockets. https://developer.apple.com/support/ipv6/
- The egress IP will change as the phone moves between Wi-Fi and cellular. That matches how these networks see a real phone, but each bridge's tolerance for mid-session IP changes should be tested. **[Inferred]**

### 8.6 Letting the VPN provider be the egress

A "dedicated IP" from a VPN provider is still an address in a hosting network; it removes the shared-reputation problem but not the datacenter classification. "Residential IP" add-ons are resold proxy capacity of mixed provenance. Neither is documented by WhatsApp or Google as acceptable, and I found no authoritative source on how either scores them. **[Inferred]** Offer "use my VPN's address" only as an explicit customer choice with the risk stated, never as a default.

### 8.7 iCloud Private Relay

- **[Doc]** WWDC21 session 10096: Private Relay applies to "all web browsing in Safari, all DNS name resolution queries, and a small subset of traffic from apps. Specifically, this will include all insecure HTTP traffic, such as TCP port 80." https://developer.apple.com/videos/play/wwdc2021/10096/
- **[Doc]** "if your app provides a network extension to add VPN or app-proxying capabilities, your extension won't use Private Relay and neither will app traffic that uses your extension." Also in the Personal VPN docs: "When a VPN configuration is active, connections use the VPN instead of iCloud Private Relay. Network Extension providers also don't use iCloud Private Relay." https://developer.apple.com/documentation/networkextension/personal-vpn
- Consequence: Private Relay does not touch Seam's tunnel or the bridges' TLS traffic, and it is not a VPN that takes the packet tunnel slot. Two cautions **[Inferred]**: any plain-HTTP or system-resolver DNS done by the main app rather than the extension would be relayed, so keep the egress check on the same code path as the relay; and Private Relay being on is not a reason to show the VPN warning.

## 9. Recommended product design

### 9.1 Principles

1. **Egress is a pool of the customer's devices, not "the phone".** Desktop first when online, then Android, then iPhone.
2. **The VM measures egress and decides.** Local VPN detection only chooses the wording.
3. **Bridges pause rather than fall back silently.** Datacenter egress is an explicit per-customer opt-in.
4. **Never tell a customer to turn off a work VPN or a kill switch without stating what they give up.**

### 9.2 Onboarding flow

1. "Which devices will carry your bridges?" with the desktop pre-selected if Seam is installed there.
2. Per device, run the egress check and show the result as a row: device, network, verdict.
3. If red on Android: ask which VPN, show that VPN's per-app exclusion steps, re-check live. If lockdown is detected by failure after exclusion (no connectivity), show state 3 from section 7.3.
4. If iPhone and the tunnel cannot stay enabled: ask "Do you use another VPN on this iPhone?" and branch:
   - Tailscale: offer "Use my Tailscale network" (section 5.1 A) with a guided checklist that the VM verifies step by step.
   - NextDNS or other DNS-only app: guide the move to a DNS profile, then enable Seam's tunnel.
   - Built-in IKEv2: nothing to do; confirm green.
   - Commercial VPN app: explain the one-VPN rule in one sentence; offer another device; offer "Seam only when my VPN is off"; offer datacenter egress with the warning.
   - Work VPN: offer another device only.
5. Persist the customer's choice so the app does not nag on every VPN toggle.

### 9.3 Steady state

- Status row in Seam Plus settings: current egress device, network type, verdict, last check.
- When the active egress device disappears, the VM fails over to the next green device; with none, bridges pause and one notification says why and what resumes them.
- On iPhone, set on-demand rules so Seam's tunnel restarts by itself whenever it is the enabled configuration. When the customer's other VPN is switched off, Seam can re-enable its own configuration only while the app is running, so the notification should open the app.

### 9.4 Build order

1. Egress classification on the VM plus the multi-device pool and pause semantics. This fixes every Android case and makes every iOS VPN case degrade safely.
2. Android VPN handling: trial bind, exclusion guides, lockdown messaging.
3. iPhone: IKEv2 coexistence with scoped sockets; DNS-profile guidance.
4. Tailscale "use my tailnet" path.
5. WireGuard import into Seam's tunnel, only if demand from commercial-VPN iPhone users justifies it.

## 10. Open questions (each needs a device test or a decision)

1. **App Review:** will Apple accept a packet tunnel whose only job is reverse egress, given TN3120's "do not host a ... proxy server" line? Tailscale's exit node is precedent but not a guarantee. This is the largest risk to the whole iPhone design, independent of VPN coexistence.
2. With an IKEv2 Personal VPN as default route, do sockets in Seam's extension scoped with `requiredInterfaceType` really exit by the physical interface? What if that IKEv2 profile sets `includeAllNetworks`?
3. Does a Seam tunnel that sets no DNS and no default route leave a customer's encrypted-DNS profile in effect?
4. Does an MDM per-app work VPN coexist with Seam's device-wide packet tunnel? Apple's forum statements conflict.
5. Is "running as and using an exit node are mutually exclusive" true on Tailscale iOS as it is documented for Android?
6. Battery and memory cost of an iPhone exit node under real bridge load, for both Seam's extension and Tailscale's. No vendor numbers exist.
7. Which Android VPN apps call `allowBypass()`? Determines whether the trial bind ever succeeds.
8. Do Proton and NordVPN offer any iOS split tunnelling today? Not confirmed from their own documentation.
9. How do WhatsApp, Google Messages and Meta react to an egress IP that hops between home Wi-Fi, carrier and desktop? Needed to set failover hysteresis.
10. Product decision: is paused bridging acceptable to customers, or is datacenter fallback with a warning the better default for some networks?
