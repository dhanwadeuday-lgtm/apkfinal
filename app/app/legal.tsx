// Terms & Conditions section. Open to everyone (signed in or out).
// /legal?doc=terms|privacy|community|grievance|disclaimer
// /legal?accept=1  -> a signed-in user must accept the current TERMS_VERSION
import React, { useMemo, useState } from 'react';
import { View, Text, ScrollView, Pressable } from 'react-native';
import { useLocalSearchParams, useRouter, Stack } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Ionicons } from '@expo/vector-icons';
import { LEGAL_DOCS, LEGAL_UPDATED } from '../src/legal';
import { api } from '../src/api';
import { useAuth } from '../src/auth';
import { theme, font, brand } from '../src/theme';
import { Button, Err, MiniWordmark, friendly } from '../src/ui';

export default function Legal() {
  const { doc, accept } = useLocalSearchParams<{ doc?: string; accept?: string }>();
  const router = useRouter();
  const insets = useSafeAreaInsets();
  const { user, refresh, signOut } = useAuth();
  const docs = useMemo(() => LEGAL_DOCS(), []);
  const [key, setKey] = useState(doc && docs.some((d) => d.key === doc) ? doc : 'terms');
  const [agree, setAgree] = useState(false);
  const [adult, setAdult] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const mustAccept = accept === '1' && !!user;
  const d = docs.find((x) => x.key === key)!;

  const doAccept = async () => {
    setErr(''); setBusy(true);
    try {
      await api.acceptTerms();
      api.track('terms_accept');
      await refresh();
      router.replace('/');
    } catch (e: any) {
      setErr(friendly(e.message));
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      <Stack.Screen options={{ title: mustAccept ? '' : 'Legal & Safety', headerShown: !mustAccept }} />
      <ScrollView style={{ flex: 1, backgroundColor: theme.bg }}
        contentContainerStyle={{ padding: 20, paddingTop: mustAccept ? insets.top + 16 : 12, paddingBottom: 40 }}>
        {mustAccept && (
          <View style={{ marginBottom: 14 }}>
            <MiniWordmark />
            <Text style={{ fontFamily: font.display, fontSize: 30, color: theme.text, marginTop: 6 }}>Updated terms 📜</Text>
            <Text style={{ fontFamily: font.regular, fontSize: 14, color: theme.muted, marginTop: 4 }}>
              SnickyLink v2.5 mein Terms, Privacy Policy aur Community Guidelines aa gaye hain. Padh ke accept karo.
            </Text>
          </View>
        )}

        <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: 8 }}>
          {docs.map((x) => {
            const on = x.key === key;
            return (
              <Pressable key={x.key} onPress={() => setKey(x.key)} accessibilityRole="tab" accessibilityState={{ selected: on }}
                style={{ paddingHorizontal: 14, paddingVertical: 9, borderRadius: 999, borderWidth: 1,
                  borderColor: on ? brand.wine : theme.line, backgroundColor: on ? brand.wine : 'transparent' }}>
                <Text style={{ fontFamily: font.semibold, fontSize: 13, color: on ? brand.blush : theme.text }}>{x.e} {x.title}</Text>
              </Pressable>
            );
          })}
        </ScrollView>

        <Text style={{ fontFamily: font.display, fontSize: 26, color: theme.text, marginTop: 20 }}>{d.e} {d.title}</Text>
        <Text style={{ fontFamily: font.regular, fontSize: 12, color: theme.muted, marginTop: 2 }}>Last updated {LEGAL_UPDATED}</Text>
        <Text style={{ fontFamily: font.regular, fontSize: 15, lineHeight: 23, color: theme.text, marginTop: 12 }}>{d.intro}</Text>

        {d.sections.map((s) => (
          <View key={s.h} style={{ marginTop: 18 }}>
            <Text style={{ fontFamily: font.bold, fontSize: 15.5, color: theme.text }}>{s.h}</Text>
            {s.p.map((p, i) => (
              <View key={i} style={{ flexDirection: 'row', marginTop: 7, paddingRight: 4 }}>
                <Text style={{ color: theme.accent, marginRight: 8, lineHeight: 22 }}>•</Text>
                <Text style={{ flex: 1, fontFamily: font.regular, fontSize: 14.5, lineHeight: 22, color: theme.muted }}>{p}</Text>
              </View>
            ))}
          </View>
        ))}

        {mustAccept && (
          <View style={{ marginTop: 26, paddingTop: 18, borderTopWidth: 1, borderTopColor: theme.line, gap: 12 }}>
            <Check checked={agree} onPress={() => setAgree(!agree)}
              label="I have read and agree to the Terms of Service, Privacy Policy and Community Guidelines" />
            <Check checked={adult} onPress={() => setAdult(!adult)} label="I am 18 or older" />
            <Err>{err}</Err>
            <Button title="Accept & continue" loading={busy} disabled={!agree || !adult} onPress={doAccept} />
            <Pressable onPress={signOut} hitSlop={8}>
              <Text style={{ fontFamily: font.medium, color: theme.muted, textAlign: 'center', marginTop: 6 }}>Not now — log out</Text>
            </Pressable>
          </View>
        )}
      </ScrollView>
    </>
  );
}

const Check = ({ checked, onPress, label }: any) => (
  <Pressable onPress={onPress} accessibilityRole="checkbox" accessibilityState={{ checked }}
    style={{ flexDirection: 'row', alignItems: 'center', gap: 10 }}>
    <Ionicons name={checked ? 'checkbox' : 'square-outline'} size={22} color={checked ? theme.accent : theme.muted} />
    <Text style={{ color: theme.text, fontFamily: font.regular, fontSize: 14, flex: 1 }}>{label}</Text>
  </Pressable>
);
