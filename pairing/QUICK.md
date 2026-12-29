# Kiwy Quick v2 · trusted rendezvous and streaming extensions

## Device code

A is the recipient/possible screen sharer. B initiates and can view. Both open **Por código**. One number only, no VPN. Keep manual Directo (two messages) separately. User intentionally opens/enables the device-code UI. No background unattended access. Trust the configured HTTPS origin for routing and identities, do not allow redirects or custom CAs. A user-configured trusted HTTPS origin is required. Each app generates a private CSPRNG 32-byte device secret (64 lowercase hex) once per origin and stores it in protected local storage. Never log, display, embed in URLs, history, thumbnails or transfer it to peers. Changing server must not reuse this credential.

Use WSS at `/v2/live` (no query, no token headers). Text JSON max 32768 bytes. Send only:
- immediately `{"t":"hello","key":"<64 lowercase hex>","name":"Equipo de trabajo","platform":"macos"}` (platform macos/windows/android, name 1–48 UTF-16 units trimmed, no controls/format). Server replies `{"t":"hello","id":"012345678901","tag":"<64 lowercase hex>"}`. Derivation for tests: lowercase hex of SHA256(UTF8("kiwy-quick-v2:"+key)) is tag, unsigned integer of its first 12 HEX digits modulo 10^12 padded to 12 DECIMAL digits is id. Preserve leading zeroes. Show as 1234 5678 9012. Never identify a peer just by name. Server tag from a call is a stable identity scoped to that service, check saved tag on reconnect and reject changes until explicitly forgotten.
- B sends `{"t":"call","id":"<12digits>"}`. B gets `{"t":"calling","rid":"<32 lowercase hex>","peer":{"id":"...","name":"...","platform":"...","tag":"..."}}`. A gets same shape with t=ring, B as peer. Only one pending call. A must see name (self-declared), number, Accept/Reject. No screen, file or control access implied. No local or remote SDP sent before acceptance. A sends `{"t":"accept","rid":"..."}` or `{"t":"reject","rid":"..."}`. Both get `{"t":"accepted","rid":"..."}` on accept.
- After accepted A creates fresh K1O using existing Directo (internet STUN) and sends `{"t":"offer","rid":"...","code":"K1O..."}`. B receives same, validates and returns `{"t":"answer","rid":"...","code":"K1A..."}`, A applies it. No additional manual copy/comparison for these specific accepted calls. Auto-confirm DirectLink only after WebRTC opens on this approved exchange. Manual mode still requires independent verification. On local DTLS open mark signaling complete locally, send `{"t":"done","rid":"..."}` best effort. No need to wait for a server response. Once authenticated data link is open WSS can close, do not close the approved peer because of WSS loss then. If one side finishes before the other the server waits for both. Accepting screen/control or a file still requires local consent. Upon direct session end, allow returning to code lobby.
- Either side cancels with `{"t":"cancel","rid":"..."}` or closes WSS. Server `{"t":"end","rid":"...","reason":"rejected|cancelled|timeout|offline|complete"}` (actual reason one string). Ignore a late end after DTLS is open. On server error `{"t":"error","reason":"offline|busy|invalid|limit|duplicate|expired|unavailable"}`, surface Spanish error and permit retry. Missing/inactive numbers use offline. Ring limit 60s, accepted negotiation up to 120s. Do not require app heartbeats. Optional ping -> pong. WSS lobby only while visibly listening. Unknown rid or unsolicited offers must not be applied.
- Persist history only after successful verified data session. Store peer name, number, tag, platform, time, opt-in saved device and alias. Allow renaming, forgetting, clearing, dialing saved number (always needs accept). Service scope matters. Never save clipboard, file contents, SDP, PINs or access grants. Allow an explicit local "Guardar miniatura" for a saved device while viewing its authorized video track, never the local screen or without user action. Clear thumbnail on forget. Manual peers without service may stay anonymous, never redial them as short numbers.

## Direct data channel

