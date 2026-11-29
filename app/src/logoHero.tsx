// Logo with the 4 pillar emojis slowly orbiting it (welcome + login).
import React, { useEffect } from 'react';
import { View, Text, Image } from 'react-native';
import Animated, {
  useSharedValue, useAnimatedStyle, withRepeat, withTiming, withSpring, Easing, cancelAnimation,
} from 'react-native-reanimated';
import { brand, tint, theme } from './theme';
import { PILLARS } from './pillars';
import { useReduceMotion, Pulse } from './fun';

export function LogoOrbit({ size = 190 }: { size?: number }) {
  const reduce = useReduceMotion();
  const spin = useSharedValue(0);
  const pop = useSharedValue(0);
  const R = size * 0.82;

  useEffect(() => {
    pop.value = withSpring(1, { damping: 11, stiffness: 120 });
    if (reduce) { cancelAnimation(spin); return; }
    spin.value = withRepeat(withTiming(1, { duration: 24000, easing: Easing.linear }), -1);
    return () => cancelAnimation(spin);
  }, [reduce]);

  const orbit = useAnimatedStyle(() => ({ transform: [{ rotate: `${spin.value * 360}deg` }] as any }));
  const counter = useAnimatedStyle(() => ({ transform: [{ rotate: `${-spin.value * 360}deg` }] as any }));
  const logo = useAnimatedStyle(() => ({
    opacity: pop.value, transform: [{ scale: 0.7 + pop.value * 0.3 }] as any,
  }));

  const box = R * 2 + 40;
  return (
    <View style={{ width: box, height: box, alignItems: 'center', justifyContent: 'center' }}>
      {/* soft rings */}
      <View style={{ position: 'absolute', width: R * 2, height: R * 2, borderRadius: R,
        borderWidth: 1, borderColor: tint.peachA(0.45), borderStyle: 'dashed' }} />
      <View style={{ position: 'absolute', width: size * 1.18, height: size * 1.18, borderRadius: size,
        backgroundColor: tint.peachA(theme.mode === 'dark' ? 0.1 : 0.22) }} />
      {/* orbiting pillar emojis */}
      <Animated.View style={[{ position: 'absolute', width: R * 2, height: R * 2 }, orbit]}>
        {PILLARS.map((p, i) => {
          const a = (i / PILLARS.length) * Math.PI * 2 - Math.PI / 2;
          return (
            <Animated.View key={p.key} style={[{
              position: 'absolute', left: R + Math.cos(a) * R - 21, top: R + Math.sin(a) * R - 21,
              width: 42, height: 42, borderRadius: 21, alignItems: 'center', justifyContent: 'center',
              backgroundColor: theme.mode === 'dark' ? brand.wineBlack : '#FFFFFF',
              borderWidth: 1, borderColor: tint.peachA(0.7),
              shadowColor: brand.wineBlack, shadowOpacity: 0.12, shadowRadius: 6, elevation: 3,
            }, counter]}>
              <Text style={{ fontSize: 20 }}>{p.e}</Text>
            </Animated.View>
          );
        })}
      </Animated.View>
      {/* logo */}
      <Animated.View style={logo}>
        <Pulse scale={1.03} period={3200}>
          <View style={{ width: size, height: size, borderRadius: size / 2, overflow: 'hidden',
            backgroundColor: brand.blush, borderWidth: theme.mode === 'dark' ? 2 : 0, borderColor: brand.peach,
            shadowColor: brand.wineBlack, shadowOpacity: 0.22, shadowRadius: 16, elevation: 10 }}>
            <Image source={require('../assets/emblem.png')} style={{ width: size, height: size }}
              accessibilityLabel="SnickyLink logo" />
          </View>
        </Pulse>
      </Animated.View>
    </View>
  );
}
