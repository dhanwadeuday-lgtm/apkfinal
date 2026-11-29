// SNICK playing-card visuals (cover + reveal face).
// Day: white paper, Deep Wine-Black ink. Night: Deep Wine-Black paper,
// Blush ink, glowing Warm Peach border (reference "Option 3" + Snicks mock).
import React from 'react';
import { View, Text } from 'react-native';
import { brand, tint, font, theme } from './theme';
import { prettyCategory, timeOf, countdown } from './snicks';
import { Emoji, emojiFor } from './fun';

export const ink = {
  get main() { return theme.cardInk; },
  get soft() { return theme.cardInkSoft; },
  get wine() { return theme.mode === 'light' ? brand.wine : brand.peach; },
  get line() { return theme.mode === 'light' ? tint.wineA(0.16) : tint.peachA(0.32); },
  peach: brand.peach,
  get paper() { return theme.cardFace; },
};

export { emojiFor };
// kept for older imports (icon names no longer used on cards)
export const iconFor = (c?: string | null, v?: string | null) => emojiFor(c, v);

/** Small rotated-square ornament. */
export const Diamond = ({ size = 7, color = brand.peach, style }: any) => (
  <View style={[{ width: size, height: size, backgroundColor: color, transform: [{ rotate: '45deg' }] }, style]} />
);

/** Paper + inner border + restrained corner ornaments. */
export function CardPaper({ children, w, h, style, compact }: any) {
  const dark = theme.mode === 'dark';
  const inset = compact ? 5 : 10;
  return (
    <View
      style={[
        {
          width: w, height: h, borderRadius: compact ? 12 : 26, backgroundColor: ink.paper,
          borderWidth: dark ? 1.5 : 1, borderColor: theme.cardBorder,
          shadowColor: dark ? brand.peach : brand.wineBlack,
          shadowOpacity: dark ? 0.45 : 0.16, shadowRadius: compact ? 8 : 22,
          shadowOffset: { width: 0, height: dark ? 0 : 10 }, elevation: compact ? 4 : 12,
        },
        style,
      ]}
    >
      <View pointerEvents="none" style={{
        position: 'absolute', top: inset, left: inset, right: inset, bottom: inset,
        borderRadius: compact ? 8 : 18, borderWidth: 1, borderColor: ink.line,
      }} />
      {!compact && (
        <>
          <Emoji e="🤍" size={13} style={{ position: 'absolute', top: 20, left: 22, opacity: dark ? 0.9 : 0.75 }} />
          <View pointerEvents="none" style={{
            position: 'absolute', top: 18, right: 20, width: 20, height: 20,
            borderTopWidth: 1.2, borderRightWidth: 1.2, borderColor: ink.wine,
            borderTopRightRadius: 20, opacity: 0.5,
          }} />
          <View pointerEvents="none" style={{
            position: 'absolute', bottom: 18, left: 20, width: 20, height: 20,
            borderBottomWidth: 1.2, borderLeftWidth: 1.2, borderColor: ink.wine,
            borderBottomLeftRadius: 20, opacity: 0.5,
          }} />
          <Diamond style={{ position: 'absolute', bottom: 22, right: 22 }} />
        </>
      )}
      <View style={{ flex: 1, padding: compact ? 8 : 28, alignItems: 'center', justifyContent: 'center' }}>
        {children}
      </View>
    </View>
  );
}

/** Glow medallion holding an emoji. */
export function Medallion({ size = 112, e = '✨', tone = 'glow' }: any) {
  const lit = tone === 'glow';
  return (
    <View style={{ width: size * 1.5, height: size * 1.5, alignItems: 'center', justifyContent: 'center' }}>
      {lit && (
        <>
          <View style={{ position: 'absolute', width: size * 1.5, height: size * 1.5, borderRadius: size,
            backgroundColor: tint.peachA(theme.mode === 'dark' ? 0.1 : 0.16) }} />
          <View style={{ position: 'absolute', width: size * 1.22, height: size * 1.22, borderRadius: size,
            backgroundColor: tint.peachA(theme.mode === 'dark' ? 0.18 : 0.28) }} />
        </>
      )}
      <View style={{
        width: size, height: size, borderRadius: size / 2,
        backgroundColor: lit ? tint.peachA(theme.mode === 'dark' ? 0.32 : 0.55) : tint.peachA(0.18),
        alignItems: 'center', justifyContent: 'center',
      }}>
        <Emoji e={e} size={Math.round(size * 0.5)} />
      </View>
    </View>
  );
}

