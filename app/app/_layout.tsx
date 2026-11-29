import React, { useEffect, useRef, useState } from 'react';
import { Stack, useRouter, useSegments, useRootNavigationState } from 'expo-router';
import { StatusBar } from 'expo-status-bar';
import { View, ActivityIndicator } from 'react-native';
import {
  useFonts,
  PlusJakartaSans_400Regular,
  PlusJakartaSans_500Medium,
  PlusJakartaSans_600SemiBold,
  PlusJakartaSans_700Bold,
  PlusJakartaSans_800ExtraBold,
} from '@expo-google-fonts/plus-jakarta-sans';
import {
  PlayfairDisplay_400Regular_Italic,
  PlayfairDisplay_600SemiBold,
  PlayfairDisplay_700Bold,
} from '@expo-google-fonts/playfair-display';
import { GestureHandlerRootView } from 'react-native-gesture-handler';
import { AuthProvider, useAuth } from '../src/auth';
import { PrefsProvider, usePrefs } from '../src/prefs';
import { CelebrationProvider, useCelebrate } from '../src/celebrate';
import { api, TERMS_VERSION } from '../src/api';
import { theme, font } from '../src/theme';
import { Splash } from '../src/splash';

// splash plays once per cold start (not again when the theme remounts the tree)
let splashPlayed = false;

// Routing rules (README §2):
// signed out            -> welcome / sign-up / login
// signed in, new device -> intro slides (once)
// no active couple      -> pairing
// otherwise             -> tabs
function Gate({ children }: any) {
  const { ready, user, couple } = useAuth();
  const { loaded, introSeen } = usePrefs();
  const segments = useSegments() as string[];
  const router = useRouter();
  const nav = useRootNavigationState();
  const { celebrate } = useCelebrate();
  const prevState = useRef<string | null | undefined>(undefined);

  // Couple Pairing Success moment: only when the couple turns ACTIVE while
  // the app is open (join, or the partner joining your code).
  useEffect(() => {
    const st = user ? (couple?.state ?? null) : undefined;
    if (prevState.current !== undefined && prevState.current !== 'ACTIVE' && st === 'ACTIVE' && user) {
      celebrate('paired');
      api.track('couple_paired');
    }
    prevState.current = st;
  }, [user, couple?.state]);

  useEffect(() => { if (user) api.track('app_open'); }, [user?.id]);

  useEffect(() => {
    if (!ready || !loaded || !nav?.key) return; // navigator not mounted yet
    const inAuth = segments[0] === '(auth)';
    const page = segments[1];
    if (segments[0] === 'legal') return;   // Terms & Privacy: open to everyone
    if (!user) {
      if (!inAuth) router.replace('/(auth)/welcome');
      return;
    }
    // v2.5 terms: accept once per TERMS_VERSION (skipped if the server is
    // older and doesn't report termsVersion yet)
    if (user.termsVersion !== undefined && user.termsVersion !== TERMS_VERSION) {
      router.replace('/legal?accept=1');
      return;
    }
    if (!introSeen) {
      if (page !== 'intro') router.replace('/(app)/intro');
      return;
    }
    if (couple?.state !== 'ACTIVE') {
      // admins may open the panel without a partner
      if (page === 'admin' && user.role === 'admin') return;
      if (page !== 'pairing') router.replace('/(app)/pairing');
      return;
    }
    if (inAuth || page === 'pairing' || page === 'intro') router.replace('/(app)/(tabs)/home');
  }, [ready, loaded, nav?.key, user, couple, introSeen, segments]);

  if (!ready || !loaded)
    return (
      <View style={{ flex: 1, backgroundColor: theme.bg, justifyContent: 'center' }}>
        <ActivityIndicator color={theme.accent} />
      </View>
    );
  return children;
}

function Root() {
  const { scheme } = usePrefs();
  const [splash, setSplash] = useState(!splashPlayed);
  return (
    // key: remount on theme change so every screen re-reads the palette
    <View key={scheme} style={{ flex: 1, backgroundColor: theme.bg }}>
      <StatusBar style={scheme === 'light' ? 'dark' : 'light'} />
      <Gate>
        <Stack
          screenOptions={{
            headerStyle: { backgroundColor: theme.bg },
            headerTintColor: theme.accent,
            headerTitleStyle: { color: theme.text, fontFamily: font.semibold },
            headerShadowVisible: false,
            contentStyle: { backgroundColor: theme.bg },
            animation: 'fade_from_bottom',
          }}
        >
          <Stack.Screen name="index" options={{ headerShown: false }} />
          <Stack.Screen name="+not-found" options={{ headerShown: false }} />
          <Stack.Screen name="(auth)/welcome" options={{ headerShown: false }} />
          <Stack.Screen name="(auth)/signup" options={{ title: 'Create account' }} />
          <Stack.Screen name="(auth)/login" options={{ title: '' }} />
          <Stack.Screen name="(auth)/server-settings" options={{ title: 'Server' }} />
          <Stack.Screen name="(app)/intro" options={{ headerShown: false }} />
          <Stack.Screen name="(app)/pairing" options={{ headerShown: false }} />
          <Stack.Screen name="(app)/(tabs)" options={{ headerShown: false }} />
          <Stack.Screen name="(app)/snick/[id]" options={{ title: '' }} />
          <Stack.Screen name="(app)/journey" options={{ title: 'Our Journey' }} />
          <Stack.Screen name="(app)/notifications" options={{ title: 'Notifications' }} />
          <Stack.Screen name="(app)/admin" options={{ title: 'Admin panel' }} />
          <Stack.Screen name="(app)/memories" options={{ title: 'Our moments' }} />
          <Stack.Screen name="(app)/calendar" options={{ title: 'Dates' }} />
          <Stack.Screen name="legal" options={{ title: 'Legal & Safety' }} />
        </Stack>
      </Gate>
      {splash && <Splash onDone={() => { splashPlayed = true; setSplash(false); }} />}
    </View>
  );
}

export default function RootLayout() {
  const [fontsLoaded] = useFonts({
    PlusJakartaSans_400Regular,
    PlusJakartaSans_500Medium,
    PlusJakartaSans_600SemiBold,
    PlusJakartaSans_700Bold,
    PlusJakartaSans_800ExtraBold,
    PlayfairDisplay_400Regular_Italic,
    PlayfairDisplay_600SemiBold,
    PlayfairDisplay_700Bold,
  });
  if (!fontsLoaded) return <View style={{ flex: 1, backgroundColor: theme.bg }} />;
  return (
    <GestureHandlerRootView style={{ flex: 1 }}>
      <PrefsProvider>
        <AuthProvider>
          <CelebrationProvider>
            <Root />
          </CelebrationProvider>
        </AuthProvider>
      </PrefsProvider>
    </GestureHandlerRootView>
  );
}
