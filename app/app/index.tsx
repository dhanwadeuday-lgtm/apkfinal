import React from 'react';
import { Redirect } from 'expo-router';
import { useAuth } from '../src/auth';
import { usePrefs } from '../src/prefs';

// "/" — the app's start URL. Sends you to the right first screen.
export function startHref(user: any, couple: any, introSeen: boolean) {
  if (!user) return '/(auth)/welcome';
  if (!introSeen) return '/(app)/intro';
  if (couple?.state !== 'ACTIVE') return '/(app)/pairing';
  return '/(app)/(tabs)/home';
}

export default function Index() {
  const { user, couple } = useAuth();
  const { introSeen } = usePrefs();
  return <Redirect href={startHref(user, couple, introSeen) as any} />;
}