const Divider = () => (
  <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8, marginTop: 12 }}>
    <View style={{ width: 28, height: 1, backgroundColor: ink.line }} />
    <Diamond size={6} color={ink.wine} />
    <View style={{ width: 28, height: 1, backgroundColor: ink.line }} />
  </View>
);

/** Face-down cover: "Tap to reveal your Snick". */
export function CardCover({ s, w, h, now }: any) {
  const locked = s?.state === 'LOCKED';
  const missed = s && ['EXPIRED', 'FAILED'].includes(s.state);
  const sub = !s ? ''
    : s.locked ? 'Baaki SNICKS poore karo 🔐'
    : locked ? `Opens at ${timeOf(s.windowStart)} ⏰`
    : missed ? 'Ye window nikal gayi 🌙'
    : s.state === 'ACTIVE' ? `Open now · ${countdown(s.windowEnd - now)} left ⏳`
    : '';
  return (
    <CardPaper w={w} h={h}>
      <Medallion size={Math.round(w * 0.3)}
        e={s?.isMystery ? '🎁' : locked ? '🔒' : missed ? '🌙' : '✨'}
        tone={locked || missed ? 'muted' : 'glow'} />
      <Text style={{ fontFamily: font.serif, fontSize: 25, lineHeight: 32, color: ink.main,
        textAlign: 'center', marginTop: 8 }}>
        {s?.isMystery ? 'Mystery\nSNICK' : 'Tap to reveal\nyour Snick'}
      </Text>
      <Divider />
      {!!sub && (
        <Text style={{ fontFamily: font.medium, fontSize: 12.5, color: ink.soft, marginTop: 10 }}>
          {sub}
        </Text>
      )}
    </CardPaper>
  );
}

/** Revealed face: big emoji, serif title, instruction, category + XP chips. */
export function CardFace({ s, w, h, now, index, total }: any) {
  const active = s.state === 'ACTIVE' || s.state === 'IN_PROGRESS';
  const done = s.state === 'VERIFIED';
  const missed = ['EXPIRED', 'FAILED'].includes(s.state);
  const status =
    done ? 'Done together ✅'
    : s.state === 'SUBMITTED' ? 'Waiting for confirm ⏳'
    : s.state === 'IN_PROGRESS' ? `In progress · ${countdown(s.windowEnd - now)}`
    : s.state === 'ACTIVE' ? `${countdown(s.windowEnd - now)} left`
    : missed ? 'Missed 🌙' : '';
  const dark = theme.mode === 'dark';
  return (
    <CardPaper w={w} h={h}>
      <Text style={{ position: 'absolute', top: 22, right: 26, fontFamily: font.serif, fontSize: 15,
        color: ink.wine }}>
        {index + 1}/{total}
      </Text>
      <Emoji e={missed ? '🌙' : done ? '💞' : emojiFor(s.category, s.verification)} size={Math.round(w * 0.2)} />
      <Text numberOfLines={2} style={{ fontFamily: font.serif, fontSize: 24, lineHeight: 31,
        color: ink.main, textAlign: 'center', marginTop: 10 }}>
        {s.title}
      </Text>
      <Text numberOfLines={4} style={{ fontFamily: font.regular, fontSize: 14.5, lineHeight: 21,
        color: ink.soft, textAlign: 'center', marginTop: 6 }}>
        {missed ? 'Koi baat nahi — chalo, agla Snick pakadte hain.' : s.prompt}
      </Text>
      {!!status && (
        <Text style={{ fontFamily: font.medium, fontSize: 12, color: active ? ink.wine : ink.soft, marginTop: 10 }}>
          {status}
        </Text>
      )}
      <View style={{ position: 'absolute', bottom: 22, left: 24, right: 24,
        flexDirection: 'row', alignItems: 'center' }}>
        <Text style={{ fontFamily: font.medium, fontSize: 12.5, color: ink.main, flex: 1 }} numberOfLines={1}>
          {s.isMystery ? '🎁 Mystery' : `${emojiFor(s.category)} ${prettyCategory(s.category)}`}
        </Text>
        <View style={{ paddingHorizontal: 12, paddingVertical: 5, borderRadius: 999,
          backgroundColor: done ? (dark ? brand.peach : brand.wine) : tint.peachA(dark ? 0.22 : 0.45),
          borderWidth: dark && !done ? 1 : 0, borderColor: tint.peachA(0.6) }}>
          <Text style={{ fontFamily: font.serif, fontSize: 13,
            color: done ? (dark ? brand.wineBlack : brand.blush) : (dark ? brand.peach : brand.wine) }}>
            {done ? `${s.xp} XP ✓` : `+${s.xp} XP`}
          </Text>
        </View>
      </View>
    </CardPaper>
  );
}
