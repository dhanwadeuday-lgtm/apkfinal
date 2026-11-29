// Shown on every cold start: a clean page, the logo blooms in with two soft
// rings, the wordmark letters rise one by one, then the whole page fades away.
import React, { useEffect } from 'react';
import { View, Text, Image, StyleSheet } from 'react-native';
import Animated, {
  useSharedValue, useAnimatedStyle, withTiming, withDelay, withSpring, withSequence,
  Easing, runOnJS, interpolate,
} from 'react-native-reanimated';
import { brand, tint, font, theme } from './theme';
import { useReduceMotion } from './fun';

const WORD = 'SNICKYLINK';

function Letter({ ch, i, peach }: { ch: string; i: number; peach: boolean }) {
  const v = useSharedValue(0);
  useEffect(() => {
    v.value = withDelay(520 + i * 55, withSpring(1, { damping: 12, stiffness: 160 }));
  }, []);
  const st = useAnimatedStyle(() => ({
    opacity: v.value,
    transform: [{ translateY: (1 - v.value) * 14 }] as any,
  }));
  return (
    <Animated.Text style={[{ fontFamily: font.bold, fontSize: 28, letterSpacing: 3.4,
      color: peach ? brand.peach : theme.mode === 'light' ? brand.wine : brand.blush }, st]}>
      {ch}
    </Animated.Text>
  );
}

function Ring({ delay }: { delay: number }) {
  const v = useSharedValue(0);
  useEffect(() => {
    v.value = withDelay(delay, withTiming(1, { duration: 1300, easing: Easing.out(Easing.cubic) }));
  }, []);
  const st = useAnimatedStyle(() => ({
    opacity: interpolate(v.value, [0, 0.2, 1], [0, 0.55, 0]),
    transform: [{ scale: 0.7 + v.value * 0.9 }] as any,
  }));
  return <Animated.View pointerEvents="none" style={[styles.ring, st]} />;
}

export function Splash({ onDone }: { onDone: () => void }) {
  const reduce = useReduceMotion();
  const logo = useSharedValue(0);
  const page = useSharedValue(1);
  const tag = useSharedValue(0);

  useEffect(() => {
    if (reduce) {
      logo.value = 1; tag.value = 1;
      page.value = withDelay(700, withTiming(0, { duration: 250 }, (f) => { if (f) runOnJS(onDone)(); }));
      return;
    }
    logo.value = withSequence(
      withTiming(1.08, { duration: 420, easing: Easing.out(Easing.back(1.6)) }),
      withSpring(1, { damping: 10, stiffness: 140 }),
    );
    tag.value = withDelay(1150, withTiming(1, { duration: 380 }));
    page.value = withDelay(2050, withTiming(0, { duration: 380 }, (f) => { if (f) runOnJS(onDone)(); }));
  }, [reduce]);

  const logoSt = useAnimatedStyle(() => ({
    opacity: Math.min(1, logo.value * 1.5),
    transform: [{ scale: 0.6 + logo.value * 0.4 }, { rotate: `${(1 - Math.min(1, logo.value)) * -18}deg` }] as any,
  }));
  const pageSt = useAnimatedStyle(() => ({ opacity: page.value }));
  const tagSt = useAnimatedStyle(() => ({ opacity: tag.value, transform: [{ translateY: (1 - tag.value) * 8 }] as any }));

  return (
    <Animated.View style={[StyleSheet.absoluteFill, { backgroundColor: theme.bg, alignItems: 'center',
      justifyContent: 'center', zIndex: 50 }, pageSt]}>
      <View style={{ width: 230, height: 230, alignItems: 'center', justifyContent: 'center' }}>
        <Ring delay={250} />
        <Ring delay={650} />
        <Animated.View style={logoSt}>
          <View style={{ width: 156, height: 156, borderRadius: 78, overflow: 'hidden',
            backgroundColor: brand.blush, borderWidth: theme.mode === 'dark' ? 2 : 0, borderColor: brand.peach,
            shadowColor: brand.wineBlack, shadowOpacity: 0.25, shadowRadius: 18, elevation: 10 }}>
            <Image source={require('../assets/emblem.png')} style={{ width: 156, height: 156 }} />
          </View>
        </Animated.View>
      </View>
      <View style={{ flexDirection: 'row', marginTop: 18 }}>
        {WORD.split('').map((c, i) => <Letter key={i} ch={c} i={i} peach={i >= 6} />)}
      </View>
      <Animated.View style={[{ flexDirection: 'row', alignItems: 'center', gap: 8, marginTop: 10 }, tagSt]}>
        <View style={{ height: 1, width: 26, backgroundColor: theme.line }} />
        <Text style={{ fontFamily: font.medium, fontSize: 10.5, letterSpacing: 2.4, color: theme.muted }}>
          LITTLE TASKS · REAL CONNECTIONS
        </Text>
        <View style={{ height: 1, width: 26, backgroundColor: theme.line }} />
      </Animated.View>
    </Animated.View>
  );
}

const styles = StyleSheet.create({
  ring: {
    position: 'absolute', width: 210, height: 210, borderRadius: 105,
    borderWidth: 2, borderColor: tint.peachA(0.9),
  },
});
