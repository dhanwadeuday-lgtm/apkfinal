// SNICK playing card. v2.5: full-display rectangular card (reference
// "ui ux example 1"): face-down cover -> tap flips it (3D) to reveal the
// title, description, cue and identity line. Mystery = "?" with a shimmer,
// a timed SNICK before its window shows only a teaser.
import React, { useEffect } from 'react';
import { View, Text } from 'react-native';
import Animated, {
  useSharedValue, useAnimatedStyle, withTiming, withSequence, withSpring, withRepeat, interpolate, Easing,
  cancelAnimation,
} from 'react-native-reanimated';
import { Gesture, GestureDetector } from 'react-native-gesture-handler';
import { runOnJS } from 'react-native-reanimated';
import { brand, tint, theme, font, softShadow } from './theme';
import { snickEmoji, pillarOf } from './pillars';
import { countdown, timeOf } from './snicks';
import { Emoji, useReduceMotion } from './fun';

const dark = () => theme.mode === 'dark';

function Paper({ w, h, children, glow, big }: any) {
  return (
    <View style={{
      width: w, height: h, borderRadius: big ? 32 : 22, backgroundColor: theme.cardFace, overflow: 'hidden',
      borderWidth: dark() ? 1.5 : 1, borderColor: glow ? brand.peach : theme.cardBorder,
      ...softShadow(2),
    }}>
      {/* soft decorative circles like the reference hero card */}
      <View pointerEvents="none" style={{ position: 'absolute', width: w * 0.55, height: w * 0.55, borderRadius: w,
        top: -w * 0.18, left: -w * 0.16, backgroundColor: dark() ? tint.peachA(0.05) : tint.wineA(0.035) }} />
      <View pointerEvents="none" style={{ position: 'absolute', width: w * 0.5, height: w * 0.5, borderRadius: w,
        bottom: -w * 0.16, right: -w * 0.14, backgroundColor: dark() ? tint.peachA(0.05) : tint.wineA(0.035) }} />
      <View style={{ flex: 1, padding: big ? 26 : 14, alignItems: 'center', justifyContent: 'center' }}>{children}</View>
    </View>
  );
}

function Shimmer({ w, h }: any) {
  const reduce = useReduceMotion();
  const v = useSharedValue(0);
  useEffect(() => {
    if (reduce) return;
    v.value = withRepeat(withTiming(1, { duration: 1800, easing: Easing.inOut(Easing.quad) }), -1);
    return () => cancelAnimation(v);
  }, [reduce]);
  const st = useAnimatedStyle(() => ({
    transform: [{ translateX: interpolate(v.value, [0, 1], [-w, w]) }, { rotate: '18deg' }] as any,
  }));
  if (reduce) return null;
  return (
    <Animated.View pointerEvents="none" style={[{ position: 'absolute', top: -h * 0.2, height: h * 1.4, width: w * 0.22,
      backgroundColor: dark() ? 'rgba(232,185,156,0.10)' : 'rgba(255,255,255,0.55)' }, st]} />
  );
}

function statusOf(s: any, now: number) {
  if (s.state === 'VERIFIED') return '✅ Done together';
  if (s.state === 'SUBMITTED') return s.awaitingMe ? '💌 Confirm it' : '⏳ Waiting for partner';
  if (s.state === 'IN_PROGRESS') return `🔥 In progress · ${countdown(s.windowEnd - now)}`;
  if (s.state === 'ACTIVE') return s.period && s.period !== 'DAY' ? '✨ Open now' : `✨ Open · ${countdown(s.windowEnd - now)} left`;
  if (s.state === 'LOCKED') return s.locked ? '🔒 Unlocks after 3/3' : `⏰ Opens ${timeOf(s.windowStart)}`;
  return '🌙 Missed';
}

