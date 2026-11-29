import React, { useState } from 'react';
import { useRouter } from 'expo-router';
import { Screen, T, Field, Button, Err, Label, LinkText, friendly } from '../../src/ui';
import { api } from '../../src/api';
import { useAuth } from '../../src/auth';
import { useCelebrate } from '../../src/celebrate';
import { View } from 'react-native';
import { theme, font } from '../../src/theme';
import { LogoOrbit } from '../../src/logoHero';
import { Pop } from '../../src/fun';

export default function Login() {
  const { signIn } = useAuth();
  const { celebrate } = useCelebrate();
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [err, setErr] = useState('');
  const [loading, setLoading] = useState(false);

  return (
    <Screen scroll>
      <View style={{ alignItems: 'center', marginTop: -8 }}>
        <LogoOrbit size={110} />
      </View>
      <Pop delay={200}>
        <T v="display" style={{ fontFamily: font.serifBold, textAlign: 'center' }}>Welcome back 💞</T>
        <T color={theme.muted} style={{ marginTop: 4, textAlign: 'center' }}>Tumhara Snick wait kar raha hai.</T>
      </Pop>

      <Label>Email</Label>
      <Field
        value={email}
        onChangeText={setEmail}
        placeholder="you@example.com"
        autoCapitalize="none"
        keyboardType="email-address"
        autoComplete="email"
      />
      <Label>Password</Label>
      <Field
        value={password}
        onChangeText={setPassword}
        placeholder="Password"
        secureTextEntry
        autoComplete="password"
      />
      <Err>{err}</Err>
      <Button
        title="Sign in"
        loading={loading}
        style={{ marginTop: 24 }}
        onPress={async () => {
          setErr('');
          setLoading(true);
          try {
            const s = await api.login({ email, password });
            await signIn(s);
            celebrate('welcome', { name: s.user?.user_metadata?.username || s.user?.user_metadata?.name });
          } catch (e: any) {
            setErr(friendly(e.message));
          } finally {
            setLoading(false);
          }
        }}
      />
      <LinkText
        title="New here? Create an account"
        color={theme.accent}
        onPress={() => router.replace('/(auth)/signup')}
      />
    </Screen>
  );
}
