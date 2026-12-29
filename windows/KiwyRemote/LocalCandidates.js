'use strict';
// Only the WPF owner supplies a local address, after a per-session opt-in.
// Use that address for a single, unambiguous local mDNS UDP socket when a
// phone cannot resolve .local names. Never rewrite the other peer's SDP.
function kiwyLocalDescription(sdp, localIPv4) {
  if (localIPv4 == null || localIPv4 === '') return sdp;
  if (typeof localIPv4 !== 'string') throw new TypeError('Expected a local IPv4');
  const parts = localIPv4.split('.');
  if (parts.length !== 4 || !parts.every(p => /^(?:0|[1-9][0-9]{0,2})$/.test(p) && +p < 256))
    throw new TypeError('Invalid local IPv4');
  const [a, b] = parts.map(Number);
  if (!(a === 10 || a === 172 && b >= 16 && b <= 31 || a === 192 && b === 168))
    throw new TypeError('Expected a private IPv4');
  const candidate = /^(a=candidate:\S+ 1 udp \d+ )([a-z0-9-]{1,63}\.local\.?)( [1-9]\d{0,4} typ host\b)/gim;
  const names = new Set(Array.from(sdp.matchAll(candidate), m => m[2]));
  if (names.size !== 1) return sdp;
  return sdp.replace(candidate, (_, before, name, after) => before + localIPv4 + after);
}
