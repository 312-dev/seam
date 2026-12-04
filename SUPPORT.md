<!--
SPDX-FileCopyrightText: 2026 312.dev LLC

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Getting help with Seam

Seam is a Matrix client. It shows what your homeserver and your bridges send it, so the first
question is usually which of the three has the problem.

| What is wrong | Where to go |
|---|---|
| Seam crashes, draws something wrong or loses a message that another Matrix client shows | [Open a bug report](https://github.com/312-dev/seam/issues/new/choose) |
| You have an idea for Seam | [Open a feature request](https://github.com/312-dev/seam/issues/new/choose) |
| You found a security problem | [SECURITY.md](SECURITY.md), not a public issue |
| A chat from another network is missing, late or will not send, in every Matrix client | The bridge's own project. For mautrix bridges, start at [docs.mau.fi](https://docs.mau.fi/bridges/) |
| You cannot sign in, or your account has a problem | Whoever runs your homeserver |
| You want to delete your account | Settings, Security, Delete account in Seam, or your homeserver's operator. Seam has no accounts of its own |
| A question about the privacy policy or the terms | graysonadams@gmail.com |

Before opening an issue, search the [existing ones](https://github.com/312-dev/seam/issues). In a
bug report, the Seam version, the platform and the name of the bridge (if the chat is bridged) save
a round of questions.

Seam does not provide homeservers or bridges and cannot help set them up. The
[Matrix.org bridge directory](https://matrix.org/ecosystem/bridges/) lists what exists.

There is no paid support.
