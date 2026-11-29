import React, { useRef, useState } from 'react';
import { View, ScrollView, useWindowDimensions, Pressable } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { T, Button, Emblem, Wordmark } from '../../src/ui';
import { usePrefs } from '../../src/prefs';
import { theme } from '../../src/theme';

const SLIDES = [
  { key: 'brand', title: 'Little tasks. Real connections.', body: '' },
  {
    key: 'five', icon: 'sparkles-outline', title: '4 SNICKS a day.',
    body: '3 chhote tasks (har ek ka 2 ghante ka window) — teeno karo to 4th Mystery SNICK khulta hai. Plus weekly aur monthly SNICKS.',
  },
  {
    key: 'grow', icon: 'trending-up-outline', title: 'Earn XP, keep streaks, climb leagues.',
    body: 'Ek team ki tarah grow karo. XP, streak aur level — sab dono ka shared.',
  },
  {
    key: 'privacy', icon: 'lock-closed-outline', title: 'Your privacy comes first.',
    body: 'Hum tumhari private chats kabhi nahi padhte. Kya share karna hai — hamesha tumhari choice.',
  },
];

export default function Intro() {
  const { width } = useWindowDimensions();
  const insets = useSafeAreaInsets();
  const { setIntroSeen } = usePrefs();
  const ref = useRef<ScrollView>(null);
  const [i, setI] = useState(0);
  const last = i === SLIDES.length - 1;

  return (
    <View style={{ flex: 1, backgroundColor: theme.bg, paddingTop: insets.top + 12 }}>
      <Pressable
        onPress={() => setIntroSeen(true)}
        style={{ alignSelf: 'flex-end', paddingHorizontal: 24, paddingVertical: 8 }}
        accessibilityRole="button"
      >
        <T color={theme.muted}>Skip</T>
      </Pressable>

      <ScrollView
        ref={ref}
        horizontal
        pagingEnabled
        showsHorizontalScrollIndicator={false}
        onMomentumScrollEnd={(e) => setI(Math.round(e.nativeEvent.contentOffset.x / width))}
      >
        {SLIDES.map((s) => (
          <View key={s.key} style={{ width, padding: 32, justifyContent: 'center', alignItems: 'center' }}>
            {s.key === 'brand' ? (
              <View style={{ alignItems: 'center', gap: 28 }}>
                <Emblem size={210} />
                <Wordmark size={26} />
              </View>
            ) : (
              <>
                <View
                  style={{
                    width: 120, height: 120, borderRadius: 60, backgroundColor: theme.card,
                    alignItems: 'center', justifyContent: 'center', marginBottom: 32,
                  }}
                >
                  <Ionicons name={s.icon as any} size={52} color={theme.accent} />
                </View>
                <T v="display" style={{ textAlign: 'center' }}>{s.title}</T>
                <T color={theme.muted} style={{ textAlign: 'center', marginTop: 12, fontSize: 15, lineHeight: 23 }}>
                  {s.body}
                </T>
              </>
            )}
          </View>
        ))}
      </ScrollView>

      <View style={{ flexDirection: 'row', justifyContent: 'center', gap: 8 }}>
        {SLIDES.map((s, n) => (
          <View
            key={s.key}
            style={{
              width: n === i ? 22 : 8, height: 8, borderRadius: 4,
              backgroundColor: n === i ? theme.accent : theme.line,
            }}
          />
        ))}
      </View>
      <View style={{ padding: 24, paddingBottom: 24 + insets.bottom }}>
        <Button
          title={last ? "Let's go" : 'Next'}
          onPress={() => {
            if (last) setIntroSeen(true);
            else {
              ref.current?.scrollTo({ x: (i + 1) * width, animated: true });
              setI(i + 1);
            }
          }}
        />
      </View>
    </View>
  );
}
