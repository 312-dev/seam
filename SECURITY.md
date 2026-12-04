<!--
SPDX-FileCopyrightText: 2019-Present Christian Kußowski
SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
SPDX-FileCopyrightText: 2026 312.dev LLC

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Security policy

## Reporting a vulnerability

Please do not open a public issue for a security problem.

Report it privately through GitHub:
<https://github.com/312-dev/seam/security/advisories/new>
(the repository's Security tab, "Report a vulnerability"). If you cannot use GitHub, email
graysonadams@gmail.com with "Seam security" in the subject.

It helps to include:

- the Seam version and the platform (Android, iOS, macOS, Windows or Linux);
- how to reproduce the problem, or a proof of concept;
- what an attacker gains: whose messages, keys or account are exposed, and under what conditions;
- whether a bridge or a particular homeserver is involved.

## What to expect

Seam has one maintainer. Expect an acknowledgement within a week.
After that you will hear whether the problem could be reproduced and what the plan is, and we
will agree a disclosure date with you. Reporters are credited in the advisory unless they ask not
to be.

There is no bug bounty.

## Scope

In scope: this repository, and the builds 312.dev LLC publishes from it.

Reported elsewhere:

- A problem that also exists in FluffyChat should go to
  [FluffyChat's advisories](https://github.com/krille-chan/fluffychat/security/advisories/new) as
  well. Tell us too, so the fix lands in Seam.
- The Matrix protocol, the Matrix Dart SDK and vodozemac:
  [the Matrix.org security disclosure policy](https://matrix.org/security-disclosure-policy/).
- Bridges and homeservers: their own projects.

## Supported versions

Only the latest release on each platform receives security fixes.
