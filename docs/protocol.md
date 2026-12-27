# SWAVO protocol v1

One protocol, three independent implementations: Kotlin (`android/core/src/main/kotlin/app/swavo/core`),
C# (`windows/src/Swavo.Core`) and Swift (`apple/Sources/SwavoCore`, used by the macOS and iOS/iPadOS apps
and by `swavo-node`). They must not share code; they only share this document and the tests in
`tests/interop/`.

## Ports

| What | Port | Transport |
|---|---|---|
| Discovery | `47821` UDP (configurable via `discoveryPort`) | broadcast announcements every 2 s, probe and reply |
| Device link | `47822` TCP, TLS (configurable via `listenPort`) | mutual TLS, length-prefixed frames |

## Discovery

Datagrams are UTF-8 JSON with `"swavo":"swavo"`, `"t":"announce"` or `"t":"probe"`, protocol version `v`,
device id/name/platform, the device's listen port and the active pairing session id (or empty). A receiver
answers probes and records the sender in its nearby list. Announcements also carry the pairing session so
the other side can offer to join it. Discovery only advertises; no data is trusted from it. Anything used
for a connection is authenticated by the TLS + pairing handshake.

## Link handshake

Both sides generate a self-signed ECDSA P-256 certificate on first run (DER, CN "SWAVO <platform> device")
and keep the private key in `identity.json` (private app storage). The SHA-256 of the certificate DER is
the device fingerprint. Peers are stored with the fingerprint they showed when pairing, and every later
handshake must present the same certificate.

