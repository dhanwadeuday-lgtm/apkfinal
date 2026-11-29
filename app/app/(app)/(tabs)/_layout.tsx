import React, { useEffect, useState } from 'react';
import { View, Pressable, Text, Keyboard } from 'react-native';
import { Tabs } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Emoji, Bounce } from '../../../src/fun';
import { theme, font, brand, softShadow } from '../../../src/theme';
import { useAuth } from '../../../src/auth';
import { CoupleAvatar } from '../../../src/avatars';

// v2.5 floating pill tab bar (reference "ui ux example 1"):
// Home · Snicks · Chat · Community · Profile, active tab sits in a soft pill.
const TABS: Record<string, { label: string; e: string }> = {
  home: { label: 'Home', e: '🏠' },
  snicks: { label: 'Snicks', e: '✨' },
  chat: { label: 'Chat', e: '💬' },
  community: { label: 'Community', e: '👫' },
  profile: { label: 'Profile', e: '❤️' },
};
const ORDER = ['home', 'snicks', 'chat', 'community', 'profile'];

function TabBar({ state, navigation }: any) {
  const insets = useSafeAreaInsets();
  const { couple } = useAuth();
  const [kb, setKb] = useState(false);
  useEffect(() => {
    const a = Keyboard.addListener('keyboardDidShow', () => setKb(true));
    const b = Keyboard.addListener('keyboardDidHide', () => setKb(false));
    return () => { a.remove(); b.remove(); };
  }, []);
  const routes = ORDER.map((n) => state.routes.find((r: any) => r.name === n)).filter(Boolean);

  const press = (r: any, on: boolean) => {
    const e = navigation.emit({ type: 'tabPress', target: r.key, canPreventDefault: true });
    if (!on && !e.defaultPrevented) navigation.navigate(r.name);
  };

  if (kb) return null; // more room while typing (chat, posts)
  const light = theme.mode === 'light';
  return (
    <View style={{ backgroundColor: theme.bg, paddingHorizontal: 10, paddingTop: 6,
      paddingBottom: Math.max(insets.bottom, 8) }}>
      <View style={{
        flexDirection: 'row', alignItems: 'center', padding: 6, borderRadius: 30,
        backgroundColor: theme.surface, borderWidth: 1,
        borderColor: light ? 'rgba(107,43,60,0.06)' : 'rgba(232,185,156,0.16)',
        ...softShadow(2),
      }}>
        {routes.map((r: any) => {
          const on = state.routes[state.index]?.key === r.key;
          const t = TABS[r.name];
          return (
            <Pressable
              key={r.key}
              accessibilityRole="tab" accessibilityState={{ selected: on }} accessibilityLabel={t.label}
              onPress={() => press(r, on)}
              style={{
                flex: 1, alignItems: 'center', justifyContent: 'center', paddingVertical: 7, gap: 2,
                minHeight: 54, borderRadius: 24,
                backgroundColor: on ? (light ? 'rgba(107,43,60,0.09)' : 'rgba(232,185,156,0.14)') : 'transparent',
              }}
            >
              <Bounce trigger={on ? 1 : 0}>
                {r.name === 'profile' ? (
                  <View style={{ width: 26, height: 26, borderRadius: 13, alignItems: 'center', justifyContent: 'center',
                    borderWidth: 1.5, borderColor: on ? theme.accent : 'transparent', opacity: on ? 1 : 0.75 }}>
                    <CoupleAvatar value={couple?.avatar} size={21} ring={false} />
                  </View>
                ) : (
                  <Emoji e={t.e} size={20} style={{ opacity: on ? 1 : 0.7 }} />
                )}
              </Bounce>
              <Text numberOfLines={1} style={{ fontFamily: on ? font.bold : font.medium, fontSize: 11,
                color: on ? (light ? brand.wine : brand.peach) : theme.muted }}>
                {t.label}
              </Text>
            </Pressable>
          );
        })}
      </View>
    </View>
  );
}

export default function TabsLayout() {
  return (
    <Tabs
      tabBar={(p) => <TabBar {...p} />}
      screenOptions={{ headerShown: false, sceneStyle: { backgroundColor: theme.bg } } as any}
    >
      <Tabs.Screen name="home" />
      <Tabs.Screen name="snicks" />
      <Tabs.Screen name="chat" />
      <Tabs.Screen name="community" />
      <Tabs.Screen name="profile" />
    </Tabs>
  );
}
