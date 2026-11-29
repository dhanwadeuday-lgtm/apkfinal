// The 4 relationship pillars. Every SNICK card shows only its pillar emoji —
// never the raw category text. The server sends `pillar` (v2.5+); older rows
// fall back to the category -> pillar map below (same as SNICKS sheet).
export type Pillar = { key: string; name: string; e: string };

export const PILLARS: Pillar[] = [
  { key: 'communication', name: 'Communication', e: '💬' },
  { key: 'emotional', name: 'Emotional Connection', e: '💞' },
  { key: 'efforts', name: 'Efforts', e: '🌱' },
  { key: 'trust', name: 'Trust', e: '🤝' },
];

const BY_CATEGORY: Record<string, string> = {
  // SNICKS_UPDATED_V.2 categories
  'communication': 'communication',
  'gratitude & appreciation': 'emotional',
  'playful & fun': 'emotional',
  'wellness together': 'efforts',
  'creative expression': 'efforts',
  'digital mindfulness': 'trust',
  'trust & vulnerability': 'trust',
  // older catalog
  understanding: 'communication',
  romantic: 'emotional',
  memory: 'emotional',
  fun: 'emotional',
  teamwork: 'efforts',
  challenge: 'trust',
};

export const pillarByKey = (k?: string | null) => PILLARS.find((p) => p.key === k) || null;

export function pillarOf(category?: string | null, pillar?: string | null): Pillar | null {
  if (pillar) return pillarByKey(pillar.toLowerCase());
  if (!category) return null;
  const k = BY_CATEGORY[category.toLowerCase()] || 'emotional';
  return pillarByKey(k);
}

/** Emoji for a SNICK card: pillar emoji, 🎁 for a hidden mystery. */
export function snickEmoji(s: any): string {
  if (!s) return '✨';
  if (s.isMystery && (s.state === 'LOCKED' || !s.category)) return '🎁';
  return pillarOf(s.category, s.pillar)?.e || '✨';
}

// Category progress (Invisible Scoreboard 3.2): gameplay counts, not a measure
// of the relationship.
export const PILLAR_STEPS = [5, 15, 30, 60, 100, 200, 400, 800];
export function pillarStep(done: number) {
  let i = 0;
  while (i < PILLAR_STEPS.length && done >= PILLAR_STEPS[i]) i++;
  const next = PILLAR_STEPS[i] ?? null;
  const prev = i === 0 ? 0 : PILLAR_STEPS[i - 1];
  return { tier: i, next, pct: next ? (done - prev) / (next - prev) : 1 };
}

// Life-stage packs from the SNICKS sheet.
export const LIFE_STAGES = [
  { key: 'LD', label: 'Long distance', e: '🌍' },
  { key: 'LT', label: 'Living together / College', e: '🏠' },
  { key: 'NJ', label: 'New job / Early career', e: '💼' },
];
