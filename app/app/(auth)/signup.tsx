import React, { useEffect, useRef, useState } from 'react';
import { View, Pressable, Text } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { Screen, T, Field, Button, Err, Chip, Label, friendly } from '../../src/ui';
import { useRouter } from 'expo-router';
import { api } from '../../src/api';
import { useAuth } from '../../src/auth';
import { useCelebrate } from '../../src/celebrate';
import { theme, font } from '../../src/theme';
import { GENDERS, STATUSES, USERNAME_RE, EMAIL_RE } from '../../src/options';

type Avail = 'idle' | 'checking' | 'ok' | 'taken' | 'invalid' | 'reserved' | 'offline';

const AVAIL_TEXT: Record<Avail, string> = {
  idle: '3–20 characters: a–z, 0–9, _ or . — starts with a letter',
  checking: 'Checking…',
  ok: 'Available ✓',
  taken: 'Ye username le liya gaya hai. Koi aur try karo.',
  invalid: '3–20 characters: a–z, 0–9, _ or . — starts with a letter',
  reserved: 'Ye username use nahi ho sakta.',
  offline: "Couldn't check right now — we'll check when you continue.",
};

export default function Signup() {
  const { signIn } = useAuth();
  const router = useRouter();
  const { celebrate } = useCelebrate();
  const [username, setUsername] = useState('');
  const [avail, setAvail] = useState<Avail>('idle');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [gender, setGender] = useState('');
  const [status, setStatus] = useState('');
  const [terms, setTerms] = useState(false);
  const [adult, setAdult] = useState(false);
  const [err, setErr] = useState('');
  const [loading, setLoading] = useState(false);
  const [tried, setTried] = useState(false);
  const timer = useRef<any>(null);

  // Debounced live availability check
  useEffect(() => {
    clearTimeout(timer.current);
    const u = username.trim().toLowerCase();
    if (!u) return setAvail('idle');
    if (!USERNAME_RE.test(u)) return setAvail('invalid');
    setAvail('checking');
    timer.current = setTimeout(async () => {
      try {
        const r = await api.usernameAvailable(u);
        setAvail(r.available ? 'ok' : (r.reason as Avail) || 'taken');
      } catch {
        setAvail('offline');
      }
    }, 450);
    return () => clearTimeout(timer.current);
  }, [username]);

  const emailOk = EMAIL_RE.test(email.trim());
  const pwOk = password.length >= 8;
  const ready =
    (avail === 'ok' || avail === 'offline') && emailOk && pwOk && gender && status && terms && adult;

  const submit = async () => {
    setTried(true);
    setErr('');
    if (!ready) {
      setErr('Upar wale saare fields bhar do.');
      return;
    }
    setLoading(true);
    try {
      const s = await api.register({
        username, email, password, gender, relationshipStatus: status,
      });
      await signIn(s);
      celebrate('welcome', { name: username });
    } catch (e: any) {
      setErr(friendly(e.message));
    } finally {
      setLoading(false);
    }
  };

  const availColor =
    avail === 'ok' ? theme.good
      : ['taken', 'reserved'].includes(avail) || (avail === 'invalid' && tried) ? theme.soft
      : theme.muted;

  return (
    <Screen scroll>
      <T v="display">Let's set you up</T>
      <T color={theme.muted} style={{ marginTop: 4 }}>
        Do accounts, ek journey. Pehle tumhara.
      </T>

      <Label>Username</Label>
      <Field
        value={username}
        onChangeText={(t: string) => setUsername(t.toLowerCase().replace(/\s/g, ''))}
        placeholder="e.g. aanya.k"
        autoCapitalize="none"
        autoCorrect={false}
        maxLength={20}
        invalid={['taken', 'reserved'].includes(avail)}
      />
      <T v="caption" color={availColor} style={{ marginTop: 6 }}>{AVAIL_TEXT[avail]}</T>
      <T v="caption" color={theme.muted}>
        Sirf tumhara partner ise dekhega. Leagues me couple nickname dikhta hai.
      </T>

      <Label>Email</Label>
      <Field
        value={email}
        onChangeText={setEmail}
        placeholder="you@example.com"
        autoCapitalize="none"
        keyboardType="email-address"
        autoComplete="email"
        invalid={tried && !emailOk}
      />
      <T v="caption" color={theme.muted} style={{ marginTop: 6 }}>
        Kabhi partner ya public ko nahi dikhega.
      </T>

      <Label>Password</Label>
      <Field
        value={password}
        onChangeText={setPassword}
        placeholder="8+ characters"
        secureTextEntry
        autoComplete="new-password"
        invalid={tried && !pwOk}
      />

      <Label>Gender</Label>
      <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 8 }}>
        {GENDERS.map((g) => (
          <Chip key={g.value} label={g.label} selected={gender === g.value}
            onPress={() => setGender(g.value)} />
        ))}
      </View>
      <T v="caption" color={theme.muted} style={{ marginTop: 6 }}>
        Sirf Snicks personalise karne ke liye. Kabhi ranking ya public me use nahi hota.
      </T>

      <Label>Relationship status</Label>
      <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 8 }}>
        {STATUSES.map((g) => (
          <Chip key={g.value} label={g.label} selected={status === g.value}
            onPress={() => setStatus(g.value)} />
        ))}
      </View>
      <T v="caption" color={theme.muted} style={{ marginTop: 6 }}>
        Long-distance ya saath — usi hisaab se Snicks milenge.
      </T>

      <View style={{ marginTop: 20, gap: 12 }}>
        <Check checked={terms} onPress={() => setTerms(!terms)}
          label="I agree to the Terms of Service, Privacy Policy and Community Guidelines" />
        <View style={{ flexDirection: 'row', gap: 16, marginLeft: 32 }}>
          <Pressable onPress={() => router.push('/legal?doc=terms')} hitSlop={8}>
            <Text style={{ fontFamily: font.semibold, fontSize: 13, color: theme.accent }}>Read Terms ›</Text>
          </Pressable>
          <Pressable onPress={() => router.push('/legal?doc=privacy')} hitSlop={8}>
            <Text style={{ fontFamily: font.semibold, fontSize: 13, color: theme.accent }}>Privacy Policy ›</Text>
          </Pressable>
        </View>
        <Check checked={adult} onPress={() => setAdult(!adult)}
          label="I am 18 or older" />
      </View>

      <Err>{err}</Err>
      <Button title="Continue" loading={loading} onPress={submit}
        disabled={!ready && tried} style={{ marginTop: 22 }} />
      <T v="caption" color={theme.muted} style={{ textAlign: 'center', marginTop: 12 }}>
        Gender aur status Profile me kabhi bhi badal sakte ho.
      </T>
    </Screen>
  );
}

const Check = ({ checked, onPress, label }: any) => (
  <Pressable
    onPress={onPress}
    accessibilityRole="checkbox"
    accessibilityState={{ checked }}
    style={{ flexDirection: 'row', alignItems: 'center', gap: 10 }}
  >
    <Ionicons
      name={checked ? 'checkbox' : 'square-outline'}
      size={22}
      color={checked ? theme.accent : theme.muted}
    />
    <Text style={{ color: theme.text, fontFamily: font.regular, fontSize: 14, flex: 1 }}>
      {label}
    </Text>
  </Pressable>
);