- Keep v1 codes, DTLS, data channel label, lower-case SHA-256 hex and id convention. Add integer `v:2` to the existing `{"t":"ok","v":2}`. If other OK omits v, advertise and use ONLY existing v1 file policy (25 MiB, 12288-byte chunks, sha upfront). If BOTH support v2, use the following protocol for **all** files (including small). File and media mutually exclusive during an extended transfer. Cap size 300000000000 bytes (decimal 300 GB). 64-bit offsets. One active transfer at a time is fine.
- Sender chooses a nonempty regular file; send `{"t":"file","v":2,"id":"<32 lowercase hex>","name":"sample.bin","size":300000000000}`, no sha. Recipient checks limits, safe leaf and free space if known, asks explicit permission, chooses destination, no overwrite. Accept/cancel as v1. Stream only after accept. NO whole-file allocation or copy. V2 uses ordered `{"t":"chunk","id":"...","n":0,"data":"<padded standard base64>"}` raw 36864 bytes except last. Sender up to 16 outstanding chunks. ACK **each** index in order, like v1. After final ACK sender sends `{"t":"digest","id":"...","sha":"<64 lowercase hex>"}`. Both compute SHA256 incrementally. On exact byte count, digest match and successful close/commit publish to new destination and return `{"t":"saved","id":"..."}`. Success only after saved. Cancel on mismatch, disk I/O error, disconnect, timeout or withdrawal; discard partials. Avoid extra copy on Android SAF (verify fresh empty URI, delete unverified output if failure). Detect source size changes/truncation. Keep frames below 65536 bytes including escaping (avoid slash escaping where possible); total window below 1 MiB. No unbounded queues.
- There is no time limit for verified sessions. Pending invitations and negotiations expire. A stalled transfer can be cancelled after 120 seconds without progress without disconnecting a healthy session. Show progress and allow cancellation. A disconnected transfer must start over. If both endpoints support v2, reject v1 downgrades. Closing the session releases permissions, media, pressed inputs and partial files. Remembering an identity grants no access by itself.

## Run the coordinator locally

The pilot in `quick/` uses one Cloudflare Durable Object with SQLite compatibility and hibernating WebSockets. It keeps public routing information, hash of the client IP and pending call state in transient socket attachments. There is no persistent device directory or message archive. The worker processes private device credentials in memory during login. The coordinator is trusted with identities and signaling data, including candidate addresses and fingerprints. A compromised coordinator can impersonate either peer. Use the manually verified Directo mode for independent authentication.

The pilot accepts up to 256 concurrent sockets, 12 per public IP, 8 dial attempts per socket and 12 rings per destination per minute. The extra rate window for socket creation is best effort and resets on hibernation. Before wider distribution, review abuse protections and the [free quota](https://developers.cloudflare.com/durable-objects/platform/pricing/). Exhausting quotas may prevent new calls. It does not terminate an already established direct connection. No relay or domain registration is included. The production service must use a DNS name and a publicly trusted certificate. Configure its HTTPS origin in each client. Do not install a development certificate on a device.

Run `node --test tests/quick.test.mjs` for the routing checks. To test locally on macOS, use Wrangler 4 and a disposable TLS certificate on loopback. From the repository root:

```sh
testdir="$(mktemp -d)"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=localhost' \
  -addext 'subjectAltName=DNS:localhost,IP:127.0.0.1' -addext 'extendedKeyUsage=serverAuth' \
  -keyout "$testdir/key.pem" -out "$testdir/cert.pem"
bash macos/Tests/build-direct-fixture.sh "$testdir/peer"
wrangler dev --local --config pairing/quick/wrangler.jsonc --ip 127.0.0.1 --port 18765 \
  --local-protocol https --https-key-path "$testdir/key.pem" --https-cert-path "$testdir/cert.pem" &
worker=$!
trap 'kill "$worker" 2>/dev/null || true' EXIT
curl --fail --retry 8 --retry-connrefused --cacert "$testdir/cert.pem" https://localhost:18765/healthz
KIWY_TEST_CERT="$testdir/cert.pem" KIWY_DIRECT_FIXTURE="$testdir/peer" node tests/direct/quick.cjs
kill "$worker"
trap - EXIT
rm -f "$testdir/key.pem" "$testdir/cert.pem" "$testdir/peer"
rmdir "$testdir"
```

The native check uses two temporary identities and synthetic video. It exercises rejection and approval, bidirectional streaming, revocation, a complete hangup, and redial without a supplied number. Only the test executable accepts the pinned local certificate. No account login or deployment is required.