export function SnickFlipCard({ s, w, h, revealed, now, onReveal, onOpen, onLocked, big }: any) {
  const flip = useSharedValue(revealed ? 1 : 0);
  const shake = useSharedValue(0);
  const lift = useSharedValue(0);
  useEffect(() => { flip.value = withTiming(revealed ? 1 : 0, { duration: revealed ? 560 : 0, easing: Easing.inOut(Easing.cubic) }); }, [revealed]);

  const locked = s.state === 'LOCKED';
  const missed = ['EXPIRED', 'FAILED'].includes(s.state);
  const e = missed ? '🌙' : snickEmoji(s);
  const pil = pillarOf(s.category, s.pillar);

  const tap = () => {
    if (revealed) return onOpen?.();
    if (locked) {
      shake.value = withSequence(withTiming(1, { duration: 50 }), withTiming(-1, { duration: 50 }),
        withTiming(1, { duration: 50 }), withTiming(0, { duration: 50 }));
      return onLocked?.();
    }
    lift.value = withSequence(withTiming(1, { duration: 200 }), withSpring(0, { damping: 12 }));
    onReveal?.();
  };
  const g = Gesture.Tap().maxDuration(450).onEnd(() => runOnJS(tap)());

  const outer = useAnimatedStyle(() => ({
    transform: [{ translateX: shake.value * 6 }, { translateY: -lift.value * 8 }, { scale: 1 + lift.value * 0.03 }] as any,
  }));
  const cover = useAnimatedStyle(() => ({
    opacity: flip.value < 0.5 ? 1 : 0,
    transform: [{ perspective: 1200 }, { rotateY: `${interpolate(flip.value, [0, 1], [0, 180])}deg` }] as any,
  }));
  const face = useAnimatedStyle(() => ({
    opacity: flip.value >= 0.5 ? 1 : 0,
    transform: [{ perspective: 1200 }, { rotateY: `${interpolate(flip.value, [0, 1], [180, 360])}deg` }] as any,
  }));

  const ink = theme.cardInk;
  const soft = theme.cardInkSoft;
  const live = s.state === 'ACTIVE' || s.state === 'IN_PROGRESS' || s.awaitingMe;
  const accent = dark() ? brand.peach : brand.wine;
  const mysteryCover = s.isMystery && (locked || !revealed);

  const coverLine = s.isMystery
    ? (s.locked ? 'Pehle 3 SNICKS — phir ye surprise' : 'Mystery SNICK')
    : s.teaser || locked
      ? `Tumhara ${timeOf(s.windowStart)} wala SNICK\nready ho raha hai 👀`
      : missed ? 'Ye window nikal gayi' : "Let's start today's fun";

  return (
    <GestureDetector gesture={g}>
      <Animated.View style={[{ width: w, height: h }, outer]} accessible accessibilityRole="button"
        accessibilityLabel={revealed ? `${s.title}. Open` : s.isMystery ? 'Mystery SNICK' : 'SNICK card. Tap to reveal'}>
        {/* ---------- cover ---------- */}
        <Animated.View style={[{ position: 'absolute', backfaceVisibility: 'hidden' }, cover]}>
          <Paper w={w} h={h} glow={live} big={big}>
            {mysteryCover ? (
              <>
                <Shimmer w={w} h={h} />
                <Text style={{ fontFamily: font.display, fontSize: big ? 110 : 54, lineHeight: big ? 130 : 66,
                  color: accent, opacity: s.locked ? 0.55 : 1 }}>?</Text>
              </>
            ) : (
              <View style={{
                width: big ? 120 : w * 0.5, height: big ? 120 : w * 0.5, borderRadius: 999, alignItems: 'center', justifyContent: 'center',
                backgroundColor: locked || missed ? tint.peachA(0.08) : tint.peachA(dark() ? 0.14 : 0.22),
              }}>
                <Emoji e={locked && !s.isMystery ? '👀' : e} size={big ? 56 : Math.round(w * 0.24)}
                  style={{ opacity: missed ? 0.55 : 1 }} />
              </View>
            )}
            <Text style={{ fontFamily: font.serifItalic, fontSize: big ? 22 : 15, lineHeight: big ? 30 : 20,
              color: soft, textAlign: 'center', marginTop: 16, alignSelf: 'stretch', paddingHorizontal: 8 }}>
              {coverLine}{' '}
            </Text>
            {!locked && !missed && !s.isMystery && (
              <Text style={{ fontFamily: font.medium, fontSize: 12.5, color: soft, marginTop: 8, opacity: 0.8 }}>
                Tap to reveal
              </Text>
            )}
            <View style={{ position: 'absolute', bottom: big ? 24 : 14, paddingHorizontal: 12, paddingVertical: 5, borderRadius: 999,
              borderWidth: 1, borderColor: live ? accent : theme.line }}>
              <Text style={{ fontFamily: font.semibold, fontSize: 11.5, color: live ? accent : soft }}>
                {statusOf(s, now)}
              </Text>
            </View>
          </Paper>
        </Animated.View>

        {/* ---------- face ---------- */}
        <Animated.View style={[{ position: 'absolute', backfaceVisibility: 'hidden' }, face]}>
          <Paper w={w} h={h} glow={live} big={big}>
            {big && (
              <View style={{ position: 'absolute', top: 22, left: 24, right: 24, flexDirection: 'row', alignItems: 'center' }}>
                <Text style={{ fontFamily: font.semibold, fontSize: 12, color: soft, flex: 1 }}>
                  {s.isMystery ? '🎁 Mystery bonus' : pil ? `${pil.e} ${pil.name}` : ''}
                </Text>
                {s.legendary && (
                  <View style={{ paddingHorizontal: 10, paddingVertical: 3, borderRadius: 999, backgroundColor: brand.peach, marginRight: 6 }}>
                    <Text style={{ fontFamily: font.bold, fontSize: 10.5, color: brand.wineBlack }}>LEGENDARY</Text>
                  </View>
                )}
                <Text style={{ fontFamily: font.bold, fontSize: 12.5, color: accent }}>+{s.xp} XP</Text>
              </View>
            )}
            <Emoji e={e} size={big ? 46 : 26} />
            <Text numberOfLines={3} style={{ fontFamily: font.display, fontSize: big ? 28 : 15.5, lineHeight: big ? 36 : 20,
              color: ink, textAlign: 'center', marginTop: 8 }}>
              {s.title}
            </Text>
            <Text numberOfLines={big ? 5 : 3} style={{ fontFamily: font.regular, fontSize: big ? 15.5 : 11.5,
              lineHeight: big ? 23 : 16, color: soft, textAlign: 'center', marginTop: 10 }}>
              {missed ? 'Koi baat nahi — agla pakadte hain. 🤍' : s.prompt}
            </Text>
            {big && !!s.effort && !missed && (
              <Text style={{ fontFamily: font.medium, fontSize: 12, color: soft, marginTop: 12, opacity: 0.85 }}>
                ⏱ {String(s.effort).replace(/\s*\(.*\)/, '')} effort
              </Text>
            )}
            <View style={{ position: big ? 'absolute' : 'relative', bottom: big ? 24 : undefined,
              marginTop: big ? 0 : 8, paddingHorizontal: big ? 22 : 0, paddingVertical: big ? 11 : 0, borderRadius: 999,
              backgroundColor: big && live ? theme.primary : 'transparent', flexDirection: 'row', gap: 6 }}>
              {!big && <Text style={{ fontFamily: font.semibold, fontSize: 11, color: accent }}>+{s.xp} XP</Text>}
              <Text style={{ fontFamily: font.semibold, fontSize: big ? 14.5 : 11,
                color: big && live ? theme.onPrimary : big ? accent : soft }}>
                {big ? (s.state === 'VERIFIED' ? '✅ Done together' : s.awaitingMe ? 'Confirm it ›'
                  : s.state === 'IN_PROGRESS' ? "We've done it ›" : s.state === 'ACTIVE' ? 'Start SNICK ›'
                  : s.state === 'SUBMITTED' ? '⏳ Waiting for partner' : 'Open ›') : '· Open ›'}
              </Text>
            </View>
          </Paper>
        </Animated.View>
      </Animated.View>
    </GestureDetector>
  );
}
