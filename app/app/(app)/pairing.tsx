import React, { useEffect, useState } from 'react';
import { View, Share } from 'react-native';
import { Screen, T, Field, Button, Err, Card, LinkText, Emblem, friendly } from '../../src/ui';
import { api } from '../../src/api';
import { useAuth } from '../../src/auth';
import { useRouter } from 'expo-router';
import { theme, font } from '../../src/theme';

export default function Pairing() {
  const { refresh, signOut, user } = useAuth();
  const router = useRouter();
  const [code, setCode] = useState('');
  const [myCode, setMyCode] = useState<string | null>(null);
  const [err, setErr] = useState('');
  const [loading, setLoading] = useState<'' | 'create' | 'join'>('');

  useEffect(() => {
    api.coupleStatus().then((s) => setMyCode(s.inviteCode)).catch(() => {});
    // Partner join kar le to screen apne aap aage badhe.
    const t = setInterval(() => refresh(), 5000);
    return () => clearInterval(t);
  }, []);

  return (
    <Screen scroll style={{ paddingTop: 56 }}>
      <View style={{ alignItems: 'center', marginBottom: 20 }}>
        <Emblem size={96} />
      </View>
      <T v="display" style={{ textAlign: 'center' }}>Pair with your person</T>
      <T color={theme.muted} style={{ textAlign: 'center', marginTop: 6 }}>
        Hi {user?.username || user?.name}! Ek space banao aur code bhejo, ya unka code daalo.
      </T>

      <Card style={{ marginTop: 28, alignItems: 'center' }}>
        {myCode ? (
          <>
            <T v="caption" color={theme.muted}>Your couple code</T>
            <T
              style={{
                fontFamily: font.bold, fontSize: 32, letterSpacing: 5, marginTop: 6,
              }}
              color={theme.accent}
              selectable
            >
              {myCode}
            </T>
            <T v="caption" color={theme.muted} style={{ marginTop: 6, textAlign: 'center' }}>
              Partner ke join karte hi yahan se aage badh jaoge. 7 din tak valid.
            </T>
            <Button
              title="Share code"
              variant="outline"
              style={{ alignSelf: 'stretch' }}
              onPress={() =>
                Share.share({
                  message: `Join me on SnickyLink. Our couple code: ${myCode}`,
                })
              }
            />
          </>
        ) : (
          <>
            <T v="title">Create our space</T>
            <T color={theme.muted} style={{ textAlign: 'center', marginTop: 4 }}>
              Tumhe ek code milega jo partner ko bhejna hai.
            </T>
            <Button
              title="Create our space"
              style={{ alignSelf: 'stretch' }}
              loading={loading === 'create'}
              onPress={async () => {
                setErr('');
                setLoading('create');
                try {
                  const r = await api.invite();
                  setMyCode(r.code);
                } catch (e: any) {
                  setErr(friendly(e.message));
                } finally {
                  setLoading('');
                }
              }}
            />
          </>
        )}
      </Card>

      <Card style={{ marginTop: 16 }}>
        <T v="title">Join with code</T>
        <Field
          value={code}
          onChangeText={(t: string) => setCode(t.toUpperCase().replace(/[^A-Z0-9]/g, ''))}
          placeholder="8-character code"
          autoCapitalize="characters"
          maxLength={8}
        />
        <Button
          title="Join"
          loading={loading === 'join'}
          disabled={code.length < 8}
          onPress={async () => {
            setErr('');
            setLoading('join');
            try {
              await api.join(code);
              await refresh();
            } catch (e: any) {
              setErr(friendly(e.message));
            } finally {
              setLoading('');
            }
          }}
        />
      </Card>

      <Err>{err}</Err>
      {user?.role === 'admin' && (
        <Button title="Open Admin panel" variant="outline" style={{ marginTop: 24 }}
          onPress={() => router.push('/(app)/admin')} />
      )}
      <LinkText title="Sign out" onPress={signOut} style={{ marginTop: 28 }} />
    </Screen>
  );
}
