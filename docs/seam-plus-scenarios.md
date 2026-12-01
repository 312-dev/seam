# Seam Plus: scenario playbook, liability strategy and design requirements

Researched 2026-11-28. Research and analysis only; nothing built, nobody contacted, no accounts made.

**Not legal advice.** Every legal point here is an engineering-informed suggestion for a lawyer to review. Items that most need counsel are marked **[Counsel]**.

Evidence tags: **[Verified]** means read in the cited source today. **[Reported]** means secondary coverage or forum posts. **[Inferred]** means my reasoning, to be tested before it is relied on. **[Unverified]** means I could not confirm it and say so.

Severity and likelihood use Critical / High / Medium / Low. Severity is the damage if it happens; likelihood is over the first year at a few hundred customers.

## Findings that change the plan (read these first)

1. **Railway's Acceptable Use Policy is the largest open risk, and it is not settled in our favour.** The policy bans "operating proxies or anonymization services, or running bots or scrapers that violate applicable terms of service" and "reselling compute resources" [Verified: https://railway.com/legal/acceptable-use , https://railway.com/legal/fair-use]. Railway staff have said a "Mirrors / Userbots" item targets Telegram userbots (clients logged in as a user account), as opposed to the official Bot API [Reported: https://station.railway.com/questions/clarification-regarding-railway-fair-use-3e9bff68]. A mautrix puppeting bridge is a client logged in as the user's account. Railway also says "We don't pre-approve specific workloads as compliant" [Reported: https://station.railway.com/questions/telegram-mt-proto-proxy-allowed-bf7b570d], enforces with automated detection, and some restricted users were told a restriction "cannot be reversed" [Reported: search summary of Station threads]. A restriction lands on the **customer's** workspace, with their data in it.
2. **The kickback requires a publicly listed template.** "Private and unpublished templates are not eligible", and templates that violate the terms "may be removed and kickback payments deemed ineligible" [Verified: https://docs.railway.com/templates/kickbacks]. So the revenue model requires putting the stack in Railway's public marketplace, where Railway and the bridged networks can read it. That collides with the "stay quiet about bridges" rule.
3. **A kernel firewall kill switch is probably not possible on Railway.** Railway containers have no TUN device, so Tailscale runs in userspace networking mode, as a SOCKS5/HTTP proxy [Reported: https://railway.com/deploy/tailscale-vpn ; Verified concept: https://tailscale.com/docs/concepts/userspace-networking]. Without a TUN device and `CAP_NET_ADMIN` there is no netfilter rule to "drop anything not going through the exit node". The kill switch becomes "every bridge is configured to use only the proxy, and the proxy fails closed", which is weaker: any code path in a bridge that ignores the proxy setting leaks a datacenter IP. **This must be proven on Railway before anything else is built.**
4. **The stored Railway refresh token is a master key to every customer's messages.** `project:member` maps to the Editor role: it can deploy and change settings but "destructive actions are excluded" [Verified: https://docs.railway.com/reference/project-members]. Deploying is enough: whoever holds the token can deploy an image that reads the database and the bridge sessions. "312.dev cannot see your messages" is therefore a policy statement, not a technical fact, and counsel and the privacy policy must treat it that way.
5. **The published privacy policy does not cover Seam Plus.** As fetched today, https://seam.312.dev/privacy scopes itself to the Android app, says 312.dev holds nothing about users, does not mention the website, Railway tokens, law enforcement, or retention beyond a 7-day gateway error log, and lists a personal Gmail address as the contact [Verified]. Seam Plus needs its own terms and privacy notice before the first customer.
6. **The egress design is, read uncharitably, a detection-evasion feature.** `seam-plus.md` itself says datacenter IPs are what "those networks flag and ban". Internal docs are discoverable in litigation. The design can be described truthfully as "your traffic leaves from your own home network, like your own devices", and that is how every document, internal and public, should describe it from now on. **[Counsel]**
7. **The DMA does not legalise bridges.** Article 7 gives rights to *providers* of messaging services who sign an agreement with Meta under its reference offer, for users in the European Region; it gives nothing to individual users or unofficial clients [Verified: https://digital-markets-act.ec.europa.eu/developer-portal/messaging-interoperability_en ; https://about.fb.com/news/2025/11/messaging-interoperability-whatsapp-enables-third-party-chats-for-users-in-europe/]. It is a possible future legitimate path, not a present defence.
8. **I could not confirm that Element dropped Element One's bridges.** See section 4.2. The premise in the brief may be wrong; what is documented is the Matrix.org Foundation retiring its Slack bridge for cost and maintenance reasons.

---

## 1. Top-10 risk summary

| # | Risk | Severity | Likelihood | Why it ranks here | First mitigation |
|---|---|---|---|---|---|
| 1 | Railway objects to bridge workloads: customer workspaces restricted, template delisted, kickback voided | Critical | Medium to High | AUP text plausibly covers it; no pre-approval; enforcement hits the customer's account and data | Get Railway's position in writing through the partner channel before launch; keep the stack portable to any Docker host; agent-run off-platform backups |
| 2 | Control-plane breach leaks Railway refresh tokens: attacker deploys into every customer project, reads messages, hijacks bridged accounts | Critical | Low to Medium | One store holds deploy rights to all customers | Keep the OAuth client secret and the token ciphertext in separate trust domains; offer a no-stored-token mode; single revocation lever; customer-visible deploy log |
| 3 | Kill switch leaks a datacenter IP (no TUN on Railway, proxy-only enforcement) | High | Medium to High until proven otherwise | A leak is what gets accounts flagged, the exact harm the product promises to avoid | Prove fail-closed egress on Railway per bridge; otherwise choose a host with real network namespaces |
| 4 | Meta, Google or another network sends 312.dev a cease and desist, or sues (ToS inducement, tortious interference, CFAA after notice, trademark) | High | Low to Medium, rising with visibility | Precedent: Barinsta, WhatsAPI, Power Ventures | Decide the comply-fast policy now; per-network removal switch; no network names in ads; customer-as-operator terms |
| 5 | Customer's bridged account is logged out, restricted or banned and they blame Seam | Medium to High | High | Inherent to unofficial clients; happens to self-hosters too | Explicit per-network risk acknowledgement at enable time; no "safe" claims; evidence log of consent |
| 6 | Bad update or failed migration hits every customer; data lost because Hobby has no volume backups | High | Medium | One maintainer, many upstreams, fleet auto-update | Staged rings, pre-update snapshot by the agent, automatic rollback, pinned digests |
| 7 | Economics: kickback is cents per customer per month while support is hours | High (business) | High | 15 to 25% of a roughly 5 to 15 USD monthly bill [Inferred] is about 0.75 to 3.75 USD | Price a management subscription from day one; self-serve diagnostics; community support; say "no SLA" |
| 8 | Bus factor of 1, plus upstream concentration (mautrix is largely one maintainer's work, now inside Beeper/Automattic) | High | Medium | A week of absence during a protocol break strands everyone | Stack must run with the control plane dead; documented eject path; continuity plan; pinned known-good versions |
| 9 | Store collateral: Apple or Google links Seam the app to Seam Plus and applies the "access a service in a way that violates its terms" rules | Medium to High | Low to Medium | Same publisher, same brand, a link in the app | Keep the app a plain Matrix client; neutral "Get a server" link at most; separate reviewer notes prepared |
| 10 | Legal paperwork gap: no Seam Plus terms, privacy notice, law-enforcement policy, DMCA agent or abuse contact | Medium | Certain today | Fetched policy covers the Android app only | Draft the documents in section 3 before any customer; counsel review |

Also watch: abuse of customer servers (spam, illegal content) tainting the shared domain; Tailscale changing its free plan; a single customer's exit node being someone else's network.

---

## 2. Scenario playbook

Format per scenario: Trigger, Detection, Impact, Handling (with the customer-facing message), Prevention, Liability, Severity / Likelihood.

Standing rules that many scenarios lean on, stated once:

- **Pause, never fall back.** Any doubt about egress pauses bridging. Datacenter egress is never automatic.
- **The agent is autonomous.** Kill switch, health checks, failover and pause all run inside the customer's project with no call to 312.dev.
- **Every 312.dev action against a customer project is logged where the customer can read it.**
- **Messages to customers say what happened, what is paused, what is safe, and the one thing to do next.** No blame, no promises about third-party networks.

### 2.1 Onboarding

#### O1. No Railway account, or no payment method

- **Trigger:** The customer clicks "Sign in with Railway" with no account, or has one on the Free/Trial tier with no card.
- **Detection:** OAuth returns a new user; Railway API shows the workspace plan and whether deploys are allowed.
- **Impact:** Cannot deploy, or deploys and stops when the trial credit ends (Trial is 5 USD of credit [Reported: https://docs.railway.com/pricing/plans]).
- **Handling:** Preflight screen before deploy: plan, estimated monthly cost, "this stack needs a paid Railway plan". Message: "Your Railway account is on the trial. The stack will stop when the trial credit runs out. Add a payment method in Railway, then come back; nothing has been deployed yet."
- **Prevention:** Never deploy onto a plan that cannot sustain the stack. Show the cost estimate with a range, not a point figure.
- **Liability:** Railway is the merchant. Terms: 312.dev does not set, collect or refund hosting charges. Do not quote a price as a promise: "typically", with the date measured.
- **Sev / Lik:** Low / High.

#### O2. Trial or Hobby credit runs out mid-life

- **Trigger:** Trial expires, or Hobby usage exceeds what the customer expected.
- **Detection:** Railway API service status; agent heartbeat stops; Railway emails the customer.
- **Impact:** Stack stops. Bridges disconnect. WhatsApp linked-device sessions lapse if the bridge stays offline long enough (Element's docs cite a 14-day phone check-in rule [Verified: https://docs.element.io/latest/element-support/bridges/using-the-whatsapp-bridge/]). Railway data retention after expiry is tiered: 30 days Free/Trial, 60 Hobby, 90 Pro after cancellation [Reported: search summary of Railway pricing docs; verify].
- **Handling:** Site banner plus email: "Your Railway project has stopped because the account has no credit. Your data is kept by Railway for a limited time. Restart it from Railway's billing page. Messages sent to you while it is stopped may not be delivered to Seam; your phone's own apps still have them."
- **Prevention:** Weekly usage estimate in the dashboard; warn at 80% of any usage limit the customer set.
- **Liability:** Customer's account, Railway's billing. 312.dev's duty is only to not misstate cost.
- **Sev / Lik:** Medium / High.

#### O3. OAuth consent declined, or the wrong workspace or project selected

- **Trigger:** The customer cancels consent, or grants a project other than the Seam one, or grants a team workspace owned by an employer.
- **Detection:** OAuth error, or the granted project list does not include the deployed project. Railway lets users "pick from projects across all their workspaces" and the app gets only those [Verified: https://docs.railway.com/integrations/oauth/scopes-and-user-consent].
- **Impact:** No management possible; or 312.dev holds access to an unrelated project it should not have.
- **Handling:** If the grant includes projects that are not Seam stacks, **do not touch them and do not keep the grant**: show "You shared projects Seam does not need. Please reconnect and select only your Seam project", and re-run consent with `prompt=consent`. If a team workspace: warn that workspace admins can read the stack.
- **Prevention:** Request the narrowest scope that works (`project:member` on one project plus `offline_access`). Order of operations matters: deploy first through the template link, then ask for access to that one project.
- **Liability:** Over-broad access is pure downside. Terms: 312.dev acts only on the project the customer designates. Design: the control plane stores the single project ID and refuses API calls for any other.
- **Sev / Lik:** Medium / Medium.

#### O4. Template deploy fails or the region is unavailable

- **Trigger:** Image pull failure, volume provisioning failure, region capacity, Railway incident.
- **Detection:** Deployment status via API; agent never checks in.
- **Impact:** Customer is billed for partial resources and has nothing working.
- **Handling:** Automatic retry once; then a visible failure with the Railway deployment log link and a "remove what was created" button the customer presses (Editor role cannot delete, so the customer does it in Railway). Message: "The deploy did not finish. Nothing of yours is at risk. Retry, or remove the project in Railway to stop any charges."
- **Prevention:** Nightly canary deploy of the template into a 312.dev test project; region picker defaults to one known-good region.
- **Liability:** Low. Do not leave orphaned billable services without telling the customer.
- **Sev / Lik:** Low / Medium.

#### O5. Kickback is not attributed to the deploy

- **Trigger:** The stack is created through the API instead of the marketplace template flow, or Railway changes attribution rules.
- **Detection:** Kickback dashboard shows no earnings for known deploys.
- **Impact:** No revenue; the customer is unaffected.
- **Handling:** Confirm the attribution rule with Railway before building the deploy path [Unverified: whether API-driven template deploys earn kickbacks].
- **Prevention:** Do not let kickbacks be the only revenue line.
- **Liability:** None to customers. **[Counsel]** Disclose the kickback to customers (FTC endorsement and affiliate disclosure norms): "312.dev earns a share of what you pay Railway."
- **Sev / Lik:** Medium (business) / Medium.

#### O6. Tailscale is not set up, or the login link is never approved

- **Trigger:** The customer has no tailnet, or abandons the login link.
- **Detection:** Agent reports tailscaled state `NeedsLogin` past a timeout. Note [Reported]: a Railway container can crash-loop while `tailscale up` waits for login (https://railway.com/deploy/tailscale-vpn); the agent must supervise tailscaled so this does not restart the whole service.
- **Impact:** Homeserver works; bridges stay paused.
- **Handling:** State machine with a clear "Egress: not connected" row. Message: "Your server is running. Bridges stay off until it can send traffic through a device you own. Step 1 of 3: create a free Tailscale account."
- **Prevention:** Make egress setup a first-class step with a live check, and let the customer finish later.
- **Liability:** 312.dev holds no Tailscale credential. Terms: the tailnet is the customer's; 312.dev never joins it, the customer's own server does.
- **Sev / Lik:** Low / High.

#### O7. No exit node exists, or it is not approved

- **Trigger:** No device advertises as exit node, or it advertises but the admin console approval was never given.
- **Detection:** Agent reads its own `tailscale status`: no peers with the exit-node option.
- **Impact:** Bridges paused.
- **Handling:** Device-specific guides (Apple TV, router, NAS, PC, phone). Live re-check. Message: "No device in your Tailscale network is offering to carry traffic yet. Pick a device that stays on at home."
- **Prevention:** Recommend an always-on device first; treat a phone as the fallback.
- **Liability:** The customer chooses and runs the exit device. Terms: the customer warrants they own or are authorised to use the network the exit device sits on (a shared flat, a dorm, a parent's router all raise this).
- **Sev / Lik:** Low / High.

#### O8. Tailnet Lock is on, or device approval is required

- **Trigger:** The tailnet requires new nodes to be signed by a trusted device, or admin approval.
- **Detection:** Node joins but is locked out: status shows it needs a signature or approval.
- **Impact:** Egress never comes up.
- **Handling:** Detect and show the exact `tailscale lock sign` command for the customer to run on a trusted device. Message: "Your Tailscale network has Tailnet Lock on, so new devices need your signature. Run this on a device you already trust."
- **Prevention:** None needed; this is the customer's security feature working. Never suggest turning it off.
- **Liability:** Good story: 312.dev cannot add itself to a locked tailnet.
- **Sev / Lik:** Low / Low.

#### O9. The customer uses a work tailnet

- **Trigger:** The login link is approved under an employer's tailnet.
- **Detection:** Tailnet name is an organisation domain instead of a personal mail domain; tagged ACLs; SSO. [Inferred] heuristics only.
- **Impact:** A 312.dev-managed server becomes a node on an employer's network, and personal messages leave through corporate egress. Serious for the customer's employment, and a claim risk from the employer.
- **Handling:** Hard stop with an override that requires typing a confirmation. Message: "This looks like a work Tailscale network. Seam Plus should only join a personal one. Sign out and use a personal Tailscale account."
- **Prevention:** Onboarding copy says "personal Tailscale account" at the first step.
- **Liability:** Terms: customer warrants authority over the tailnet and exit network; indemnity covers claims by employers or network owners. Design: shields-up and LAN deny (see S4) limit what the node can touch even if they proceed.
- **Sev / Lik:** High / Low.

#### O10. The only exit device is an iPhone that already runs another VPN

- **Trigger:** iPhone with a commercial VPN, a DNS-filter VPN app, or a work VPN in the single packet-tunnel slot.
- **Detection:** Exit node appears and vanishes; agent sees the peer offline whenever the other VPN is on. See `seam-plus-vpn-coexistence.md` section 1.
- **Impact:** Bridges pause whenever the other VPN is active.
- **Handling:** Message: "iPhone runs one VPN at a time. While your other VPN is on, this phone cannot carry your bridge traffic, so bridges are paused, not disconnected." Offer another device. Never tell anyone to disable a work VPN.
- **Prevention:** Ask "which device stays on at home?" before offering the phone.
- **Liability:** Do not advise disabling security software. Document the limitation up front so it is not a defect claim.
- **Sev / Lik:** Medium / Medium.

#### O11. The customer is in a country or situation where this is unsafe or unlawful

- **Trigger:** Sign-up from a sanctioned jurisdiction, or a country where VPN use or unlicensed messaging tools are restricted.
- **Detection:** Railway already screens its customers; 312.dev sees only the OAuth identity. No independent signal unless billing is added.
- **Impact:** Sanctions exposure if 312.dev provides a service to a sanctioned person. **[Counsel]**
- **Handling:** Terms exclude sanctioned jurisdictions and persons; rely on Railway's screening only as a secondary control.
- **Prevention:** If a Stripe subscription is added, Stripe's screening helps.
- **Liability:** OFAC rules apply to a US LLC regardless of who bills. **[Counsel]**
- **Sev / Lik:** High / Low.

### 2.2 Runtime egress

#### E1. Exit node goes offline

- **Trigger:** Power cut, reboot, Apple TV update, phone leaves Wi-Fi with Tailscale off.
- **Detection:** Agent probes through the proxy every N seconds: (a) tailscaled peer state, (b) an echo request through the exit, (c) the observed source IP.
- **Impact:** Bridges pause. Incoming messages queue at the networks where they queue (WhatsApp holds them for linked devices for a limited time), and are simply missed on networks that do not.
- **Handling:** Fail over to the next exit node in the customer's order, with hysteresis. With none, pause and send one notification through Matrix itself (a system room on their homeserver, which still works): "Bridges paused: your Apple TV is unreachable. They resume by themselves when it is back." No repeat until state changes.
- **Prevention:** Encourage two exit devices. Daily "your only exit device was offline 3 times this week" digest.
- **Liability:** The pause is the designed behaviour and must be described as such in the terms: "bridging depends on your device and network; interruptions are expected."
- **Sev / Lik:** Medium / High.

#### E2. Exit node flaps

- **Trigger:** Unstable Wi-Fi, a sleeping PC, a phone moving in and out of coverage.
- **Detection:** State-change rate above a threshold.
- **Impact:** Bridges reconnect repeatedly. Rapid reconnects from alternating IPs are themselves a risk signal to the networks [Inferred; open question 9 in the VPN doc].
- **Handling:** Hysteresis: a node must be healthy for a hold-down period before it is used; after M flaps in an hour, stay paused until the customer acknowledges or a stable period passes. Message: "Your exit device keeps dropping. Bridges are paused to avoid reconnecting over and over, which messaging networks can treat as suspicious."
- **Prevention:** Minimum dwell time per exit node; cap exit switches per day.
- **Liability:** Conservative default protects the customer's accounts; log the decision.
- **Sev / Lik:** Medium / Medium.

#### E3. Exit device changes network (home Wi-Fi to cellular, or travel)

- **Trigger:** A phone or laptop exit node leaves home.
- **Detection:** Observed egress IP changes ASN or country (local ASN database, no per-customer lookups leaving the project).
- **Impact:** Bridge traffic now leaves from a mobile carrier or a hotel network; data cost on the phone; possible location-based checks (E7).
- **Handling:** Policy per customer: "home only" (pin to an ASN set learned at setup, pause otherwise) or "follow the device". Default "home only" for phones. Message: "Your phone left your home network. Bridges are paused until it is back, because you chose home-only."
- **Prevention:** Recommend stationary exit devices.
- **Liability:** Customer's choice, recorded. Mobile data charges are theirs; say so.
- **Sev / Lik:** Medium / High for phone exits.

#### E4. Node key expires

- **Trigger:** Default node key expiry passes (180 days per `seam-plus.md`; expiry can be disabled per device on all plans [Reported: https://tailscale.com/docs/features/access-control/key-expiry]).
- **Detection:** Agent reads key expiry from local status and warns at 30, 7 and 1 days.
- **Impact:** At expiry the node drops off the tailnet; bridges pause.
- **Handling:** Fresh login link in the dashboard, one click to re-approve. Message: "Your server's Tailscale sign-in expires in 7 days. Renew it here, or turn off key expiry for this device in Tailscale."
- **Prevention:** At setup, offer the "disable key expiry for this device" step with its trade-off stated.
- **Liability:** Customer-controlled credential; 312.dev never holds an auth key.
- **Sev / Lik:** Medium / High (certain at 180 days if untouched).

#### E5. Customer removes the device from their tailnet

- **Trigger:** Deliberate revocation, or cleanup by mistake.
- **Detection:** tailscaled goes to logged-out state.
- **Impact:** Bridges pause immediately. This is the customer's off switch and it must work.
- **Handling:** Treat as intentional. Message: "Your server was removed from your Tailscale network, so bridges are paused. Reconnect here if that was a mistake."
- **Prevention:** None; do not auto-rejoin.
- **Liability:** Strong point for the terms and marketing: "Remove the device in Tailscale and bridging stops. We cannot add it back."
- **Sev / Lik:** Low / Medium.

#### E6. CGNAT, double NAT, or the exit IP changes

- **Trigger:** The exit node's ISP uses carrier-grade NAT; dynamic IP changes.
- **Detection:** Tailscale path is relayed (DERP) instead of direct; latency up. IP change seen by the echo check.
- **Impact:** Slower media transfer through relays; otherwise works. A changed residential IP in the same ASN is normal for a home client.
- **Handling:** No pause for an in-ASN change. Surface "relayed, slower" in status.
- **Prevention:** None needed.
- **Liability:** Shared CGNAT address reputation is outside anyone's control; disclaim network reputation.
- **Sev / Lik:** Low / High.

#### E7. Exit node is in another country

- **Trigger:** Exit at a parent's house abroad, or the customer travels with the exit device.
- **Detection:** Country of observed egress differs from the one learned at setup.
- **Impact:** Networks may challenge or log out sessions that appear to jump country; Google may ask for re-verification [Inferred].
- **Handling:** Warn, do not block. Message: "Your traffic now leaves from a different country than before. Some networks ask you to confirm it is you. If you get a prompt in the official app, answer it there."
- **Prevention:** Advise an exit device in the same country as the phone number.
- **Liability:** Never frame this as a way to appear to be somewhere else. Terms: no use to misrepresent location or evade geographic restrictions.
- **Sev / Lik:** Medium / Low.

#### E8. The kill switch fails and a datacenter IP leaks

- **Trigger:** A bridge code path ignores the proxy setting (a media download, a DNS lookup, a websocket library with its own dialer, a new upstream feature), tailscaled restarts and a client falls back to direct, or a config render bug.
- **Detection:** Hard on Railway because there is no packet filter to count dropped packets [Inferred from the no-TUN finding]. Available signals: the bridge's own logs of connection source; a canary that asks an echo endpoint for its IP through every bridge's network path; upstream release notes.
- **Impact:** The network sees a Railway IP on the customer's account. Possible flag, logout or ban. This is the product's core promise failing.
- **Handling:** On any detected leak: stop that bridge at once, tell the customer plainly, and file an incident. Message: "A fault let one connection from your WhatsApp bridge leave from the datacenter instead of your home network at 14:02. The bridge is stopped. Your account may be asked to verify. We will tell you what failed."
- **Prevention:** This needs engineering, not policy: (1) verify whether Railway offers any way to restrict a container's egress; (2) if not, give bridges no route that works without the proxy (for example no usable DNS, so direct dials fail), and test each bridge release in CI inside a sandbox where everything except the proxy is blackholed and assert it still works and never dials direct; (3) pin bridge versions and gate upgrades on that test; (4) if this cannot be made fail-closed, pick a host with real network namespaces for the bridge tier.
- **Liability:** High. A promise of "never leaves from a datacenter IP" turns a bug into a breach of an express promise. Word it as a design goal ("designed so that"), disclaim it as a guarantee, and publish incidents. **[Counsel]**
- **Sev / Lik:** High / Medium to High until proven.

#### E9. The exit node is not actually residential

- **Trigger:** The customer's "home" device sits behind a commercial VPN, a VPS, a university or office network, or iCloud Private Relay.
- **Detection:** ASN classification of the observed egress (see VPN doc 7.1).
- **Impact:** Same risk as datacenter egress, with the customer believing they are protected.
- **Handling:** Amber or red verdict with explanation; require explicit opt-in to proceed. Message: "Traffic from this device leaves through a VPN or hosting network, which defeats the point. Choose another device, or continue knowing the risk."
- **Prevention:** Classify at setup and on every change.
- **Liability:** Recorded informed choice.
- **Sev / Lik:** Medium / Medium.

#### E10. Exit node device is shared or belongs to someone else

- **Trigger:** A family Apple TV, a flatmate's router, a friend's NAS shared into the tailnet.
- **Detection:** None reliable.
- **Impact:** The owner of that connection carries the customer's traffic and its consequences (ISP terms, any legal request arriving at that address).
- **Handling / Prevention:** Onboarding sentence: "Use a device and internet connection that are yours."
- **Liability:** Customer warranty of authority; indemnity. Many residential ISP terms forbid running servers or proxies; the exit node is the customer's use of their own line, but say nothing that suggests sharing it. **[Counsel]**
- **Sev / Lik:** Medium / Low.

#### E11. Exit node bandwidth or data cap exhausted

- **Trigger:** Backfill or media through a phone on cellular, or a capped home line.
- **Detection:** Agent meters bytes per exit node.
- **Impact:** Customer's mobile bill.
- **Handling:** Per-exit byte budget on metered devices; media auto-download off over phone exits; warn before a backfill.
- **Liability:** Disclose data use; default to conservative.
- **Sev / Lik:** Medium / Medium.

#### E12. Tailscale coordination outage

- **Trigger:** Tailscale control plane or DERP incident.
- **Detection:** Existing direct connections usually survive; new ones fail. Agent sees control unreachable.
- **Impact:** Possible pause for all customers at once.
- **Handling:** Status page entry; no action; resumes automatically.
- **Liability:** Third-party dependency, disclaimed by name in the terms.
- **Sev / Lik:** Medium / Low.

### 2.3 Bridges

#### B1. A network logs the session out

- **Trigger:** WhatsApp, Google Messages or Meta invalidates the linked session (routine expiry, a security sweep, the user logging out all devices, a password change).
- **Detection:** Bridge state event (`BAD_CREDENTIALS`, `LOGGED_OUT`) read by the agent.
- **Impact:** That network stops until the customer re-links.
- **Handling:** Notify once with a re-link button. Message: "WhatsApp signed your bridge out. This happens from time to time with linked devices. Link it again to continue; your history in Seam is kept."
- **Prevention:** Keep sessions warm, keep bridges current, avoid IP hopping.
- **Liability:** Expected behaviour, described in the docs. No claim that sessions are permanent.
- **Sev / Lik:** Low / High.

#### B2. The customer's account is restricted or banned

- **Trigger:** A network bans or restricts the account, with or without the bridge as the cause.
- **Detection:** Bridge state; customer report.
- **Impact:** Loss of a primary communication channel, possibly permanent. For some customers that is their livelihood or family contact.
- **Handling:** Stop the bridge; do not reconnect automatically. Give the network's own appeal path. Message: "WhatsApp has restricted this account. The bridge is off and will stay off. Appeals go through WhatsApp's own app. We cannot see why they acted and cannot appeal for you." Offer the diagnostic bundle (egress history, version, timestamps) to the customer only.
- **Prevention:** Per-network risk rating shown at enable time; acknowledgement checkbox with the network named; conservative defaults (no bulk sends, rate limits, backfill throttles); never claim safety. WhatsApp's own position: unofficial apps "violate our Terms of Service" and it "doesn't support these third-party apps" [Reported: https://www.osnews.com/story/129591/whatsapp-temporarily-bans-accounts-using-third-party-clients/].
- **Liability:** The core exposure to customers. Position: the customer chose to connect their own account with open-source software they operate, after a specific warning. Evidence: timestamped acknowledgement per network, stored for the life of the account plus the limitation period. Disclaimer and liability cap in the terms. **[Counsel]** on whether the disclaimer holds for consumers in the customer's jurisdiction.
- **Sev / Lik:** High / Medium.

#### B3. The customer blames Seam for a ban that had another cause

- **Trigger:** A ban for reported spam, a SIM swap, a modded app on their phone.
- **Detection:** Support ticket, public post, chargeback attempt (against Railway, not us).
- **Impact:** Reputation; time.
- **Handling:** One calm reply with the facts the customer's own stack shows, and the acknowledgement they gave. No speculation about the network's reasons.
- **Prevention:** The diagnostic bundle lets customers see their own egress history.
- **Liability:** Same as B2. Do not admit fault in support replies; say what is known.
- **Sev / Lik:** Medium / Medium.

#### B4. The phone must be online, or periodic re-pairing is needed

- **Trigger:** WhatsApp requires the primary phone to check in (14 days cited by Element's docs); Google Messages pairing depends on the phone staying online and can drop.
- **Detection:** Bridge reports phone-offline or pairing-lost states.
- **Impact:** Silent gaps if unnoticed.
- **Handling:** Proactive reminder before the window closes: "Open WhatsApp on your phone in the next 3 days to keep the link alive."
- **Prevention:** Per-network "what this needs from your phone" card at setup.
- **Liability:** Documentation matter.
- **Sev / Lik:** Low / High.

#### B5. A bridge breaks after an upstream protocol change

- **Trigger:** A network changes its protocol or web client; the bridge fails until upstream patches it.
- **Detection:** Error-rate spike across many customers at once (agents report bridge state, never content); upstream issue tracker.
- **Impact:** One network down for everyone, hours to weeks.
- **Handling:** Status page entry per network; ship the upstream fix through the staged ring. Do not write emergency protocol patches under pressure. Message: "Instagram bridging is down for everyone after a change on Instagram's side. The bridge's maintainers are working on it. Nothing is wrong with your setup."
- **Prevention:** Track upstream releases; never promise uptime per network.
- **Liability:** "Third-party networks may change or block access at any time; no refund or credit is owed" in the terms. Stronger if 312.dev sells management, not "WhatsApp in Seam".
- **Sev / Lik:** Medium / High.

#### B6. A network blocks unofficial clients outright

- **Trigger:** The Beeper Mini pattern: Apple "took steps" to block it within days of launch [Reported: https://www.macrumors.com/2023/12/10/apple-confirms-it-shut-down-beeper-mini/]. Twitter banned third-party clients by changing its developer agreement in January 2023 [Reported: https://www.engadget.com/twitter-new-developer-terms-ban-third-party-clients-211247096.html].
- **Detection:** As B5 but no fix arrives.
- **Impact:** A network is permanently gone from the product.
- **Handling:** Remove it from the catalogue; tell customers; do not play whack-a-mole. Beeper's attempt to keep fighting got users' Macs blocked from iMessage [Reported: https://www.macrumors.com/2023/12/14/beeper-mini-continued-outages].
- **Prevention:** Sell "your own Matrix server, with optional connectors", so no single network is the product.
- **Liability:** An escalating technical fight after a block is evidence of circumvention. Policy: when a network blocks, stop. **[Counsel]**
- **Sev / Lik:** High / Low to Medium per network.

#### B7. Backfill floods

- **Trigger:** First link pulls years of history: thousands of rooms, gigabytes of media.
- **Detection:** Volume growth rate, database size, bridge queue depth.
- **Impact:** Volume fills (R7), Railway bill jumps, exit node saturates, the network sees an unusual burst.
- **Handling:** Backfill is opt-in with a default cap (for example last 30 days, no media) and a visible estimate. Throttle.
- **Prevention:** Default caps in the rendered config; media on demand.
- **Liability:** A surprise bill is a customer-relations problem even though Railway bills it. Disclose before the action.
- **Sev / Lik:** Medium / High without caps.

#### B8. The bridge conflicts with the customer's own use of the official app

- **Trigger:** Linked-device limits reached; the official app shows "linked device" notifications; read receipts and typing state leak from the bridge; double notifications; Messenger or Instagram flags a "new login".
- **Detection:** Customer report.
- **Impact:** Confusion; contacts see "read" when the customer has not read.
- **Handling:** Defaults that favour privacy: bridge does not send read receipts, typing or presence unless turned on. Explain linked-device slots.
- **Prevention:** Setup card per network.
- **Liability:** Low; privacy-preserving defaults reduce complaints.
- **Sev / Lik:** Low / High.

#### B9. Security checkpoint or 2FA challenge on Meta, Google or LinkedIn

- **Trigger:** "Unusual login" checkpoint when the bridge signs in with cookies or credentials.
- **Detection:** Bridge state.
- **Impact:** Bridge stuck until the customer completes the challenge in the official app or site.
- **Handling:** Tell the customer to resolve it in the official app, from their usual device. Never automate challenge solving. Never ask for or relay a password through 312.dev's site: login happens between the customer's client and the customer's bridge.
- **Prevention:** Home egress makes the login look like the customer's home, because it is.
- **Liability:** 312.dev's website must never receive third-party credentials or cookies. This is a hard design rule (see section 5). The Sunbird / Nothing Chats failure, where credentials and messages passed through the vendor in the clear, is the cautionary case [Reported: https://9to5google.com/2023/11/18/nothing-chats-sunbird-unencrypted-data-privacy-nightmare/].
- **Sev / Lik:** Medium / High for Meta and LinkedIn.

#### B10. Messages lost, duplicated or delivered late

- **Trigger:** Bridge bug, pause window, queue overflow, a network not holding messages for offline linked devices.
- **Detection:** Customer report; bridge error counters.
- **Impact:** A missed message with real-world consequences (a job offer, an emergency).
- **Handling:** Honest answer: the official app on the phone remains the source of truth. Offer logs to the customer.
- **Prevention:** Onboarding line and terms: "Keep the official apps installed. Seam Plus is not for emergencies or anything where a missed message would cause harm."
- **Liability:** Disclaimer of consequential damages; "not an emergency service" clause; liability cap. **[Counsel]**
- **Sev / Lik:** Medium / High.

#### B11. Bridged E2EE is weaker than the customer assumes

- **Trigger:** The customer believes Signal or WhatsApp end-to-end encryption still protects them. In fact the bridge decrypts on their server and re-encrypts into Matrix. Element said so of its own product: E2EE "is necessarily broken as messages ... pass across the bridge(s)" [Reported: https://element.io/blog/element-one-all-of-matrix-whatsapp-signal-and-telegram-in-one-place].
- **Detection:** None; it is a disclosure matter.
- **Impact:** Messages and session keys exist in plaintext-equivalent form on a Railway volume, readable by anyone with project access: the customer, Railway staff under their own policies, and whoever holds a valid OAuth token (312.dev).
- **Handling / Prevention:** State it plainly at setup. Turn on Matrix encryption between bridge and client by default. Also tell the customer that their contacts have not consented to this arrangement.
- **Liability:** A misleading privacy claim is an FTC Act section 5 and state UDAP risk. Never say "end-to-end encrypted" about bridged chats without the qualifier. **[Counsel]**
- **Sev / Lik:** High / Certain as a disclosure duty.

#### B12. The customer uses a bridge for bulk or automated messaging

- **Trigger:** Scripts on the Matrix side send through a bridge at volume.
- **Detection:** Agent counters of outbound events per bridge (counts only).
- **Impact:** Account ban; spam complaints; Railway AUP violation ("unsolicited bulk messages").
- **Handling:** Rate limits in the default config; on sustained breach the agent pauses the bridge and says why. See L9.
- **Liability:** Terms prohibit bulk and automated messaging; this also keeps the service away from the conduct in Meta v. HeyMods.
- **Sev / Lik:** High / Low.

#### B13. A specific bridge carries more legal risk than the others

- **Trigger:** Not an event; a standing fact. Risk differs by network: Telegram publishes API terms that allow third-party clients under conditions [Verified in search extract: https://core.telegram.org/api/terms]. Discord forbids automating user accounts ("self-bots"), which "can result in an account termination" [Reported: https://support.discord.com/hc/articles/115002192352]. LinkedIn's user agreement is widely described as banning third-party software and bots, and LinkedIn litigates (hiQ) [Unverified wording]. Meta sends cease and desist letters to client authors (Barinsta). Google Messages bridging pairs like the web client; I found no specific term addressing it beyond Google's general terms [Unverified].
- **Handling:** Launch with the lower-risk set; make each network a separately removable catalogue entry; label the higher-risk ones.
- **Liability:** A per-network decision record, reviewed by counsel, is cheap evidence of care. **[Counsel]**
- **Sev / Lik:** n/a (planning input).

### 2.4 Railway

#### R1. Card fails or the usage limit is hit; the stack stops

- **Trigger:** Declined card, or the customer's own hard usage limit. With a limit set, "hitting a hard limit stops your workloads" [Reported: Railway pricing FAQ via search].
- **Detection:** Railway API status; missing heartbeat.
- **Impact:** Everything down; sessions may lapse; data retained only for Railway's retention window.
- **Handling:** Same as O2. Message names the cause and links to Railway billing.
- **Prevention:** Usage forecast; warn at 80% of the limit.
- **Liability:** Railway's billing relationship. 312.dev must not have changed the customer's limits or resources in a way that caused the overrun: every resource change is customer-approved and logged.
- **Sev / Lik:** Medium / Medium.

#### R2. Railway outage or regional incident

- **Trigger:** Platform or region down.
- **Detection:** Fleet-wide heartbeat loss in one region; Railway status page.
- **Impact:** Outage for a subset or all; on recovery every bridge reconnects at once.
- **Handling:** Status page; staggered reconnect with jitter in the agent so recovery does not look like a burst.
- **Prevention:** None practical per customer. Document that there is no SLA.
- **Liability:** Third-party infrastructure, disclaimed by name.
- **Sev / Lik:** Medium / Medium.

#### R3. Railway changes pricing, the kickback, or the OAuth/API

- **Trigger:** Kickback cut (history: 25% flat, a temporary 50% promotion, now 15% base with 25% when supporting the template queue [Verified: https://docs.railway.com/templates/kickbacks ; Reported: https://blog.railway.com/p/1M-open-source-kickbacks]); price rise; scope or API deprecation.
- **Detection:** Changelog, partner emails, failing API calls.
- **Impact:** Revenue drop; management features break; customers pay more.
- **Handling:** Version the Railway adapter; degrade to "attended mode" where the customer runs updates by button if a scope disappears.
- **Prevention:** Keep the stack a plain Compose-style bundle that runs on any Docker host; keep a second revenue line.
- **Liability:** Terms: features depend on third-party APIs and may be withdrawn; no refund owed by 312.dev because 312.dev charges nothing for hosting.
- **Sev / Lik:** High (business) / Medium.

#### R4. Railway objects to bridge workloads

- **Trigger:** Automated detection or a staff review decides the stack is a "proxy or anonymization service" or "bots ... that violate applicable terms of service"; or a bridged network complains to Railway.
- **Detection:** Customer gets a restriction email; template delisted; kickbacks marked ineligible.
- **Impact:** Customer workspace restricted, possibly without reversal, with their message history inside. 312.dev's publishing rights at risk ("the workspace may lose its ability to publish").
- **Handling:** Immediate: stop new deploys; tell every customer; publish the export path. Message: "Railway has told some customers this software is not allowed on their platform. Export your data now using this guide. We are moving the service to another host and will not ask you to do anything risky."
- **Prevention:** Ask Railway before launch, in writing, through the Technology Partner channel (https://docs.railway.com/templates/partners), describing the workload honestly: a personal Matrix server, one user, outbound connections to messaging networks through the user's own Tailscale exit. Their answer may be "we do not pre-approve", which is itself information. Keep off-platform backups (R8) so a restriction is not data loss. Keep a second host adapter ready.
- **Liability:** If 312.dev steers customers onto a platform whose rules it had reason to believe forbid the workload, and they lose accounts, that is the worst fact pattern in this document. A written record of asking Railway, and a clear disclosure to customers of the uncertainty, are the mitigations. **[Counsel]**
- **Sev / Lik:** Critical / Medium to High.

#### R5. Railway receives an abuse complaint about one customer

- **Trigger:** Spam, harassment or illegal content traced to a customer's project.
- **Detection:** Railway acts on the customer; 312.dev may hear nothing, or may be contacted as template author.
- **Impact:** That customer is suspended. Possible scrutiny of the template.
- **Handling:** Cooperate with Railway; end management of that project; no access to content.
- **Prevention:** Defaults that make abuse hard: registration closed, federation off, rate limits, no open relay features.
- **Liability:** The customer is the operator and Railway's customer. 312.dev's abuse policy and repeat-violator termination show it does not tolerate misuse.
- **Sev / Lik:** Medium / Low.

#### R6. Customer deletes the project or volume by mistake

- **Trigger:** Dashboard, CLI or account deletion.
- **Detection:** API 404 on the project.
- **Impact:** Dashboard deletions have a 48-hour undo; CLI deletions and account deletions are reported as immediate and unrecoverable; after the window Railway "doesn't keep backups or snapshots of deleted projects" [Reported: https://railway.com/changelog/2025-03-21-project-deletion-changes and Station threads].
- **Handling:** Detect within minutes and email: "Your Seam project was deleted in Railway. If that was a mistake you have 48 hours to undo it from Railway's dashboard: here is where."
- **Prevention:** Off-platform encrypted backups (R8).
- **Liability:** 312.dev's token is Editor-level and cannot delete projects or services [Verified: https://docs.railway.com/reference/project-members], so "we cannot delete your project" is a true and useful statement. Keep the scope that way.
- **Sev / Lik:** High / Low to Medium.

#### R7. Volume fills up

- **Trigger:** Media, backfill, database growth, logs.
- **Detection:** Agent reports volume use; warn at 70, 85, 95%.
- **Impact:** Database writes fail; corruption risk; bridges crash-loop.
- **Handling:** At 90% the agent stops media downloads and backfill and tells the customer. Offer media retention settings or a volume resize (customer approves, since it costs money).
- **Prevention:** Media retention default (for example purge remote media cache after 30 days); caps from B7.
- **Liability:** A resize is a billing change: never automatic.
- **Sev / Lik:** Medium / High.

#### R8. Database corruption; backups and restore

- **Trigger:** Crash during write, full disk, failed migration, volume fault.
- **Detection:** Homeserver or bridge fails integrity checks at start.
- **Impact:** Loss of history and of bridge sessions (re-link everything). Loss of Matrix encryption keys if the customer has no key backup.
- **Handling:** Restore the latest verified backup; re-link bridges that need it.
- **Prevention:** Railway volume backups need the Pro plan and restore only into the same project and environment [Reported: https://docs.railway.com/volumes/backups via search]. So on Hobby the agent must do its own: scheduled logical dumps, encrypted with a key only the customer holds, written to a destination the customer chooses (their own object storage bucket, or a device on their tailnet). A dump on the same volume protects against migrations, not against volume loss. Test restores in the canary ring.
- **Liability:** Terms: the customer is responsible for backups; 312.dev provides a tool, not a guarantee. A backup feature that silently does not work is worse than none: the agent must verify each backup and report the last verified restore point.
- **Sev / Lik:** High / Medium.

#### R9. The customer changes the stack by hand in Railway

- **Trigger:** Edited variables, swapped images, removed the agent, added services.
- **Detection:** Drift between desired state and observed state.
- **Impact:** Updates may break their changes, or their changes may break the kill switch.
- **Handling:** Detect drift, show it, and ask: adopt, revert or go unmanaged. Never overwrite silently.
- **Prevention:** "Manual YAML" lives in a supported override layer validated by the agent.
- **Liability:** It is their project. If they disable the egress guard, record that it was their change.
- **Sev / Lik:** Medium / Medium.

#### R10. Team workspace: other people can read the stack

- **Trigger:** The customer deploys into a shared or employer workspace.
- **Impact:** Workspace admins can read variables, logs and volumes: all messages.
- **Handling / Prevention:** Detect workspace type at preflight and warn; recommend a personal workspace.
- **Liability:** Disclosure.
- **Sev / Lik:** High / Low.

### 2.5 Tokens and security

#### S1. Refresh token revoked, expired or lost in a rotation race

- **Trigger:** The customer revokes the app in Railway; a year of inactivity; two concurrent refreshes. Facts: access tokens last one hour; refresh tokens rotate; "using a rotated refresh token immediately revokes the entire authorization"; more than 100 refresh tokens per user drops the oldest; refresh tokens expire after one year [Reported from Railway docs: https://docs.railway.com/integrations/oauth/login-and-tokens , https://docs.railway.com/reference/oauth/troubleshooting].
- **Detection:** `invalid_grant` on refresh.
- **Impact:** Management stops: no updates, no config changes, no status from the API. The stack and the kill switch keep running because the agent is autonomous.
- **Handling:** Mark the customer "disconnected", email once: "Seam lost its connection to your Railway project. Your server and bridges keep running. Reconnect to get updates." Reconnect is the normal sign-in.
- **Prevention:** One writer per customer for refresh (a Durable Object or equivalent lock), write the new token before using it, never refresh from two code paths, refresh on a schedule well inside the year, treat `invalid_grant` as terminal and never retry with an old token.
- **Liability:** Revocation is the customer's control and must work instantly. An outdated unmanaged stack is their risk once told (U3).
- **Sev / Lik:** Medium / High over a year.

#### S2. Control plane breached; encrypted tokens leak

- **Trigger:** Cloudflare account takeover, a Worker bug, a leaked API token, a compromised CI pipeline, a malicious dependency.
- **What the attacker can do with a working token:** Everything an Editor can: deploy any image into the customer's project, change variables, read logs. From there: copy the database (all bridged and Matrix history), copy bridge session stores (act as the customer on WhatsApp, Signal, Meta and the rest), send messages as them, join their tailnet node's position (S4), run up their bill. What they cannot do: delete the project (destructive actions excluded), touch other projects the customer did not grant, or reach the customer's Railway billing.
- **Blast radius:** Every customer with a stored token. This is a mass account-takeover event across third-party networks, and a notifiable breach in most jurisdictions.
- **Detection:** Deploys that the control plane's own job log did not issue (reconcile Railway's deployment list against the signed job log, from a monitor that lives outside the control plane); agent start-up reporting an unknown image digest; Cloudflare audit logs.
- **Handling:** (1) Kill lever: rotate the Railway OAuth client secret so stolen refresh tokens cannot be exchanged, and ask Railway to revoke all grants for the app. (2) Tell every customer within hours, with one instruction: "Revoke Seam in Railway's Authorized Apps, then unlink all linked devices in each messaging app." (3) Regulators and state attorneys general per breach law. **[Counsel]** (4) Publish a post-mortem.
- **Prevention:** Token ciphertext and the key that decrypts it in different trust domains, so one compromise is not enough; the OAuth client secret in a third place; no human-readable access path to tokens; hardware-key MFA on Cloudflare, the registrar, GitHub and the Railway publisher account; minimal dependencies in the Worker; a "no stored token" mode where the customer signs in each time they want to change something and the stack otherwise updates itself from signed releases (S5); short job-scoped access tokens only.
- **Liability:** This is where negligence claims and regulator interest would land. Defences are real security engineering, a written incident plan, breach insurance, and truthful prior statements. Do not claim "we cannot access your server". Say "we store a credential that lets us deploy to your project; here is how it is protected and how to revoke it."
- **Sev / Lik:** Critical / Low to Medium.

#### S3. The customer's Railway account is compromised

- **Trigger:** Phished Railway or GitHub login.
- **Detection:** Usually the customer; drift alerts (R9) may fire.
- **Impact:** Full compromise of their stack, same as S2 for one person.
- **Handling:** Guide: secure the Railway account, rotate, unlink all linked devices in each network, redeploy clean.
- **Prevention:** Onboarding nudge to enable 2FA on the account used for Railway.
- **Liability:** Customer's account security is theirs; say so in the terms.
- **Sev / Lik:** High / Low.

#### S4. The Tailscale node is used to reach the customer's LAN, or the tailnet reaches into the server

- **Trigger:** A compromised bridge, a malicious image, or an attacker from S2 uses the node's tailnet membership to scan the customer's home devices; or another tailnet device connects inbound to the server.
- **Detection:** Hard from inside. Customer's Tailscale network flow logs if they have them.
- **Impact:** A messaging product becomes a foothold in someone's home network.
- **Handling / Prevention (layered, because no single layer is enough on Railway):**
  1. tailscaled runs only in the agent's service, with shields-up so nothing on the tailnet can connect in.
  2. Bridges never talk to tailscaled directly. They talk to a filtering forward proxy in the agent that refuses any destination in 100.64.0.0/10, fd7a:115c:a1e0::/48, RFC 1918, link-local, loopback and any advertised subnet route, by resolved address, and allows only public addresses.
  3. Exit node "allow LAN access" off; `--accept-routes` off.
  4. Offer the customer a ready ACL snippet that tags the node and grants it only `autogroup:internet`, so their own tailnet enforces the limit even if the agent is replaced. This is the only layer that survives S2.
  5. `seam-plus.md` assumed a host firewall on 100.64.0.0/10 "in both directions". With no TUN device that firewall does not exist; items 1 to 4 replace it.
- **Liability:** High if it happens. The ACL snippet moves enforcement to the customer's side and should be presented as strongly recommended, with the reason.
- **Sev / Lik:** High / Low.

#### S5. Supply chain: a bridge or homeserver image is malicious or vulnerable

- **Trigger:** Upstream registry compromise, a hijacked tag, a malicious dependency, 312.dev's own build pipeline compromised.
- **Detection:** Digest mismatch against the signed release manifest; vulnerability feeds.
- **Impact:** Same as S2, fleet-wide, through the update channel.
- **Handling:** Pull the release; roll the fleet back to the last signed manifest; notify.
- **Prevention:** Pin every image by digest. A release is a manifest of digests signed with a key kept offline on a hardware token, never in CI or the control plane. The agent verifies the signature before it applies or reports a release. Reproducible builds where upstream supports them; SBOM per release; soak in the canary ring. Decide deliberately between pulling upstream images directly (312.dev distributes nothing, less control) and rebuilding from source (control, but 312.dev becomes the distributor of the bridge binaries). **[Counsel]** on which is better for the publisher position.
- **Caveat:** Signature checks in the agent do not stop an attacker who holds a Railway token, because they can replace the agent too. Signing defends the update channel; S2's controls defend the token.
- **Liability:** Demonstrable supply-chain hygiene is the standard of care argument.
- **Sev / Lik:** Critical / Low.

#### S6. Malicious or unsafe bridge config

- **Trigger:** The customer pastes YAML from a forum: a hostile proxy, a relay mode that lets strangers use their account, an open provisioning API, a webhook that exfiltrates, a disabled proxy setting.
- **Detection:** Agent lints the rendered config against a deny list before applying.
- **Impact:** Account compromise or an egress leak, self-inflicted.
- **Handling:** Refuse settings that break the egress guard or expose the bridge; warn on risky ones; show a diff; require confirmation.
- **Prevention:** The manual YAML is an overlay; a small set of keys (proxy, listen addresses, permissions, relay) is owned by the agent and cannot be overridden without switching to "unmanaged".
- **Liability:** Their config, their risk, provided the UI did not make it easy to do by accident. Stored-XSS-style risk on 312.dev's side: config and log content shown in the dashboard is untrusted input.
- **Sev / Lik:** Medium / Low.

#### S7. Rogue or coerced insider

- **Trigger:** Today that is a single person with every key. Later: an employee or contractor.
- **Impact:** Same as S2.
- **Handling / Prevention:** Even solo: no standing ability to read tokens from a laptop; every production action through audited jobs; release signing needs a physical key. With a second person: two-person approval for releases and for any job that targets a single named customer. Customer-visible action log so misuse is discoverable by the victim.
- **Liability:** Terms say when 312.dev will act on a project (customer request, published release, security emergency) and that it will not access content. Violation of that is a breach 312.dev should fear; design should make it loud.
- **Sev / Lik:** Critical / Low.

#### S8. Agent-to-control-plane channel abused

- **Trigger:** Someone forges agent reports, or replays commands to agents.
- **Impact:** False status; at worst, config pushed to an agent.
- **Prevention:** Agent dials out only; mutual authentication with a per-project key created at deploy; commands that change behaviour must be signed by the release key or be customer-initiated with a nonce; the agent rejects anything that would weaken the egress guard regardless of who asks.
- **Liability:** Part of the security baseline.
- **Sev / Lik:** Medium / Low.

#### S9. Secrets exposed in Railway variables or logs

- **Trigger:** Bridge tokens, appservice secrets or database passwords in service variables; debug logs with message content.
- **Impact:** Anyone with project view rights, including 312.dev's token, can read them; logs shipped anywhere leak content.
- **Prevention:** Generate secrets inside the project at first boot and keep them on the volume, not in variables where possible; default log level never includes message bodies; the agent redacts before anything is sent to 312.dev; diagnostics bundles are built on demand, shown to the customer first, and sent only when they press send.
- **Liability:** Data minimisation is only true if logs are clean. Test for it.
- **Sev / Lik:** High / Medium.

#### S10. Phishing of customers using the Seam brand

- **Trigger:** A fake "Sign in with Railway to fix your Seam server" page.
- **Impact:** Customer grants an attacker's OAuth app access to the project.
- **Prevention:** One canonical domain; say in onboarding "we only ever ask you to sign in at seam.312.dev"; register obvious look-alikes; DMARC reject on the mail domain.
- **Liability:** Low, but a pattern would damage trust.
- **Sev / Lik:** High / Low.

### 2.6 Updates

#### U1. A bad release reaches every customer

- **Trigger:** A regression in the agent, homeserver, a bridge, or the rendered config.
- **Detection:** Health regression in an early ring: agent heartbeat, bridge state, restart counts.
- **Impact:** Fleet-wide outage; at worst data damage or an egress leak everywhere at once.
- **Handling:** Halt the rollout automatically on ring failure; roll back by re-applying the previous signed manifest; status page. Message: "An update we shipped at 09:10 caused bridges to restart repeatedly. We rolled it back at 09:40. No data was lost."
- **Prevention:** Rings: 312.dev's own stack, then opt-in early customers, then 5%, 25%, 100%, with soak time between. Updates only when the stack is healthy and a backup is fresh. A maintenance window the customer picks. Never bundle a database migration and a bridge upgrade in one release.
- **Liability:** Updates are the main way 312.dev can itself cause harm. Terms: customer authorises automatic updates and may turn them off; 312.dev will use reasonable care. Reasonable care is then shown by the ring process. **[Counsel]**
- **Sev / Lik:** High / Medium.

#### U2. A migration fails halfway

- **Trigger:** Schema migration interrupted by a restart, disk full, or a bug.
- **Detection:** Service fails to start; agent sees migration marker without completion.
- **Impact:** Stack down; database in an in-between state.
- **Handling:** The agent restores the pre-migration snapshot it took and pins the old version; the customer is told and nothing else is attempted automatically.
- **Prevention:** Snapshot before any migration, verified; free-space check (a migration may need twice the database size); one-way migrations flagged in the manifest so they get a longer soak.
- **Liability:** Same as U1. Data loss from an update with no snapshot would be hard to defend.
- **Sev / Lik:** High / Low to Medium.

#### U3. A customer pins an old version that has a security hole

- **Trigger:** Auto-update off, or disconnected (S1), or unmanaged.
- **Detection:** Version reported by the agent or last known version.
- **Impact:** The customer's server is exploitable; harm is theirs, reputation is shared.
- **Handling:** Escalating notices by email and in the system room: "Your server runs a version with a known security problem. Update now." Record each notice.
- **Prevention:** Auto-update on by default; pinning requires an acknowledgement and expires after N days unless renewed.
- **Liability:** The operator chose. Notices and their timestamps are the record.
- **Sev / Lik:** Medium / Medium.

#### U4. Forced security update

- **Trigger:** A remotely exploitable flaw in the homeserver or a bridge.
- **Detection:** Upstream advisory.
- **Impact:** Brief restart for everyone; a small chance of U1.
- **Handling:** Compressed rings (hours, not days). For customers who pinned: do not override silently. The terms should reserve a narrow right to apply critical security updates or, where the customer has opted out, to pause the exposed component (for example close federation or the public listener) and say so.
- **Prevention:** Decide and publish the policy before the first emergency.
- **Liability:** Acting against a customer's stated preference is a contract question; not acting on a known hole is a negligence question. The reserved right in the terms resolves it. **[Counsel]**
- **Sev / Lik:** High / Medium.

#### U5. The Seam app and the homeserver version do not match

- **Trigger:** App update needs a newer server feature, or a server update drops something an old app uses (F-Droid and sideloaded builds lag).
- **Detection:** App reads `/versions` and capabilities; server-side the agent knows its version.
- **Impact:** Features missing or sync errors.
- **Handling:** App degrades by capability, never hard-fails. Compatibility matrix in the release manifest; server updates never remove a feature the two previous app releases need.
- **Prevention:** Test each server release against the oldest supported app in CI.
- **Liability:** Low.
- **Sev / Lik:** Medium / Medium.

#### U6. An update changes what the customer agreed to

- **Trigger:** A new bridge enabled by default, federation turned on, a new telemetry field, a new outbound endpoint.
- **Impact:** Consent and privacy statements become false.
- **Prevention:** Hard rule: updates never enable a network, widen exposure or add data sent to 312.dev without an explicit customer action. Telemetry schema is versioned and published.
- **Liability:** Protects the "customer directs everything" position.
- **Sev / Lik:** High / Low.

#### U7. The release signing key is lost or compromised

- **Trigger:** Hardware token lost; key leaked.
- **Impact:** Lost: no updates can ship. Leaked: attacker can ship releases.
- **Prevention:** Two hardware tokens in two places; a rotation path built into the agent from version 1 (the agent trusts a root key that signs release keys); revocation list checked at each update.
- **Liability:** Part of the supply-chain baseline.
- **Sev / Lik:** Critical / Low.

### 2.7 Data and legal

#### L1. Access or deletion request (GDPR, CCPA and similar)

- **Trigger:** A customer, or a third party who chatted with a customer, asks 312.dev for their data or its deletion.
- **What 312.dev holds:** Railway user ID, email if that scope is requested, project ID, encrypted refresh token, job and audit logs, agent health telemetry (states and counters, no content), support mail, push gateway error logs (no tokens, 7 days per the current policy).
- **Handling:** For the customer: export and delete those records within the statutory window (30 days is the policy's existing promise). For a third party: "312.dev does not hold message content. The server is operated by its owner. We cannot identify or contact operators on your behalf beyond forwarding your request", and forward it if the target is identifiable.
- **Prevention:** Keep the data inventory this short. Do not request the `email` scope unless there is a use for it.
- **Liability:** 312.dev is the controller for its own account and telemetry records. For message content it is neither, provided it never processes it. The customer's personal use may fall under the GDPR household exemption, but that exemption does not extend to a company supplying the means (Recital 18). CCPA thresholds are very unlikely to be met at this size. **[Counsel]** on all three statements, and on whether an EU representative is needed if EU residents are served.
- **Sev / Lik:** Low / Medium.

#### L2. The customer leaves

- **Trigger:** Cancels, or wants out.
- **Handling:** One page with three independent steps: (1) export (Matrix account data, room history, media, bridge data, config) produced by the agent and downloaded straight from their own server; (2) delete the Railway project, which the customer does in Railway because 312.dev cannot; (3) 312.dev revokes its grant, deletes the token and account record, and confirms by email. Also offer "keep running, unmanaged": the stack is theirs and open source.
- **Prevention:** Build the export before launch, not after the first angry request.
- **Liability:** A clean, documented exit is the strongest proof of the "customer is the operator" position.
- **Sev / Lik:** Low / High.

#### L3. Subpoena, warrant or law-enforcement request to 312.dev

- **Trigger:** US legal process, or a foreign request, about a customer.
- **What 312.dev can produce:** The records in L1. No message content, no contact lists, no IP history of the customer's exit node unless telemetry stores it (so it should not).
- **The hard part:** 312.dev also holds a credential that could be used to obtain content by deploying code. A demand to use it (technical assistance), or to start logging push metadata for one user, is conceivable. **[Counsel]** must advise on the Stored Communications Act classification (is 312.dev a provider of an electronic communication service or remote computing service for any of this, or neither), on the push gateway specifically, and on whether a no-stored-token mode changes the answer.
- **Handling:** Written policy before launch: valid process only, served on the LLC; narrowest reading; notify the customer unless legally barred; never volunteer; produce only what is held; direct requests for content to the customer and to Railway as host. Publish law-enforcement guidelines (Matrix.org publishes theirs: https://matrix.org/legal/law-enforcement-guidelines) and a yearly transparency note.
- **Prevention:** Do not log exit IPs, room IDs or event IDs centrally. Keep the push gateway stateless.
- **Liability:** Minimisation is the defence: you cannot be compelled to produce what you do not have, and the design should make the "use your access" request as unattractive as possible.
- **Sev / Lik:** High / Low.

#### L4. DMCA or content takedown aimed at 312.dev

- **Trigger:** A notice claiming infringing content on a customer's homeserver, or a DMCA notice against the code repository (WhatsApp used a DMCA notice against WhatsAPI-style repositories on GitHub in 2014 [Reported: https://boingboing.net/2014/02/21/whatsapp-abused-the-dmca-to-ce.html]).
- **Handling:** For customer content: 312.dev hosts none; reply with that fact, identify Railway as the host, and forward to the customer if identifiable. For the repository: use the host's counter-notice process if the claim is wrong; get counsel first.
- **Prevention:** Register a DMCA agent anyway (cheap) and publish a repeat-infringer policy; no third-party logos or code copied from official clients anywhere in the repositories.
- **Liability:** Section 512 safe harbours fit hosts; 312.dev's stronger position is that it is not the host at all. **[Counsel]**
- **Sev / Lik:** Medium / Low.

#### L5. Cease and desist from Meta, Google, Apple or another network

- **Trigger:** A letter to 312.dev alleging inducement of terms violations, unauthorised access, trademark misuse.
- **Precedent:** Barinsta's developer received a Perkins Coie letter for Facebook in July 2021, took the repository down immediately, and had personal Facebook and Instagram accounts suspended [Reported: https://austinhuang.codeberg.page/barinsta.html ; https://habr.com/ru/post/570136]. WhatsApp sent legal letters to independent developers in 2018 [Reported: https://www.thestar.com.my/tech/tech-news/2018/07/05/whatsapp-sends-cease-and-desist-letters-to-indie-devs].
- **Impact:** A decision point, with personal collateral: the founder's own accounts on those platforms, and possibly Seam's developer accounts.
- **Handling:** Decide the policy now, in calm conditions: (1) counsel reads it before any reply; (2) no public comment first; (3) the default is to comply for that network: remove it from the catalogue, stop deploying, updating and configuring it, stop all 312.dev-initiated activity touching that network, within days; (4) tell customers what changed and that their existing software is theirs to run or remove; (5) keep a record.
- **Why comply-fast matters legally:** Under *Facebook v. Power Ventures* the Ninth Circuit held that a terms violation alone did not make access unauthorised under the CFAA, but continuing after an explicit cease and desist did [Reported: https://www.fortune.com/2016/07/12/facebook-cfaa]. A letter converts ambiguity into notice. **[Counsel]**
- **Prevention:** Low profile for the bridge function; no network names in advertising; per-network removability.
- **Liability:** The question a court would ask is who is doing the accessing. Section 3.1 covers how the design and terms answer it, and where the answer is weak.
- **Sev / Lik:** High / Low to Medium.

#### L6. A platform sues

- **Trigger:** Escalation from L5, or a suit without warning.
- **Claims to expect [Counsel]:** breach of the platform's terms (if 312.dev or its principal holds an account); inducing breach of contract or tortious interference (customers breach their terms at 312.dev's encouragement); CFAA and state computer crime laws after notice; trademark infringement or dilution; DMCA section 1201 if anything is characterised as circumventing a technical measure; unfair competition.
- **Reference points:** *Meta v. BrandTotal*: summary judgment for Meta on breach of terms for automated collection, and on CFAA for password-protected pages accessed through fake accounts; later settled with a permanent injunction [Reported: https://www.courthousenews.com/judge-rules-brandtotals-data-harvesting-violates-metas-terms-of-use-and-anti-hacking-laws/ ; https://techcrunch.com/2022/10/03/meta-settles-lawsuit-for-significant-sum-against-businesses-scraping-facebook-and-instagram-data/]. *hiQ v. LinkedIn*: ended in a stipulated 500,000 USD judgment and permanent injunction for breach of the user agreement [Reported: https://www.proskauer.com/blog/hiq-and-linkedin-reach-proposed-settlement-in-landmark-scraping-case]. *Meta v. HeyMods* (N.D. Cal. 3:22-cv-05711): unofficial WhatsApp apps with malware that hijacked accounts; outcome not found [Reported: https://www.engadget.com/meta-sues-app-developers-whatsapp-accounts-104210186.html]. These involved scraping, fake accounts, malware or spam. Seam Plus involves one real user reading their own messages; that distinction helps on damages and optics but does not remove the contract theory.
- **Handling:** Counsel; insurance notice; preserve documents; stop the affected network.
- **Prevention:** Everything in section 3.
- **Liability:** An LLC shields personal assets only if it is run as a separate entity; litigation cost alone can end a one-person company. **[Counsel]**
- **Sev / Lik:** Critical / Low.

#### L7. An app-store reviewer asks about bridges

- **Trigger:** Review of the Seam app notices bridge-related UI (a "Get a server" link, bridge login flows that any Matrix client shows, contact-start flows that mention bridged networks).
- **Rules:** Apple guideline 5.2.2 requires that an app using a third-party service be "specifically permitted to do so under the service's terms of use" [Reported via third-party copy: https://developer.apple.com/app-store/review/guidelines/]. Google Play prohibits apps that "access or use a service or API in a manner that violates its terms of service" [Reported: https://support.google.com/googleplay/android-developer/answer/16559646].
- **Handling:** Prepared, truthful answer: "Seam is a client for the Matrix open standard. It connects to a homeserver the user chooses. It contains no code that talks to any other messaging network. Some homeserver operators run their own bridges; that is server-side software outside this app."
- **Prevention:** That statement must stay true. No bridge binaries, no network logos, no network names in store text or screenshots. Bridge-specific helpers in the app (for example the phone-contacts flow mentioned in the privacy policy that starts chats through "your bridges") should be generic Matrix features; since the ruling below they may name the networks they reach. The in-app link says "Get a server" and opens the website in the browser; no purchase flow in the app (Apple's in-app purchase rules are a separate problem).
- **Ruling, 2026-11-29 (Grayson):** inside the app, network names are used openly, as the site
  does: "name the apps openly and willingly in the app interface like the site dont be shy about
  it just make it clear we are not the host". Every in-app mention of a network says or shows that
  the user's server, not Seam, runs that connection. Logos, any suggestion of endorsement, and
  network names in store text and screenshots remain out.
- **Liability:** Loss of store presence is the realistic harm. Keep the app's developer account, the website and the template as separable as honesty allows.
- **Sev / Lik:** Medium to High / Low to Medium.

#### L8. The Matrix.org or bridge upstream objects

- **Trigger:** Upstream maintainers dislike a commercial wrapper, a trademark use ("mautrix", "Matrix"), support load landing on them, or AGPL compliance gaps.
- **Handling / Prevention:** Follow the licences exactly (AGPL: offer source for any modified network-facing component, including the agent if it links AGPL code); do not use upstream names as branding; send customers to 312.dev support, never to upstream rooms; contribute fixes and, if the business works, money.
- **Liability:** Licence compliance is a legal duty; goodwill is a survival need (see X6).
- **Sev / Lik:** Medium / Low.

#### L9. A customer uses Seam Plus for spam, scams or harassment

- **Trigger:** Bulk messaging through bridges; scam operations wanting many "home IP" accounts; stalking.
- **Detection:** Agent counters (volume only); complaints to the abuse address; a Railway or network complaint.
- **Impact:** Harm to victims; network attention on Seam; Railway AUP action. This is the fact pattern (spam through unofficial clients) that draws lawsuits.
- **Handling:** Abuse process: acknowledge within a set time, assess on metadata and the complaint, end management for the project, revoke 312.dev's own grant, tell Railway where its AUP is engaged, refuse re-enrolment (repeat-violator list keyed on Railway account ID).
- **Prevention:** One account per network per stack by default; rate limits; no multi-account farming features; no API marketed for automation; terms forbid commercial messaging and automation.
- **Liability:** 312.dev cannot stop software already running in someone's account, and should say so, but it can stop helping. Documented, prompt action is what separates a tool publisher from a participant.
- **Sev / Lik:** High / Low to Medium.

#### L10. CSAM or other illegal content on a customer's homeserver

- **Trigger:** A report to 312.dev, or a notice from Railway, NCMEC or police.
- **Facts:** 18 U.S.C. 2258A requires providers of electronic communication or remote computing services to report apparent CSAM to NCMEC once they have "actual knowledge"; subsection (f) says nothing requires a provider to monitor users or scan content [Reported: https://www.law.cornell.edu/uscode/text/18/2258A]. Whether 312.dev is such a provider for a server it does not host is a question for counsel. **[Counsel]**
- **Handling:** Conservative policy regardless of the classification: if a credible report gives actual knowledge, report to NCMEC's CyberTipline, notify Railway as the host, end management, preserve the records 312.dev holds, and do not open, download or investigate the content (possession is itself an offence). Never use the deploy credential to look.
- **Prevention:** Defaults that keep a customer server from becoming a distribution point: federation off, registration closed, no public room directory, authenticated media only, single household. Turning federation on is an explicit choice with a warning that the server will then store content from other servers.
- **Liability:** Section 230 does not cover federal criminal law. The design goal is that 312.dev never has custody or knowledge, and acts at once if knowledge arrives.
- **Sev / Lik:** Critical / Very low.

#### L11. Minors

- **Trigger:** A minor signs up, or a parent puts a child on the family server.
- **Handling:** Terms: 18 and over, matching the app's existing policy. Railway's own account rules add a gate. No age data collected, so no knowing collection.
- **Prevention:** Do not market family or child use cases. COPPA applies to services directed at children or with actual knowledge of under-13 users; neither should ever be true. **[Counsel]** on state age-appropriate design and app-store age-assurance laws, which are changing quickly.
- **Liability:** Low if the product stays adult and general-purpose.
- **Sev / Lik:** Medium / Low.

#### L12. The customer's contacts object

- **Trigger:** Someone learns their chats with a customer are copied to a third-party-hosted server.
- **Impact:** A privacy complaint, possibly to a regulator; in the EU a data subject request.
- **Handling:** As L1 for third parties.
- **Prevention:** Honest disclosure to customers (B11) that they are responsible for how they store other people's messages.
- **Liability:** The customer is the one storing their correspondence, as they could by backing up their phone to a cloud. 312.dev's role in arranging it is the open question. **[Counsel]**
- **Sev / Lik:** Medium / Low.

#### L13. Data residency and export controls

- **Trigger:** A customer needs data in a region; encryption export rules.
- **Handling:** Region picker; state where the control plane runs. Open-source encryption software publicly available is generally handled by notification under the US EAR; confirm. **[Counsel]**
- **Sev / Lik:** Low / Low.

### 2.8 Business

#### X1. The kickback does not cover support

- **Trigger:** Certain. A light always-on stack might cost a customer roughly 5 to 15 USD a month in usage [Inferred, unmeasured]; 15 to 25% of that is 0.75 to 3.75 USD. Kickbacks are computed on the template's resource usage, not platform fees [Verified]. One support email wipes out a customer-year.
- **Handling:** A management subscription billed by 312.dev (Stripe), which changes the liability picture: paying customers have stronger consumer-law claims and refund rights against 312.dev, and 312.dev becomes a merchant with tax obligations. **[Counsel]**
- **Prevention:** Measure real stack cost first. Decide whether this is a business or a public good before promising support.
- **Liability:** Free or kickback-only service supports lower caps and "as is"; paid service raises expectations. Cap liability at fees paid to 312.dev in the prior 12 months, with a small floor.
- **Sev / Lik:** High / High.

#### X2. Support load

- **Trigger:** Most tickets will be about things 312.dev does not control: Tailscale setup, exit devices, Railway billing, network logouts.
- **Handling:** Self-diagnosing status page per customer ("what is wrong and whose move it is"); guides; a community room; one support address with a stated response target and no SLA. To earn the 25% rate the template queue on Railway must be answered [Verified], which is a public support channel on Railway's site: answer there in neutral terms.
- **Prevention:** Every pause state carries its own fix instructions.
- **Liability:** Support replies are statements of the company. Templates for the hard ones (bans, lost messages, law enforcement).
- **Sev / Lik:** High / High.

#### X3. Dispute over lost messages or lost history

- **Trigger:** B10, R8, U2.
- **Handling:** Facts from the customer's own logs; apology where 312.dev erred; no compensation promises beyond the terms.
- **Liability:** Disclaimer of data-loss liability, backup responsibility on the customer, cap. Courts and consumer regulators look harder at disclaimers when the provider caused the loss by its own update. **[Counsel]**
- **Sev / Lik:** Medium / Medium.

#### X4. The customer wants a refund

- **Trigger:** Unhappy customer, or a surprise Railway bill.
- **Handling:** "Railway bills you and decides refunds; here is their billing support." If 312.dev charges a subscription, a simple no-questions refund of the last period is cheaper than any argument.
- **Prevention:** Cost estimates and usage warnings.
- **Liability:** Disclose the kickback so nobody later says 312.dev hid a financial interest in their usage. Never design for higher resource use.
- **Sev / Lik:** Low / Medium.

#### X5. Outages hurt reputation

- **Trigger:** U1, R2, B5 in public.
- **Handling:** A status page that separates "Seam", "Railway", "Tailscale" and each network; post-mortems for 312.dev-caused incidents.
- **Liability:** Honest public incident notes are admissions; keep them factual and reviewed.
- **Sev / Lik:** Medium / Medium.

#### X6. Tailscale changes its free plan or exit-node rules

- **Trigger:** Limits on the Personal plan, on exit nodes, or on device counts. Facts today: "We reserve the right to modify our Plans and any applicable service fees at any time"; the service is for "your own personal use or internal business purposes"; customers may not "sell, resell, rent or lease use of the Services" [Verified: https://tailscale.com/legal/terms, last updated 2026-08-25]. Tailscale's AUP has no clause on exit nodes or proxying [Verified: https://tailscale.com/tailscale-aup]. The free plan is described as for non-commercial use [Reported: Tailscale pricing page via search].
- **Assessment:** A customer routing their own personal messaging through their own device is personal use. 312.dev resells nothing and holds no Tailscale account in the flow. The residual risk is Tailscale deciding a third-party commercial service built on free personal tailnets is not what the free plan is for.
- **Handling:** Raise it with Tailscale partnerships before launch (also the route to a proper integration). Keep the egress layer swappable: plain WireGuard to the customer's router, or a self-hosted coordination server, are fallbacks.
- **Liability:** Terms name Tailscale as a third-party service the customer contracts with directly.
- **Sev / Lik:** High / Low.

#### X7. Bus factor of 1

- **Trigger:** Illness, burnout, a day job, a legal threat aimed at one person.
- **Impact:** No updates, no security fixes, no support; tokens sit in a store nobody is watching.
- **Handling / Prevention:** (1) Customer stacks keep running with the control plane dead: this is the single most important property. (2) A published continuity promise: if 312.dev stops, it will announce it, push a final release that turns the stack into a self-managed one, and delete all tokens. (3) A dead-man procedure a trusted second person can run: revoke the OAuth app, publish the notice. (4) Runbooks in the repository. (5) Everything open source so customers and the community can carry on.
- **Liability:** Abandoning a service that holds live credentials is a security incident waiting to happen; the wind-down plan is part of the standard of care.
- **Sev / Lik:** High / Medium.

#### X8. Upstream concentration

- **Trigger:** The mautrix bridges are mostly the work of one maintainer, who works for Beeper, which Automattic bought in April 2024 for a reported 125 million USD [Reported: https://www.bloomberg.com/news/articles/2024-04-09/wordpress-com-owner-acquires-beeper-messaging-app-at-heart-of-apple-spat]. A licence change, a slowdown, or a legal threat against upstream affects every bridge at once. Beeper is also the direct competitor.
- **Handling:** Pin known-good versions; keep forks ready to build; budget for contributing upstream.
- **Liability:** n/a. Business continuity.
- **Sev / Lik:** High / Low to Medium.

#### X9. A competitor or journalist frames Seam Plus as "WhatsApp ban evasion as a service"

- **Trigger:** A blog post, a forum thread, a quote of 312.dev's own words.
- **Impact:** Attracts exactly the attention sections L5 and R4 fear.
- **Prevention:** Never write that sentence yourself, anywhere. See section 3.4.
- **Sev / Lik:** High / Low to Medium.

### 2.9 Homeserver identity, push and the app (added group)

#### H1. Who owns the server name

- **Trigger:** A Matrix ID embeds the server name forever. If customer servers live at `name.seam.312.dev`, 312.dev controls DNS for every customer identity; if they use a Railway-generated domain, Railway does.
- **Impact:** 312.dev shutting down, losing the domain, or receiving a takedown ends every customer's identity. It also makes 312.dev look more like the operator.
- **Handling / Prevention:** Offer "bring your own domain" as the recommended path, with a 312.dev-provided name as the easy path and a documented consequence. If 312.dev provides names, use a separate registrable domain from the marketing site, so that one abusive customer flagged by browser safe-browsing lists or a registrar complaint does not taint seam.312.dev, and consider the Public Suffix List for cookie isolation.
- **Liability:** Providing the name is providing a service the customer depends on; cover it in terms and in the wind-down promise. **[Counsel]** on whether it weakens the publisher position.
- **Sev / Lik:** High / Low.

#### H2. Push gateway outage or abuse

- **Trigger:** The Cloudflare Worker fails, FCM or APNs credentials expire, or someone uses the open gateway to spam push tokens.
- **Detection:** Synthetic push every few minutes; error-rate alarms.
- **Impact:** No notifications for store builds; messages still arrive when the app is opened.
- **Handling:** UnifiedPush remains as the path that does not depend on 312.dev. Rate-limit per pusher and per token.
- **Liability:** The gateway is the one place 312.dev sits in the path of every customer, for every homeserver, Plus or not. It sees push tokens, room and event IDs and counts in transit. Keep it stateless, keep the 7-day no-token error log promise true, and name Google and Apple as recipients in the notice. With Seam Plus, 312.dev can now join a push token to a known customer; say so or design it out.
- **Sev / Lik:** Medium / Medium.

#### H3. The customer loses their Matrix recovery key or password

- **Trigger:** New phone, forgotten passphrase.
- **Impact:** Encrypted history unreadable. Password reset needs an admin action on their server.
- **Handling:** An admin reset is possible through the agent, initiated by the customer after Railway sign-in. That is 312.dev-mediated account takeover capability over the Matrix account, so it must be customer-initiated, logged and notified in the system room. Recovery keys cannot be recovered; say so at setup.
- **Liability:** A reset feature is also an attack path (S2). Log and notify.
- **Sev / Lik:** Medium / High.

#### H4. 312.dev's own infrastructure boundary is crossed

- **Trigger:** Convenience leads to a Seam job running on the Hetzner box or sharing a Scrolly resource.
- **Impact:** Breaks the decided separation; mixes personal and company liability; a compromise of one reaches the other.
- **Prevention:** Seam-only Cloudflare account, separate credentials, separate billing in the LLC's name, no shared secrets or CI. Treat a crossing as an incident.
- **Liability:** Entity separation is only as good as operational separation. **[Counsel]**
- **Sev / Lik:** Medium / Medium.

#### H5. Federation turned on

- **Trigger:** The customer wants to talk to other Matrix users.
- **Impact:** The server now stores and serves content from elsewhere, can be invited to abusive rooms, and its media repository caches remote media.
- **Handling:** Explicit toggle with a plain warning; sensible defaults (invite filtering, no public directory, authenticated media).
- **Liability:** The customer's choice as operator; see L10.
- **Sev / Lik:** Medium / Medium.

---

## 3. Liability strategy

Engineering-informed suggestions. All of it needs a lawyer licensed where 312.dev operates (Illinois) and, if EU or UK residents are served, advice there too. **[Counsel]** applies to the whole section.

### 3.0 The honest shape of the position

The intended story is: the customer is the operator; 312.dev publishes open-source software and helps the customer run it in the customer's own account.

What supports it:

- The customer holds the hosting account, pays the host, owns the data and can delete everything without 312.dev.
- The customer's own devices and network carry the traffic; 312.dev holds no Tailscale credential.
- The customer links each network themselves, on their own server; 312.dev never receives a third-party credential.
- 312.dev cannot delete the project, and the customer can revoke 312.dev in two places (Railway Authorized Apps, Tailscale device list).
- The software is open source and runs without 312.dev.

What undermines it, and should be faced before a plaintiff's lawyer points it out:

- 312.dev designs, selects, configures, deploys and updates the bridges, continuously, through a standing credential. That looks like operating.
- 312.dev profits in proportion to the customer's usage.
- 312.dev can, technically, read everything by deploying code.
- The egress design exists because the networks act against datacenter IPs.
- If 312.dev provides the server's domain name, it also controls the customer's identity.

The strategy is to move as many facts as possible from the second list to the first, and to write terms that describe the result accurately. Terms that contradict the architecture are worth little.

### 3.1 Customer as operator; 312.dev as publisher and agent

Suggested terms concepts (for counsel to draft):

- **Roles.** "You operate your server. It runs in your hosting account, under your agreement with your hosting provider, using your network connection. 312.dev publishes the software and, at your direction, performs deployment, configuration and maintenance tasks for you."
- **Authorisation clause.** "By connecting your hosting account you appoint 312.dev as your limited agent to do only the following in the project you select: deploy and update the Seam Plus software; apply configuration you choose; read operational status; restart services. You can end this authority at any time by revoking access with your hosting provider. 312.dev will not access the content of your communications."
- **Customer-directed actions.** Each network is enabled by an explicit customer action with a per-network notice, logged with a timestamp and the text shown. Nothing bridge-related is on by default. This is the factual basis for "the customer chose".
- **Not a communications provider.** "312.dev does not transmit, store or have custody of your messages. Your hosting provider hosts your server." Only true if the design keeps it true (section 5).
- **Independence.** "The software is open source. You may run it without 312.dev, and you may end 312.dev's involvement without losing your data."
- **Design choices that make the clause credible:** an "attended" mode with no stored token; an eject button; a customer-visible log of every action; per-network modules pulled at the customer's instruction.

Weak point to discuss with counsel: agency cuts both ways. An agent acting for a principal who is breaching a platform's terms is not obviously insulated, and after a cease and desist the agent's own continued acts are what a CFAA claim would target.

### 3.2 Warranty, indemnity, disclaimers, limitation, SLA

- **Customer warranties.** They own or are authorised to use each account they connect, the hosting account, the tailnet, and the exit device and its internet connection. They will comply with the terms of every third-party service they connect, and have read the notice that some services prohibit or restrict unofficial clients. They are 18 or over. They will not use the service for bulk, automated, commercial or unlawful messaging, or to misrepresent identity or location.
- **Acknowledged risk.** Plain-language, per network, at the point of enabling: the network may log out, restrict or permanently ban the account; 312.dev cannot prevent or reverse it; keep the official app.
- **Indemnity.** The customer indemnifies 312.dev for claims arising from their content, their use, their breach of third-party terms, and their choice of network and devices. Realistic value: a consumer indemnity is hard to enforce and rarely collectable. It is a deterrent and a negotiating point, not protection. Enforceability against consumers varies by state and is weak in the EU and UK.
- **Disclaimers.** "As is"; no warranty of availability, of compatibility with any third-party network, of uninterrupted bridging, of any egress property, or of fitness for emergencies. Third-party services named: hosting provider, Tailscale, each network, Google and Apple push.
- **Limitation of liability.** Exclude indirect and consequential loss, lost data and lost accounts; cap at the greater of fees paid to 312.dev in the previous 12 months or a small fixed sum. Carve-outs the law requires (gross negligence, wilful misconduct, and whatever consumer law forbids excluding).
- **SLA.** None. If a paid tier exists, at most a narrow one covering only the 312.dev control plane and website, with service credits as the sole remedy. Never an SLA on bridging, on a network, on Railway or on Tailscale.
- **Dispute terms.** Illinois governing law and venue, individual arbitration with class waiver and a small-claims carve-out, a one-year limitation period where allowed. Check enforceability for consumers and the mass-arbitration cost exposure.
- **Changes and termination.** 312.dev may remove any network or feature at any time, including in response to a legal demand, and may end management for abuse. On termination: tokens deleted, software keeps running under the customer's control.
- **Assent.** Clickwrap with an unticked box and a retained record of the version accepted. Browsewrap will not carry this much weight.
- **Geography.** Consider launching to US residents only. EU and UK consumer law makes several of the terms above unenforceable and adds GDPR duties.

### 3.3 Data protection position

- **312.dev as controller** for: account identifiers, the OAuth token, job and audit logs, health telemetry, support mail, website logs, push gateway processing.
- **Message content:** 312.dev aims to be neither controller nor processor, because it does not process it. This holds only if (a) telemetry carries no content or identifiers of the customer's contacts, (b) diagnostics are customer-reviewed before sending, and (c) 312.dev never uses its deploy capability to read data.
- **If a regulator or court sees the deploy capability as "access":** the fallback position is processor acting on documented instructions, so have a short DPA ready (subject matter, duration, instructions limited to the authorisation clause, confidentiality, security measures, sub-processors: Cloudflare; deletion on termination; breach notice). Offer it on request; it costs little.
- **Household exemption:** may cover the customer's own personal use; does not cover 312.dev (GDPR Recital 18).
- **Push gateway:** a real processing activity for every Seam user. Identifiers in transit, no retention, named recipients (Google, Apple). Already described in the app policy; extend it to cover the link between a Seam Plus account and its pushes.
- **Privacy notice rewrite:** the current policy covers the Android app only and says 312.dev holds nothing. Add a Seam Plus notice: data inventory, purposes, retention per item, Cloudflare as processor, Railway and Tailscale as independent third parties, the kickback, law-enforcement policy, breach notification, a company contact address on the company domain, and rights handling.
- **US state law:** below the usual thresholds at this size, but breach-notification statutes apply to everyone, and Illinois law applies to an Illinois company.
- **Security statements:** only claim what is true. "Encrypted at rest" for tokens must mean a key an attacker of the database does not also get.

### 3.4 Marketing wording rules

Never, in any channel, including replies, commit messages, issue titles, the Railway template listing and internal documents:

- "Unofficial WhatsApp" or any network name used as a product name, in a domain, in an ad keyword or in a store listing.
- Third-party logos, icons, brand colours or screenshots of their apps.
- "Avoid bans", "evade detection", "undetectable", "bypass", "looks like a real device", "residential IP", "stealth", "anti-ban".
- "Safe", "won't get banned", "compliant with", "approved by", "partner of", "works with WhatsApp" phrased as endorsement.
- "End-to-end encrypted" about bridged conversations without the qualification in B11.
- "We can't access your data" (see finding 4). Say what is stored and how to revoke it.
- Comparisons that name Beeper or others by their trouble with platforms.
- Any suggestion of use for business outreach, marketing, automation or multiple accounts.

Say instead:

- "Your own Matrix server, in your own hosting account. You own the data."
- "Optional open-source connectors for other chat networks, which you set up and control."
- "Your server's traffic goes out through your own home network, on a device you choose. If that device is unreachable, connectors pause."
- "Some networks restrict third-party software. You are responsible for following the terms of the services you connect."

Naming networks: a plain-text factual list in documentation, behind sign-in or at least off the landing page and out of ads, is nominative use and far lower risk than headline branding. Counsel should set the line.

The Railway template listing is public marketing whether intended or not. Options: list a neutral "Seam homeserver" template (homeserver plus agent) and have connectors added afterwards as customer-selected modules. That also keeps the kickback-eligible template free of anything Railway's AUP reviewer would stop on. Whether module usage then counts toward the kickback needs checking.

Internal documents: rewrite `seam-plus.md` so the purpose of home egress is stated as locality and ownership of traffic. The current sentence about datacenter IPs being flagged and banned is accurate, and it is also the sentence opposing counsel would quote.

### 3.5 Abuse, takedown and repeat-violator process

- **Contacts:** `abuse@`, `legal@`, `security@` and `privacy@` on the company domain, monitored, with a published response target. A `security.txt`. A registered DMCA agent.
- **Abuse policy:** what is prohibited; what 312.dev can and cannot do (it can end its own involvement; it cannot seize a customer's server); how to report; that reports about content are also sent to the hosting provider.
- **Repeat violators:** termination and refusal of re-enrolment, keyed on hosting account ID. Written down and followed.
- **Platform demands:** the comply-fast procedure in L5, written as a runbook with a named decision-maker and counsel's contact.
- **Law enforcement:** published guidelines; service address; what records exist; customer notice policy.
- **Transparency:** a yearly note with counts of legal demands, abuse terminations and security incidents. Small numbers are fine; the habit is the point.

### 3.6 Data minimisation as defence

| Item | Rule |
|---|---|
| Railway refresh token | Envelope-encrypted; key and ciphertext in different trust domains; client secret in a third; never logged; deleted on disconnect and on any `invalid_grant` |
| Access tokens | In memory for one job; never stored |
| Scope | `project:member` on one project, `offline_access`; add `email` only if needed |
| Third-party credentials | Never touch 312.dev systems. Linking happens between the customer's client and the customer's server |
| Telemetry from the agent | Fixed, published schema: component versions, states, counters, timestamps. No room IDs, user IDs, phone numbers, contact names, message bodies, exit-node public IPs or tailnet names |
| Exit classification | Done inside the customer's project against a bundled ASN database; only the verdict leaves |
| Logs | Control-plane logs keep job metadata 90 days; web logs 14 days with IPs truncated; push gateway error logs 7 days with no tokens, as already promised |
| Diagnostics | Built on demand in the customer's project, shown to the customer, sent only when they choose, deleted after 30 days |
| Backups | Encrypted with a customer-held key; 312.dev never holds the key or the data |
| Audit log | Every 312.dev action per project, visible to the customer, append-only, retained for the limitation period |
| Acknowledgements | Per-network risk acknowledgements and terms acceptance: kept for the life of the account plus the limitation period, because they are 312.dev's evidence |

### 3.7 Insurance and entity structure

- **Insurance:** a technology errors and omissions policy combined with cyber liability (first-party breach response and third-party claims) is the standard small-software package. Ask specifically whether claims arising from customers' violation of third-party terms, and intellectual-property claims by platforms, are covered; many policies exclude them. Disclose the business accurately on the application or the cover is void. Get quotes before launch; premiums and exclusions will say a lot about how underwriters see the risk.
- **Entity:** an LLC protects personal assets only if formalities hold: separate bank account, contracts and accounts (Railway publisher, Cloudflare, Apple, Google, domain) in the LLC's name, adequate capitalisation, no mixing with personal infrastructure (H4). Personal acts by the founder (writing the code, operating the service) can still attract personal claims.
- **Separation options to discuss:** a separate LLC for Seam Plus so a claim does not reach the Seam app or other 312.dev products; separate store developer accounts are harder (both stores link related accounts and dislike evasion), so honest separation of function matters more than separate paperwork.
- **Personal accounts:** expect platform enforcement to reach the founder's personal WhatsApp, Facebook, Instagram and Google accounts (Barinsta). Decide what would be lost and prepare.

### 3.8 Keeping the store apps clean

- The Seam app is a Matrix client. It ships no bridge code, no network logos, no network-specific strings beyond what any Matrix client renders from server data.
- Store listings, screenshots and review notes never mention bridges or other networks.
- At most one neutral link: "Get a server", opening the website in the system browser. No sign-up, purchase or management UI for Seam Plus inside the store builds (this also avoids in-app purchase rules).
- Features that exist to serve bridges (contact matching to start chats, bridge login helpers) are implemented and described as generic Matrix features, or gated to non-store builds.
- The push gateway is described accurately in the app's privacy labels (identifiers, not content).
- Prepare the reviewer answer in L7 and keep it true.
- The same app build works with any homeserver; Seam Plus is never required. This is the factual core of the separation.

---

## 4. Precedents and sources

### 4.1 Beeper

- **Beeper Cloud:** bridges run on Beeper's servers; messages pass through Beeper. **On-device connections** were announced on 16 July 2025: connections run on the user's device, "your messages never leave your device and are not stored on Beeper servers", covering WhatsApp, Instagram, Messenger, LinkedIn, Signal, Telegram, X, Google Voice and others [Verified: https://help.beeper.com/troubleshooting/beeper-on-device-vs-beeper-cloud-what-goes-to-beeper-servers ; Reported: https://9to5google.com/2025/07/16/beeper-plus-features-better-privacy-announcement/]. Beeper gives privacy as the reason; it does not cite bans or IP reputation. The move also happens to put the traffic on the user's own IP and the custody on the user's own device, which is the same direction Seam Plus takes by other means.
- **Beeper Mini:** launched December 2023, registering phone numbers directly with iMessage; Apple confirmed within days that it "took steps" against "techniques that exploit fake credentials" [Reported: https://www.macrumors.com/2023/12/10/apple-confirms-it-shut-down-beeper-mini/ ; https://techcrunch.com/2023/12/08/apple-cuts-off-beeper-minis-access-after-launch-of-service-that-brought-imessage-to-android/]. Beeper's workarounds led to users' Macs being blocked from iMessage [Reported: https://www.macrumors.com/2023/12/14/beeper-mini-continued-outages]. Apple used technical blocking, not a lawsuit. The US Department of Justice later cited the episode in *United States v. Apple*, No. 2:24-cv-04055 (D.N.J., filed 21 March 2024) [Reported: https://techcrunch.com/2024/03/21/doj-calls-out-apple-for-breaking-imessage-on-android-solution-beeper].
- **Acquisition:** Automattic bought Beeper in April 2024 for a reported 125 million USD and merged it with Texts.com [Reported: https://www.bloomberg.com/news/articles/2024-04-09/wordpress-com-owner-acquires-beeper-messaging-app-at-heart-of-apple-spat].
- **Lessons:** a well-funded company has run cloud bridges to Meta's networks for years without a public lawsuit, which suggests tolerance at low visibility, not permission. The one time it sought headlines and touched registration systems, it was shut out in days. Do not escalate technically after a block.

### 4.2 Element One

- Launched October 2021 at 5 USD a month with hosted bridges to WhatsApp, Signal and Telegram; Element stated that E2EE "is necessarily broken" across the bridges [Reported: https://element.io/blog/element-one-all-of-matrix-whatsapp-signal-and-telegram-in-one-place ; https://www.theregister.com/2021/10/26/element_one/]. Press at the time noted the risk of WhatsApp "abruptly pulling up the drawbridge" [Reported: https://www.theregister.com/2021/09/09/element_whatsapp/].
- **I could not confirm that Element dropped the bridges or why.** Element's documentation still describes the WhatsApp bridge, and an Element status incident in January 2025 concerned the Element One Telegram bridge [Reported: https://docs.element.io/latest/element-support/bridges/using-the-whatsapp-bridge/ ; https://status.element.io/]. Element has been sunsetting older products ("ESS Classic") [Reported: https://docs.element.io/latest/element-server-suite-pro/migration/], so the current status should be checked directly before it is cited either way.
- What is documented: the Matrix.org Foundation removed its Slack bridge (announced 28 November 2025, removed 13 January 2026) because bridges to proprietary platforms come "at a high cost, both financially and in terms of reliability", the bridge was unmaintained, and there were not enough paying customers. No legal reason is given [Verified: https://matrix.org/blog/2025/11/removing-slack-bridge/].
- **Lesson:** the documented killer of hosted bridges is maintenance cost against thin revenue (X1, B5), not litigation.

### 4.3 Meta and WhatsApp against unofficial clients

- **Terms:** WhatsApp's terms forbid users to "reverse engineer, alter, modify, create derivative works from, decompile, or extract code from our Services", to "gain or attempt to gain unauthorized access to our Services or systems", and to "create accounts for our Services through unauthorized or automated means", "directly or through automated means"; WhatsApp "may modify, suspend, or terminate your access ... anytime for any reason" [Verified: https://www.whatsapp.com/legal/terms-of-service].
- **Enforcement on users:** temporary bans for GB WhatsApp and WhatsApp Plus users since 2019, with warnings of permanent bans; WhatsApp says such apps "violate our Terms of Service" [Reported: https://www.osnews.com/story/129591/whatsapp-temporarily-bans-accounts-using-third-party-clients/ ; https://techcabal.com/2021/07/08/times-up-as-whatsapp-threatens-to-block-gb-whatsapp-users/]. The help-centre page itself would not load for me (https://faq.whatsapp.com/1217634902127718).
- **Litigation:** *Meta v. HeyMods / Highlight Mobi / HeyWhatsApp*, N.D. Cal. 3:22-cv-05711, filed 4 October 2022: unofficial WhatsApp apps carrying malware that hijacked over a million accounts to send spam, plus trademark claims. Outcome not found [Reported: https://www.engadget.com/meta-sues-app-developers-whatsapp-accounts-104210186.html ; https://news.bloomberglaw.com/tech-and-telecom-law/meta-sues-to-stop-malicious-whatsapp-scheme-affecting-millions]. *WhatsApp v. NSO Group*: liability for unauthorised access to WhatsApp servers, damages reduced from about 167 million to about 4 million USD, with an injunction [Reported: https://www.aljazeera.com/news/2025/10/18/us-court-bars-israeli-spyware-firm-from-targeting-whatsapp-users]. Both are far from Seam Plus on the facts (malware, spyware), and both show Meta litigates over access to its systems.
- **Letters and takedowns against developers:** DMCA notice to GitHub against WhatsAPI-style repositories, February 2014 [Reported: https://boingboing.net/2014/02/21/whatsapp-abused-the-dmca-to-ce.html ; https://news.ycombinator.com/item?id=7390488]; legal letters to independent developers, 2018 [Reported: https://www.thestar.com.my/tech/tech-news/2018/07/05/whatsapp-sends-cease-and-desist-letters-to-indie-devs]; Barinsta (open-source Instagram client), cease and desist from Perkins Coie for Facebook on 26 July 2021, repository removed, developers' accounts suspended [Reported: https://austinhuang.codeberg.page/barinsta.html]; InstaPy [Reported: https://algorithmwatch.org/en/facebook-goes-after-instapy/].
- **Lesson:** Meta's ordinary tools against small developers are letters and account suspensions; lawsuits follow spam, malware, scraping or defiance.

### 4.4 Contract and CFAA cases on access against a platform's wishes

- *Facebook v. Power Ventures* (9th Cir. 2016): users had consented to Power's access; violating terms alone was not a CFAA violation, but continuing after a cease and desist was [Reported: https://www.fortune.com/2016/07/12/facebook-cfaa]. The closest analogy to an intermediary acting with user consent.
- *Meta v. BrandTotal* (N.D. Cal. 2022, No. 3:20-cv-07182): breach of terms for automated collection; CFAA liability for password-protected data via fake accounts; settled with injunction [Reported: https://law.justia.com/cases/federal/district-courts/california/candce/3:2020cv07182/367276/344/ ; https://www.courthousenews.com/judge-rules-brandtotals-data-harvesting-violates-metas-terms-of-use-and-anti-hacking-laws/].
- *hiQ v. LinkedIn*: after years of CFAA argument, ended on contract: stipulated 500,000 USD judgment and permanent injunction, December 2022 [Reported: https://www.proskauer.com/blog/hiq-and-linkedin-reach-proposed-settlement-in-landmark-scraping-case ; https://www.zwillgen.com/alternative-data/hiq-v-linkedin-wrapped-up-web-scraping-lessons-learned/].
- **Lesson:** the durable claim is breach of contract and inducing it; the CFAA risk turns on notice. Respond to a letter by stopping.

### 4.5 Other networks' terms

- **Telegram:** publishes API terms under which third-party clients are permitted, with naming rules (no "Telegram" in the title unless preceded by "Unofficial") [Reported: https://core.telegram.org/api/terms]. Lowest-risk bridge.
- **Discord:** automating user accounts outside the bot API "is forbidden, and can result in an account termination" [Reported: https://support.discord.com/hc/articles/115002192352].
- **Twitter/X:** banned third-party clients by developer agreement in January 2023 [Reported: https://www.macrumors.com/2023/01/20/twitter-bans-third-party-apps/].
- **Google:** I found no term specific to Google Messages for web. Google's general terms restrict reverse engineering and certain automated access [Reported: https://policies.google.com/terms]. [Unverified] for the specific bridge.
- **Signal, LinkedIn:** not verified in this research. Check their current terms before enabling.

### 4.6 EU Digital Markets Act

- Article 7 obliges designated gatekeepers to make basic messaging functions interoperable, on request and free of charge, with other providers of number-independent messaging services operating or planning to operate in the EU. Phases: one-to-one messaging and file sharing (in force), groups (September 2025 deadline), calls (September 2027). Meta is designated for WhatsApp and Messenger [Verified: https://digital-markets-act.ec.europa.eu/developer-portal/messaging-interoperability_en].
- Meta requires an agreement under its reference offer and equivalent encryption; BirdyChat and Haiket were the first to launch with WhatsApp in November 2025, for users in the European Region, opt-in, mobile only [Verified in part: https://about.fb.com/news/2025/11/messaging-interoperability-whatsapp-enables-third-party-chats-for-users-in-europe/ ; https://engineering.fb.com/2024/03/06/security/whatsapp-messenger-messaging-interoperability-eu/].
- **Effect on Seam Plus:** none today. The right belongs to providers who contract with Meta, not to users or to unofficial clients. Longer term it is a route to sanctioned WhatsApp and Messenger connectivity for EU users, though a model where each customer runs their own server raises the question of who the "provider" is.

### 4.7 Lawsuits or demands against Matrix bridge projects

- I found none against the mautrix bridges or other Matrix bridge projects. Absence of search results is weak evidence; GitHub's public DMCA repository (https://github.com/github/dmca) can be searched by project name for certainty.
- Related: Libera.Chat had its Matrix bridge disabled over abuse and operational concerns, a network-operator action, not a legal one [Reported: https://libera.chat/news/matrix-bridge-disabled-retrospective].

### 4.8 A security precedent

- **Sunbird / Nothing Chats (November 2023):** an iMessage bridge service that routed Apple ID credentials through the vendor, sent data over plain HTTP, exposed a Firebase store with over 630,000 media files and sent messages to an error tracker. Pulled from Play within a day [Reported: https://9to5google.com/2023/11/18/nothing-chats-sunbird-unencrypted-data-privacy-nightmare/ ; https://www.malwarebytes.com/blog/news/2023/11/nothing-chats-pulled-from-google-play]. The lesson for Seam Plus is the rule that credentials and content never touch 312.dev, and that error reporting must be content-free.

### 4.9 Railway

- **AUP / Fair Use:** prohibits, among other things, unsolicited bulk messages and "other abuse of the platform, including cryptocurrency mining, torrenting, reselling compute resources, evading usage or billing limits, operating proxies or anonymization services, or running bots or scrapers that violate applicable terms of service"; Railway "may investigate any suspected violation ... and remove or disable access to any content or resource" [Verified: https://railway.com/legal/fair-use ; https://railway.com/legal/acceptable-use].
- **Staff positions:** no pre-approval; personal VPN and proxy servers treated as not allowed; a "Mirrors / Userbots" item aimed at Telegram userbots as opposed to the Bot API; MTProto proxy "not a straightforward deny", depending on personal use and scale [Reported: https://station.railway.com/questions/telegram-mt-proto-proxy-allowed-bf7b570d ; https://station.railway.com/questions/clarification-regarding-railway-fair-use-3e9bff68 ; https://station.railway.com/questions/is-a-private-single-user-xray-vless-pro-47ef416b]. Note that the stack is a proxy *client* (it uses the customer's exit node), not a proxy service for others; that is the argument to put to Railway.
- **Kickbacks:** 15% base, 25% with template-queue support; marketplace-published templates only; must comply with Fair Use and Terms [Verified: https://docs.railway.com/templates/kickbacks].
- **OAuth:** scopes and consent [Verified: https://docs.railway.com/integrations/oauth/scopes-and-user-consent]; token lifetimes and rotation [Reported: https://docs.railway.com/integrations/oauth/login-and-tokens ; https://docs.railway.com/reference/oauth/troubleshooting]; role permissions [Verified: https://docs.railway.com/reference/project-members].
- **Terms of service:** the full text did not load through my tool (a summary page was served). Counsel should read https://railway.com/legal/terms directly for indemnity, termination and data-deletion language.

### 4.10 Tailscale

- **Terms (updated 25 August 2026):** use "solely for your own personal use or internal business purposes"; no "sell, resell, rent or lease use of the Services"; the customer is responsible for their permitted users; Tailscale may modify plans and suspend access [Verified: https://tailscale.com/legal/terms].
- **AUP (updated 30 June 2025):** bans spam, malware, unauthorised access, illegal content and the like; no clause on exit nodes or proxying [Verified: https://tailscale.com/tailscale-aup].
- **Product facts:** exit nodes available on all plans; key expiry can be disabled per device on all plans; userspace networking mode for containers without a TUN device [Reported: https://tailscale.com/docs/features/exit-nodes ; https://tailscale.com/docs/features/access-control/key-expiry ; https://tailscale.com/docs/concepts/userspace-networking].
- **OAuth limits and the partnership route:** as recorded in `seam-plus.md`.

### 4.11 App stores

- Apple App Review Guidelines 5.2.2 (third-party services must be specifically permitted) [Reported: https://developer.apple.com/app-store/review/guidelines/]. Google Play policy on apps that use a service "in a manner that violates its terms of service" [Reported: https://support.google.com/googleplay/android-developer/answer/16559646].

### 4.12 Child-safety reporting

- 18 U.S.C. 2258A: duty on providers with actual knowledge; no duty to monitor; expanded by the REPORT Act (Pub. L. 118-59) [Reported: https://www.law.cornell.edu/uscode/text/18/2258A ; https://www.congress.gov/118/plaws/publ59/PLAW-118publ59.htm].

---

## 5. Design requirements the architecture must satisfy

A checklist. "Must" items are ones where a failure creates harm or liability that terms cannot fix.

### 5.1 Egress and the kill switch

- [ ] **Must:** Before any other work, prove on Railway whether a container's direct egress can be blocked. If it cannot, document the kill switch as proxy-only and decide whether that is acceptable or whether the bridge tier needs a different host.
- [ ] **Must:** The agent enforces egress policy with no dependency on the control plane, the website or any 312.dev endpoint.
- [ ] **Must:** Fail closed. If tailscaled, the exit node, the filter proxy or the agent itself is down or uncertain, bridges have no working path out. Direct egress is never a fallback.
- [ ] **Must:** No datacenter egress without a per-customer, per-network, explicit and logged opt-in. No release may change that default.
- [ ] **Must:** Each bridge release passes a CI test in a sandbox where everything but the proxy is blackholed: the bridge works, and makes zero direct connection attempts, including DNS.
- [ ] **Must:** Continuous verification from inside the project: observed egress IP and its ASN class, checked on a timer and on every state change, by the same path the bridges use.
- [ ] Hysteresis on failover, a cap on exit switches per day, and jittered reconnects after an outage.
- [ ] "Home only" pinning by ASN for mobile exit devices; warn on country change.
- [ ] Exit classification done locally with a bundled database; only the verdict is reported.
- [ ] The agent supervises tailscaled so a pending login cannot crash-loop the service.
- [ ] Tailscale state persists on the volume so redeploys do not create duplicate devices.
- [ ] Key-expiry warnings at 30, 7 and 1 days; Tailnet Lock and device-approval states detected and explained.

### 5.2 Tailnet isolation

- [ ] **Must:** tailscaled runs only in the agent service, with shields-up; no subnet routes accepted; exit-node LAN access off.
- [ ] **Must:** Bridges reach the outside only through a filtering proxy that denies tailnet, private, link-local and loopback destinations by resolved address.
- [ ] **Must:** Offer a tailnet policy snippet that tags the node and limits it to internet-only, and tell the customer why it matters.
- [ ] Refuse or hard-warn on organisation tailnets.
- [ ] 312.dev never holds a Tailscale key, token or API credential.

### 5.3 Control plane and tokens

- [ ] **Must:** Request the narrowest scope; store one project ID per customer and refuse calls to any other.
- [ ] **Must:** Refresh tokens are envelope-encrypted with the key outside the store that holds the ciphertext; the OAuth client secret is held separately from both.
- [ ] **Must:** Single-writer token refresh per customer; persist the new token before use; never reuse a rotated token; treat `invalid_grant` as disconnect.
- [ ] **Must:** A tested breach lever: rotate the client secret and revoke all grants, plus a prepared customer notice.
- [ ] **Must:** Every action against a customer project is written to an append-only log the customer can read, and reconciled against Railway's deployment history by a monitor outside the control plane.
- [ ] **Must:** The token scope stays non-destructive (no project or volume deletion).
- [ ] Offer a mode with no stored token: the stack self-updates from signed releases and the customer signs in for changes.
- [ ] Hardware-key MFA on every account that can change production (Cloudflare, registrar, GitHub, Railway publisher, Apple, Google).
- [ ] Seam-only Cloudflare account; no shared credentials, CI or infrastructure with the Hetzner box or Scrolly.
- [ ] Treat all customer-supplied config and log text shown in the dashboard as untrusted input.

### 5.4 Agent, stack and updates

- [ ] **Must:** The stack keeps running, bridging and enforcing egress if 312.dev disappears. An eject path turns it into a self-managed deployment.
- [ ] **Must:** Releases are manifests of image digests signed by an offline hardware-held key; the agent verifies before applying; a root key can rotate release keys.
- [ ] **Must:** Staged rollout rings with automatic halt and rollback on health regression.
- [ ] **Must:** A verified snapshot before every migration; free-space check; restore on failure.
- [ ] **Must:** Updates never enable a network, widen exposure, turn on federation or add telemetry without an explicit customer action.
- [ ] **Must:** The agent owns a small set of safety-critical config keys (proxy, listeners, permissions, relay mode) that the manual YAML overlay cannot override without switching to unmanaged.
- [ ] The agent dials out to the control plane; nothing listens for 312.dev inbound.
- [ ] Each network is a separately removable module, with a catalogue switch that stops 312.dev deploying, updating or configuring it within days of a decision.
- [ ] Drift detection with adopt, revert or unmanaged choices; never silent overwrite.
- [ ] Compatibility: server releases keep working with the two previous app releases; the app degrades by capability.
- [ ] Portability: the stack is a plain container bundle that runs on any Docker host, with Railway as one adapter.

### 5.5 Data handling

- [ ] **Must:** Third-party network credentials, cookies, QR payloads and session data never transit or rest on 312.dev systems.
- [ ] **Must:** Telemetry follows a published schema with no content and no identifiers of the customer's contacts, rooms or networks' accounts; enforced by tests.
- [ ] **Must:** Default log levels never include message bodies; secrets are generated in the project and kept off service variables where possible.
- [ ] **Must:** Diagnostics are built on demand, previewed by the customer and sent only on their action.
- [ ] **Must:** Export of everything, and a documented full-deletion path, exist at launch.
- [ ] Agent-run encrypted backups to a customer-chosen destination with a customer-held key, each verified, with the last good restore point displayed.
- [ ] Backfill capped and opt-in; media retention defaults; volume alarms at 70, 85 and 95% with automatic stop of media and backfill at 90%.
- [ ] Push gateway stays stateless; no token or event ID retention; per-pusher rate limits.
- [ ] Retention schedule from section 3.6 implemented as code, not intention.

### 5.6 Defaults that limit abuse and exposure

- [ ] **Must:** Federation off, registration closed, no public room directory, authenticated media, by default.
- [ ] **Must:** Rate limits on outbound bridge traffic; one account per network per stack by default; no bulk or automation features.
- [ ] **Must:** Per-network enablement requires a specific, logged acknowledgement of that network's risk.
- [ ] Bridges default to not sending read receipts, typing or presence.
- [ ] Customer servers live on a registrable domain separate from the marketing site, or on the customer's own domain.
- [ ] Password or admin resets through the agent are customer-initiated, logged and announced in the system room.

### 5.7 Legal and operational readiness (before the first customer)

- [ ] Railway's position on the workload obtained in writing, or the uncertainty disclosed to customers.
- [ ] Kickback attribution for the chosen deploy path confirmed; kickback disclosed to customers.
- [ ] Seam Plus terms, privacy notice, acceptable use policy, law-enforcement guidelines, security page, DMCA agent, and `abuse@` / `legal@` / `security@` / `privacy@` addresses on the company domain.
- [ ] Clickwrap with versioned records.
- [ ] Marketing word list from section 3.4 applied to the site, the template listing, the repositories and internal documents.
- [ ] Runbooks: breach, bad release, platform cease and desist, Railway restriction, law-enforcement request, CSAM report, wind-down.
- [ ] Insurance quotes obtained; entity and account ownership tidy.
- [ ] Store builds reviewed against section 3.8; reviewer statement prepared.
- [ ] A named second person who can run the wind-down procedure.

---

## 6. Open questions this research could not close

1. Can a Railway container's direct egress be blocked at all? (Decides E8 and the host choice.)
2. Will Railway accept this workload, and will API-driven deploys earn the kickback?
3. Is Element One still selling bridges, and if not, why?
4. What are the current Signal, LinkedIn and Google Messages terms on third-party clients?
5. How do the networks react to an egress IP that moves between home, carrier and another country?
6. Real monthly Railway cost of the stack, which sets the whole business case.
7. SCA classification of 312.dev and of the push gateway; whether a no-stored-token mode changes legal exposure. **[Counsel]**
8. Whether to rebuild bridge images or pull upstream ones, weighed for supply chain against the publisher position. **[Counsel]**
