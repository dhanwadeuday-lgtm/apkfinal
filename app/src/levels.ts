// Couple level tags (by total XP). Boundaries match the server's xp_level_for.
// After Celestial Resonance the game never ends: a new sub-tier (II, III, …)
// every 250 XP (Engagement strategy 2.1 "Infinite Sub-Tiers").
export type Level = { name: string; e: string; at: number };

export const LEVELS: Level[] = [
  { name: 'Honeymoon Glade', e: '🌿', at: 0 },
  { name: 'Synchronous Orbit', e: '🪐', at: 900 },
  { name: 'Vulnerability Dungeon', e: '🗝️', at: 2000 },
  { name: 'Celestial Resonance', e: '🌌', at: 4000 },
];
export const SUB_TIER_XP = 250;

const ROMAN: [number, string][] = [
  [1000, 'M'], [900, 'CM'], [500, 'D'], [400, 'CD'], [100, 'C'], [90, 'XC'],
  [50, 'L'], [40, 'XL'], [10, 'X'], [9, 'IX'], [5, 'V'], [4, 'IV'], [1, 'I'],
];
export function roman(n: number) {
  let r = '';
  let x = Math.max(1, Math.floor(n));
  for (const [v, s] of ROMAN) while (x >= v) { r += s; x -= v; }
  return r;
}

export function levelFor(xp: number) {
  let i = 0;
  for (let k = 0; k < LEVELS.length; k++) if (xp >= LEVELS[k].at) i = k;
  const base = LEVELS[i];
  if (i === LEVELS.length - 1) {
    const tier = Math.floor((xp - base.at) / SUB_TIER_XP) + 1;
    const from = base.at + (tier - 1) * SUB_TIER_XP;
    const nextAt = from + SUB_TIER_XP;
    const name = tier > 1 ? `${base.name} ${roman(tier)}` : base.name;
    return {
      index: i, tier, level: { ...base, name },
      next: { name: `${base.name} ${roman(tier + 1)}`, e: base.e, at: nextAt },
      pct: Math.max(0.03, Math.min(1, (xp - from) / SUB_TIER_XP)),
    };
  }
  const next = LEVELS[i + 1];
  const pct = (xp - base.at) / (next.at - base.at);
  return { index: i, tier: 0, level: base, next, pct: Math.max(0.03, Math.min(1, pct)) };
}

// Milestone Diamonds / Memory Vault (Engagement strategy 2.2)
export const DIAMONDS = [25, 50, 100, 250, 500, 1000];
