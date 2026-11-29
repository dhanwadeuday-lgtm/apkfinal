// Emoji + playful motion primitives (Reanimated, UI thread).
// Every looping animation is subtle and switches off with Reduce Motion.
import React, { useEffect, useState } from 'react';
import { Text, AccessibilityInfo } from 'react-native';
import Animated, {
  useSharedValue, useAnimatedStyle, withRepeat, withSequence, withTiming, withDelay,
  withSpring, Easing, cancelAnimation,
} from 'react-native-reanimated';

// ------------------------------------------------------------------ emoji --
export const Emoji = ({ e, size = 22, style }: { e: string; size?: number; style?: any }) => (
  <Text style={[{ fontSize: size, lineHeight: size * 1.25, includeFontPadding: false }, style]}
    accessibilityElementsHidden importantForAccessibility="no">
    {e}
  </Text>
);

const CATEGORY_EMOJI: [RegExp, string][] = [
  [/commun|talk|question|listen/i, '💬'],
  [/creat|art|express|draw/i, '🎨'],
  [/play|fun|game|silly/i, '😜'],
  [/well|health|calm|mind/i, '🌿'],
  [/grat|apprec|thank/i, '🙏'],
  [/advent|explore|travel|outdoor/i, '🧭'],
  [/food|cook|eat/i, '🍜'],
  [/music|song|voice/i, '🎤'],
  [/photo|memory|picture/i, '📸'],
  [/trust|honest/i, '🤝'],
  [/romance|love|affection|hug/i, '🥰'],
];
export function emojiFor(category?: string | null, verification?: string | null) {
  for (const [re, e] of CATEGORY_EMOJI) if (category && re.test(category)) return e;
  if (verification === 'photo') return '📸';
  return '🥰';
}

export function greeting(d = new Date()) {
  const h = d.getHours();
  if (h < 5) return { text: 'Good Night', e: '🌙' };
  if (h < 12) return { text: 'Good Morning', e: '☀️' };
  if (h < 17) return { text: 'Good Afternoon', e: '🌤️' };
  if (h < 21) return { text: 'Good Evening', e: '🌆' };
  return { text: 'Good Night', e: '🌙' };
}

// ------------------------------------------------------------ reduce motion --
export function useReduceMotion() {
  const [r, setR] = useState(false);
  useEffect(() => {
    AccessibilityInfo.isReduceMotionEnabled().then(setR).catch(() => {});
    const sub = AccessibilityInfo.addEventListener?.('reduceMotionChanged', setR);
    return () => sub?.remove?.();
  }, []);
  return r;
}

// ------------------------------------------------------------- primitives --
/** Entrance: fade + rise + slight scale, staggered by `delay` (ms). */
export function Pop({ children, delay = 0, style }: any) {
  const reduce = useReduceMotion();
  const v = useSharedValue(reduce ? 1 : 0);
  useEffect(() => {
    if (reduce) { v.value = 1; return; }
    v.value = withDelay(delay, withSpring(1, { damping: 14, stiffness: 140 }));
  }, [reduce]);
  const st = useAnimatedStyle(() => ({
    opacity: Math.min(1, v.value * 1.4),
    transform: [{ translateY: (1 - v.value) * 16 }, { scale: 0.94 + v.value * 0.06 }] as any,
  }));
  return <Animated.View style={[style, st]}>{children}</Animated.View>;
}

/** Heartbeat pulse (for 💛 / 🔥). */
export function Pulse({ children, scale = 1.12, period = 1400, style }: any) {
  const reduce = useReduceMotion();
  const v = useSharedValue(1);
  useEffect(() => {
    if (reduce) { cancelAnimation(v); v.value = 1; return; }
    v.value = withRepeat(withSequence(
      withTiming(scale, { duration: period * 0.14, easing: Easing.out(Easing.quad) }),
      withTiming(1, { duration: period * 0.16 }),
      withTiming(scale * 0.98, { duration: period * 0.12 }),
      withTiming(1, { duration: period * 0.58 }),
    ), -1);
    return () => cancelAnimation(v);
  }, [reduce]);
  const st = useAnimatedStyle(() => ({ transform: [{ scale: v.value }] as any }));
  return <Animated.View style={[style, st]}>{children}</Animated.View>;
}

/** Playful wiggle (for ☀️ / 🎁 / 👑). */
export function Wiggle({ children, deg = 12, period = 2600, style }: any) {
  const reduce = useReduceMotion();
  const v = useSharedValue(0);
  useEffect(() => {
    if (reduce) { cancelAnimation(v); v.value = 0; return; }
    v.value = withRepeat(withSequence(
      withTiming(1, { duration: 120 }), withTiming(-1, { duration: 160 }),
      withTiming(0.6, { duration: 140 }), withTiming(0, { duration: 140 }),
      withTiming(0, { duration: period - 560 }),
    ), -1);
    return () => cancelAnimation(v);
  }, [reduce]);
  const st = useAnimatedStyle(() => ({ transform: [{ rotate: `${v.value * deg}deg` }] as any }));
  return <Animated.View style={[style, st]}>{children}</Animated.View>;
}

/** Gentle float (hero art). */
export function Float({ children, dy = 6, period = 3600, style }: any) {
  const reduce = useReduceMotion();
  const v = useSharedValue(0);
  useEffect(() => {
    if (reduce) { cancelAnimation(v); v.value = 0; return; }
    v.value = withRepeat(withTiming(1, { duration: period / 2, easing: Easing.inOut(Easing.sin) }), -1, true);
    return () => cancelAnimation(v);
  }, [reduce]);
  const st = useAnimatedStyle(() => ({ transform: [{ translateY: (v.value - 0.5) * dy * 2 }] as any }));
  return <Animated.View style={[style, st]}>{children}</Animated.View>;
}

/** One-shot bounce when `trigger` changes (tab selection). */
export function Bounce({ children, trigger, style }: any) {
  const v = useSharedValue(1);
  useEffect(() => {
    v.value = withSequence(withTiming(1.28, { duration: 130 }), withSpring(1, { damping: 6, stiffness: 220 }));
  }, [trigger]);
  const st = useAnimatedStyle(() => ({ transform: [{ scale: v.value }] as any }));
  return <Animated.View style={[style, st]}>{children}</Animated.View>;
}
