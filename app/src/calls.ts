// Couple voice / video calls via Jitsi Meet (free, encrypted in transit, no
// account needed). Each couple gets one hard-to-guess room derived from the
// couple id, so only the two partners know the link. Voice = camera off.
const ROOM_SALT = 'snickylink-call-v1';

function hash(s: string) {
  // two independent 32-bit FNV-1a passes -> 16 hex chars
  let a = 0x811c9dc5, b = 0x01000193 ^ 0x5bd1e995;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    a = Math.imul(a ^ c, 0x01000193) >>> 0;
    b = Math.imul(b ^ c, 0x5bd1e995) >>> 0;
    b ^= b >>> 13;
  }
  return a.toString(16).padStart(8, '0') + (b >>> 0).toString(16).padStart(8, '0');
}

export function callRoomUrl(coupleId: string, video: boolean) {
  const room = `SnickyLink-${hash(ROOM_SALT + coupleId)}-${hash(coupleId + ROOM_SALT)}`;
  const cfg = [
    `config.startWithVideoMuted=${video ? 'false' : 'true'}`,
    'config.prejoinPageEnabled=false',
    `config.subject=${encodeURIComponent(video ? 'SnickyLink video call' : 'SnickyLink voice call')}`,
  ].join('&');
  return `https://meet.jit.si/${room}#${cfg}`;
}