1. TCP connect, TLS handshake with client certificates required on both ends (`needClientAuth`; on Apple
   platforms Network.framework with a PKCS#12 `SecIdentity`, on Linux OpenSSL). The peers are verified
   against the pinned fingerprint from the paired record, not against a CA: JCA `TrustManager`, .NET
   `SslStream` remote-certificate callback, OpenSSL peer-certificate check, or (Network.framework) the
   peer certificate chain read from the TLS metadata — all compare the SHA-256 of the leaf DER.
2. Both send `HELLO` with device id, name, platform, protocol version and a random nonce.
3. Each side proves it holds the link key: `HMAC-SHA256(linkKeyHex, "swavo-link|" + role + "|" + ownNonce + "|" + peerNonce)`
   sent as `AUTH_PROOF`; the other side checks it and answers `AUTH_OK` or `AUTH_FAIL`.
4. On failure the socket is closed. On success the link is live (`PING`/`PONG` keepalive every 8 s, 35 s idle timeout).

Only the device with the smaller device id dials, so two paired devices never open two links at once.
Reconnect is attempted on a short timer and also triggered by discovery announcements.

## Pairing

1. Device A calls `startPairing()`: a random 6-digit code and session id, valid for 2 minutes. It is
   advertised in discovery and answered over UDP probes.
2. Device B either discovers the session or is told address/port/session/code out of band, then calls
   `joinPairing(address, port, sessionId, code)`.
3. B connects to A's TCP port and sends `HELLO` + `PAIR_JOIN{sessionId, code, device info, ephemeral ECDH public key}`.
4. A checks the session is live and the code matches (constant-time compare). On a wrong code it answers
   `PAIR_RESULT{ok:false}` and burns an attempt; repeated failures end the session.
5. On success A replies with its own `PAIR_RESULT{ok:true, peer info, ephemeral ECDH public key}`. Both sides derive
   `linkKey = HKDF-SHA256(ikm = ECDH(own ephemeral private, peer ephemeral public), salt = sessionId, info = "swavo-pair-v1")`.
6. Each stores a `PeerRecord` (deviceId, name, platform, fingerprint, linkKey, last address/port, lastSeen).
   The pairing session is single use.

Revoking deletes the peer record and its link key under the same state lock used when a handshake finishes,
so a handshake racing a revoke cannot leave a live link behind. A revoked device is rejected at the TLS
identity check ("unknown device"), and still rejected after both sides restart.

## Frames

```
+--------------------+--------+---------------------+
| length  u32 big-end | type 1 | payload (length-1)  |
+--------------------+--------+---------------------+
```

Control messages are JSON payloads (no padding). File data travels as binary `CHUNK` frames with a small
binary header (transfer id hash, item index, offset, data). Max frame is 16 MB; chunk payload is 128 KB.

### Message types

| # | Name | Direction | Purpose |
|---|---|---|---|
| 0x01 | HELLO | both | identity + nonce |
| 0x02–0x05 | AUTH_CHALLENGE / AUTH_PROOF / AUTH_OK / AUTH_FAIL | both | link authentication |
| 0x06/0x07 | PING / PONG | both | keepalive |
| 0x10 | OFFER | sender → receiver | transfer manifest (id, kind, items: name, rel path, size, mtime) |
| 0x11/0x12 | ACCEPT / REJECT | receiver → sender | per-transfer decision |
| 0x13 | CHUNK | sender → receiver | file bytes at an offset |
| 0x14/0x15 | ITEM_DONE / ITEM_RESULT | both | per-item completion, sha256, status (done/skipped/failed) |
| 0x16 | TRANSFER_DONE | sender → receiver | no more chunks |
| 0x17 | CANCEL | both | stop a transfer |
| 0x1A/0x1B | GALLERY_LIST / GALLERY_PAGE | peer → peer | paged gallery with search |
| 0x1C–0x1E | THUMB_REQ / THUMB / THUMB_FAIL | peer → peer | thumbnail bytes for one media id |
| 0x20/0x21 | CLIP_PUSH / CLIP_ACK | both | clipboard text, sensitive text filtered before send |
| 0x24 | SCREEN_NOTIFY | screenshot device → peer | a screenshot exists (id, name, size, mtime) |
| 0x40/0x41 | MOVE_CATS_REQ / MOVE_CATS | peer → peer | categories with count and bytes |
| 0x42/0x43 | MOVE_ITEMS_REQ / MOVE_ITEMS | peer → peer | paged items for a category |
| 0x44–0x46 | PULL_REQ / PULL_FAIL / PULL_OK | peer → peer | "send me these ids"; the holder answers and starts a normal OFFER |
| 0x60/0x61 | ACCOUNTS_REQ / ACCOUNTS | peer → peer | Google account names, empty unless sharing is on |

New capabilities get new message types; unknown types are ignored by receivers. That is the extension point.

## Transfers

- The sender streams each item with `CHUNK` frames, recording the byte offset. The receiver writes into
  `.swavo-partial/<transferId>/<index>_<size>.part` inside the destination folder.
- Duplicate check: if the destination already holds a file with the same size, mtime (±2 s) and SHA-256
  (from the manifest), the item is `skipped` — not copied again. If the name exists with different content,
  the receiver writes `name (2).ext` instead.
- After the last byte the receiver hashes the finished file and compares it to the sha256 in ITEM_DONE.
  Mismatch → item failed, partial removed.
- Partial files survive a crash or a killed sender. On reconnect the sender's record is `paused`; resuming
  (automatic on reconnect or via retry) continues from the byte count already on disk. Finished files are
  cleaned of partials. File mtimes are restored on completion; originals on the sender are never touched.
- Incoming transfers are accepted automatically if the receiver's `autoAcceptFiles` is on, if the transfer
  is a result of the receiver's own `PULL_REQ`, or if it is a screenshot and `screenshotAutoAccept` is on.
  Otherwise the user gets an accept/reject prompt (and the sender is told).
- Screenshots go to `screenshotDir` (default `<destination>/Screenshots`), MOVE items to category folders
  (`Photos/…`, `Videos/…`, `Documents/…`, `Downloads/…`, `Audio recordings/…`, `Music/…`, `Contacts/…`),
  gallery pulls to `Gallery/…`.

## State on disk

JSON files in the state directory: `identity.json`, `settings.json`, `peers.json`, `transfers.json`,
`clipboard.json`, `manifest.json`. Same names and fields on Android, Windows, macOS and iOS so a state
folder can be inspected with the same expectations. Default locations: `filesDir/state` (Android),
`%LOCALAPPDATA%\SWAVO\state` (Windows), `~/Library/Application Support/SWAVO` (macOS),
`Documents/SWAVO` (iOS, visible in Files).

## Path safety

Peer-supplied relative paths are normalised: `\` → `/`, `.`/`..` and drive letters rejected, illegal
characters replaced, Windows reserved names prefixed, segments capped at 180 chars, path components
resolved under the destination and a unique target chosen on conflict.
