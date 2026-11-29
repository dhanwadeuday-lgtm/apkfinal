// Shared helpers for daily Snick lists.

export const pad = (n: number) => String(n).padStart(2, '0');

export function countdown(ms: number) {
  if (ms <= 0) return '00:00';
  const m = Math.floor(ms / 60000);
  return `${pad(Math.floor(m / 60))}:${pad(m % 60)}`;
}

export const timeOf = (ms: number) =>
  ms ? new Date(ms).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) : '';

export const STATE_LABEL: Record<string, string> = {
  LOCKED: 'Locked',
  ACTIVE: 'Open now',
  IN_PROGRESS: 'In progress',
  SUBMITTED: 'Waiting for confirm',
  VERIFIED: 'Done',
  EXPIRED: 'Missed',
  FAILED: 'Missed',
};

// The Snick "Today's SNICK" should point at: open one first, then one waiting
// on the partner, then the next one to open.
export function pickToday(snicks: any[]) {
  return (
    snicks.find((s) => s.state === 'IN_PROGRESS') ||
    snicks.find((s) => s.state === 'ACTIVE') ||
    snicks.find((s) => s.state === 'SUBMITTED') ||
    snicks.find((s) => s.state === 'LOCKED' && !s.locked) ||
    null
  );
}

export const prettyCategory = (c?: string | null) =>
  (c || '')
    .replace(/[_-]/g, ' ')
    .replace(/\b\w/g, (m) => m.toUpperCase());
