// Leagues run on calendar weeks (Mon 00:00) and months (1st 00:00), the same
// windows the server uses for the weekly / monthly leaderboards.
export type LeagueInfo = {
  key: string; name: string; e: string; live: boolean; at: number; window: 'weekly' | 'monthly';
};

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July',
  'August', 'September', 'October', 'November', 'December'];

function nextMonday(d: Date) {
  const x = new Date(d.getFullYear(), d.getMonth(), d.getDate());
  const dow = (x.getDay() + 6) % 7; // Mon = 0
  x.setDate(x.getDate() + (7 - dow));
  return x;
}

export function upcomingLeagues(now = new Date()): LeagueInfo[] {
  const nm = nextMonday(now);
  const monthEnd = new Date(now.getFullYear(), now.getMonth() + 1, 1);
  const next = monthEnd.getMonth();
  return [
    { key: 'w-now', name: 'Weekly League', e: '🏆', live: true, at: nm.getTime(), window: 'weekly' },
    { key: 'm-now', name: `${MONTHS[now.getMonth()]} Cup`, e: '🥇', live: true, at: monthEnd.getTime(), window: 'monthly' },
    { key: 'w-next', name: 'Next Weekly League', e: '🏆', live: false, at: nm.getTime(), window: 'weekly' },
    { key: 'm-next', name: `${MONTHS[next]} Cup`, e: '🥇', live: false, at: monthEnd.getTime(), window: 'monthly' },
  ];
}

export function untilText(ms: number) {
  const d = Math.max(0, ms - Date.now());
  const days = Math.floor(d / 86400000);
  const hrs = Math.floor((d % 86400000) / 3600000);
  if (days > 0) return `${days}d ${hrs}h`;
  const mins = Math.floor((d % 3600000) / 60000);
  return `${hrs}h ${mins}m`;
}
