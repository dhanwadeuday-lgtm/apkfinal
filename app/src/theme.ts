// SNICKYLINK official brand palette — these five HEX values are the ONLY
// brand colours. Everything else in the app is one of them, or a
// transparency tint of one of them. Do not add colours or change values.
//
//   Primary   Muted Wine        #6B2B3C  CTAs (day), branding, nav highlights
//             (night mode CTAs are Warm Peach with Deep Wine-Black text — Option 3)
//   Secondary Deep Wine-Black   #3A1620  secondary components, premium depth
//   Accent    Warm Peach        #E8B99C  sparingly: highlights, XP, streaks, rewards
//   Light bg  Blush White       #FBF4F1
//   Dark bg   Ink Wine          #1E0E13
//   Night     Black #000000 page + Deep Wine-Black surfaces (user request 2026-11-26)
//
// `theme` is one shared object swapped in place when the mode changes
// (see PrefsProvider); the screen tree remounts, so screens read theme.x.

export const brand = {
  wine: '#6B2B3C',
  wineBlack: '#3A1620',
  peach: '#E8B99C',
  blush: '#FBF4F1',
  ink: '#1E0E13',
  black: '#000000',
  // kept for older imports
  wineDeep: '#3A1620',
  cream: '#FBF4F1',
};

// tint helpers (same hue, only alpha) ------------------------------------
const wineA = (a: number) => `rgba(107,43,60,${a})`;
const wineBlackA = (a: number) => `rgba(58,22,32,${a})`;
const peachA = (a: number) => `rgba(232,185,156,${a})`;
const blushA = (a: number) => `rgba(251,244,241,${a})`;
const inkA = (a: number) => `rgba(30,14,19,${a})`;
export const tint = { wineA, wineBlackA, peachA, blushA, inkA };

export type Palette = {
  mode: 'light' | 'dark';
  bg: string;
  card: string;
  cardStrong: string;
  text: string;
  muted: string;
  line: string;
  primary: string;     // primary CTA fill (Muted Wine in both modes)
  onPrimary: string;   // text on primary CTA
  accent: string;      // headings/active/links (readable on bg)
  xp: string;          // XP / streak / reward text (readable on bg)
  xpBg: string;        // XP / reward pill background (peach)
  onXpBg: string;      // text on xpBg
  good: string;        // "done" state (brand colour, never green)
  warn: string;
  soft: string;        // supportive negative states (never red)
  tabBar: string;
  rose: string;        // deck: card directly behind
  roseDeep: string;    // deck: card further back
  cardFace: string;    // snick card paper
  cardInk: string;     // text on snick card paper
  cardInkSoft: string;
  cardBorder: string;  // snick card border (peach glow in dark)
  surface: string;     // raised content cards (white in day, wine-black in night)
  glow: string;        // reveal glow (peach)
  scrim: string;       // overlay backdrop
  // legacy aliases used by older screens
  wine: string;
  wineDark: string;
  peach: string;
  blush: string;
};

export const light: Palette = {
  mode: 'light',
  bg: brand.blush,
  card: '#FFFFFF',              // neutral white surface on Blush (Option 3 day mode)
  cardStrong: peachA(0.22),
  text: brand.wineBlack,
  muted: wineBlackA(0.7),
  line: wineA(0.14),
  primary: brand.wine,
  onPrimary: brand.blush,
  accent: brand.wine,
  xp: brand.wine,              // peach text is too faint on blush → wine text on peach pill
  xpBg: brand.peach,
  onXpBg: brand.wineBlack,
  good: brand.wine,
  warn: brand.wine,
  soft: brand.wine,
  tabBar: brand.blush,
  rose: brand.peach,
  roseDeep: brand.wine,
  cardFace: '#FFFFFF',
  cardInk: brand.wineBlack,
  cardInkSoft: wineBlackA(0.7),
  cardBorder: wineA(0.12),
  surface: '#FFFFFF',
  glow: brand.peach,
  scrim: blushA(0.97),
  wine: brand.wine,
  wineDark: brand.blush,
  peach: brand.wine,
  blush: brand.blush,
};

export const dark: Palette = {
  mode: 'dark',
  bg: brand.black,
  card: brand.wineBlack,
  cardStrong: wineA(0.4),
  text: brand.blush,
  muted: blushA(0.7),
  line: peachA(0.14),
  primary: brand.peach,        // Option 3 night mode: peach CTA, dark text
  onPrimary: brand.wineBlack,
  accent: brand.peach,         // wine text is too dark on ink → peach for active text
  xp: brand.peach,
  xpBg: brand.peach,
  onXpBg: brand.wineBlack,
  good: brand.peach,
  warn: brand.peach,
  soft: brand.peach,
  tabBar: brand.black,
  rose: brand.wine,
  roseDeep: brand.wineBlack,
  cardFace: brand.wineBlack,
  cardInk: brand.blush,
  cardInkSoft: blushA(0.72),
  cardBorder: peachA(0.28),
  surface: brand.wineBlack,
  glow: brand.peach,
  scrim: 'rgba(0,0,0,0.96)',
  wine: brand.wine,
  wineDark: brand.wineBlack,
  peach: brand.peach,
  blush: brand.blush,
};

export const theme: Palette = { ...dark };

export function applyPalette(p: Palette) {
  Object.assign(theme, p);
}

// v2.5 (reference "ui ux example 1"): Playfair Display for display
// headings (serif, editorial, intimate) + Plus Jakarta Sans for everything
// you read or tap. Pairing from the ui-ux-pro-max "Classic Elegant" set.
export const font = {
  regular: 'PlusJakartaSans_400Regular',
  medium: 'PlusJakartaSans_500Medium',
  semibold: 'PlusJakartaSans_600SemiBold',
  bold: 'PlusJakartaSans_700Bold',
  extra: 'PlusJakartaSans_800ExtraBold',
  serif: 'PlayfairDisplay_600SemiBold',
  serifBold: 'PlayfairDisplay_700Bold',
  serifItalic: 'PlayfairDisplay_400Regular_Italic',
  display: 'PlayfairDisplay_700Bold',
  script: 'PlayfairDisplay_400Regular_Italic',
};

// shared radii / shadow for the soft, rounded card look
export const radius = { card: 26, row: 22, pill: 999 };
export function softShadow(level = 1) {
  return theme.mode === 'light'
    ? { shadowColor: brand.wineBlack, shadowOpacity: 0.07 * level, shadowRadius: 18,
        shadowOffset: { width: 0, height: 6 }, elevation: 3 * level }
    : { shadowColor: brand.peach, shadowOpacity: 0.06 * level, shadowRadius: 16,
        shadowOffset: { width: 0, height: 0 }, elevation: 2 * level };
}

// README §3.3 type scale
export const type = {
  display: { fontFamily: font.display, fontSize: 30, lineHeight: 38 },
  title: { fontFamily: font.semibold, fontSize: 20, lineHeight: 28 },
  body: { fontFamily: font.regular, fontSize: 14, lineHeight: 21 },
  caption: { fontFamily: font.regular, fontSize: 12, lineHeight: 17 },
  button: { fontFamily: font.semibold, fontSize: 15 },
};
