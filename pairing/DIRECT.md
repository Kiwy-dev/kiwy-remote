# Kiwy Direct v1 · interoperable specification

A creates invitation, will optionally share a screen later. B replies, can view it. Both send files. No HTTPS signaling. Each uses fresh WebRTC Unified Plan peer, STUN optional (default stun:stun.cloudflare.com:3478, disclose IP to Cloudflare, show opt-out to omit STUN discovery). No TURN. A creates one ordered reliable in-band DataChannel label **kiwy-direct-v1**. No media tracks on this peer. B accepts exactly one channel with that label. Gather ICE before exporting each SDP (non-trickle). If a slow interface holds up gathering, a single snapshot can be used with a usable UDP server-reflexive candidate after 500 ms, or a local UDP candidate after 5 seconds. Normal completion can finish earlier. This fallback is limited to direct sessions. Late candidates are not sent.

* Invitation string exactly `K1O.<expires>.<payload>`
* Reply exactly `K1A.<expires>.<sha256hex-of-whole-invitation>.<payload>` with SAME expires.
* expires = UNIX seconds (10 decimal digits, now + 300, require now < expires <= now + 360 on import). Payload = base64url unpadded of **raw DEFLATE** compressed UTF8 SDP (Java nowrap=true, Swift Compression COMPRESSION_ZLIB raw, JS deflate-raw). Max code 24576 ASCII bytes, max inflated SDP 32768 bytes. Trim surrounding whitespace. QR contains full code directly, correction L; if too large allow copy/paste. Do not log/persist codes. Check v=0, no NUL, only one m=application <port> UDP/DTLS/SCTP webrtc-datachannel, at least one a=candidate:, SHA-256 fingerprint, no relay. Keep one answer per live invitation; invalidate on cancel/timeout. Don't follow URLs.
* Compare **first 20 HEX characters** (uppercase, grouped by 4 for display) of SHA256(UTF8(invitation + "\n" + reply)) over independent trusted channel. All other SHA256 hex fields are full 64 **lowercase**. After open each manually confirms and sends JSON {"t":"ok"}; require both before any actions, including file metadata and screen. Cancel on mismatch. Verify before invitation expiry. Established sessions have no lifetime limit. A disconnect/close cancels all, releases controls/media/files. All messages are **text** JSON, UTF8 max 65536 bytes. No binary.
* Legacy file transport (see [v2](QUICK.md) for streaming up to 300 GB): max 25 MiB = 26214400 bytes, nonempty, one in each direction (may decline busy). Sender explicitly chooses file. Send {"t":"file","id":"<32 random lowercase hex>","name":"invoice.pdf","size":123,"sha":"<sha256hex>"}; recipient explicitly accepts destination (native save dialog, reject unsafe leaf, no automatic overwrite/open) and sends {"t":"accept","id":"..."} or {"t":"cancel","id":"..."}. After accept, sender sends ordered {"t":"chunk","id":"...","n":0,"data":"<standard padded base64>"} starting at 0, raw **12288** bytes per chunk except final. Use flow control: up to **16 chunks in flight**. Receiver acknowledges **each** with {"t":"ack","id":"...","n":0} (index received). No end message. On exact byte count and SHA256 match, save then send {"t":"saved","id":"..."}; sender reports success only on saved. On error/decline/withdraw send {"t":"cancel","id":"..."} either way and discard. No writes of unverified bytes to final destination. File content automatically encrypted/decrypted by SCTP/DTLS, no custom encryption or shared keys.
* Screen A only after both approved. Separate existing peer using same local STUN preference. A explicitly chooses to share view-only or with existing per-session control consent. Send {"t":"offer","sdp":"...","control":true,"platform":"macos"} (optional platform is macos, windows or android) over direct channel (control false for view only); B uses existing answer flow and sends {"t":"answer","sdp":"..."}. Control channel stays kiwy-input-v1 with host's grant/revoke, never direct commands on first peer. End direct session on media failure/close if necessary, always close media if direct lost. A must not export media until verification. No need for new remote permissions.

Windows optionally offers a locally selected private IPv4 in place of an outgoing mDNS host candidate when the other peer cannot resolve .local names. This requires a separate per-attempt opt-in before generating the codes. It applies only to a single private address on an eligible local interface and an unambiguous mDNS UDP host name. Remote messages cannot select the address. The network hint is included in the exchanged codes before their comparison.

## Trust boundary

The transport is [WebRTC data channels](https://www.rfc-editor.org/rfc/rfc8831.html), using DTLS between endpoints. The two manual messages replace the signaling service. Consent and an independent comparison of the complete displayed value authenticate the agreed transcript. A private channel or in-person exchange is essential. The codes are **not** encrypted and expose candidate IP addresses. The comparison is never used as a key. A SHA-256 receipt checks file integrity, not authorship or file safety. Storage at rest follows the selected destination. See [SECURITY.md](../SECURITY.md).

No TURN is configured in this mode, there is no automatic fallback to hosted pairing, and no attempt to change routers. An ICE candidate does not guarantee a working path. Firewalls, network isolation or difficult NAT topologies can prevent setup. Changing network mid-session requires a new handshake.

## Reproduce the interoperability checks

From the repository root with .NET 10, Node.js 22+, Playwright Chromium and the macOS WebRTC dependency installed, run the following commands. Set `CHROMIUM_PATH` or `PLAYWRIGHT_PATH` if installed outside the usual search paths.

```sh
tmp="$(mktemp -d)"
bash macos/Tests/build-direct-fixture.sh "$tmp/peer"
dotnet build tests/direct/dotnet -c Release
KIWY_DIRECT_FIXTURE="$tmp/peer" node tests/direct/interop.cjs
node windows/Checks/direct.cjs
node tests/direct/browser.cjs
```

The macOS fixture uses only generated frames, test files and an in-memory control sink. The tests use the Windows engine in Chromium and its .NET transfer state machine, without the Windows desktop or WPF dialogs. Test fixtures do not belong in a release package.

To check external STUN discovery explicitly, run `node tests/direct/browser.cjs --stun`. Only this opt-in flag contacts Cloudflare. The test prints no candidate IPs or codes. Discovery does not validate a connection across two independent networks.
