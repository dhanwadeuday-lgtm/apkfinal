import React, { useEffect, useState } from 'react';
import { View, ScrollView, Pressable, Alert } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { api } from '../../src/api';
import { useAuth } from '../../src/auth';
import { T, Card, Segmented, Field, Button, Chip, Err, Pill, friendly } from '../../src/ui';
import { theme, font } from '../../src/theme';

type Tab = 'overview' | 'users' | 'snicks' | 'reports' | 'flags';

export default function Admin() {
  const { user } = useAuth();
  const [tab, setTab] = useState<Tab>('overview');

  if (user?.role !== 'admin')
    return (
      <View style={{ flex: 1, backgroundColor: theme.bg, padding: 24, justifyContent: 'center' }}>
        <Ionicons name="lock-closed-outline" size={40} color={theme.muted} style={{ alignSelf: 'center' }} />
        <T v="title" style={{ textAlign: 'center', marginTop: 12 }}>Admins only</T>
        <T color={theme.muted} style={{ textAlign: 'center', marginTop: 4 }}>
          Is account ko admin access nahi hai.
        </T>
      </View>
    );

  return (
    <ScrollView style={{ flex: 1, backgroundColor: theme.bg }}
      contentContainerStyle={{ padding: 16, paddingBottom: 48 }}
      keyboardShouldPersistTaps="handled">
      <ScrollView horizontal showsHorizontalScrollIndicator={false}
        contentContainerStyle={{ gap: 8, paddingBottom: 12 }}>
        {(['overview', 'users', 'snicks', 'reports', 'flags'] as Tab[]).map((t) => (
          <Chip key={t} label={t[0].toUpperCase() + t.slice(1)} selected={tab === t}
            onPress={() => setTab(t)} />
        ))}
      </ScrollView>
      {tab === 'overview' && <Overview />}
      {tab === 'users' && <Users />}
      {tab === 'snicks' && <Catalog />}
      {tab === 'reports' && <Reports />}
      {tab === 'flags' && <Flags />}
    </ScrollView>
  );
}

function useLoad<T>(fn: () => Promise<T>, deps: any[] = []) {
  const [data, setData] = useState<T | null>(null);
  const [err, setErr] = useState('');
  const reload = async () => {
    try {
      setData(await fn());
      setErr('');
    } catch (e: any) {
      setErr(friendly(e.message));
    }
  };
  useEffect(() => { reload(); }, deps);
  return { data, err, reload };
}

// ------------------------------------------------------------- overview --
function Overview() {
  const o = useLoad<any>(() => api.admin.overview());
  const f = useLoad<any>(() => api.admin.funnel());
  const a = useLoad<any>(() => api.admin.actions());
  const tiles = o.data
    ? [
        ['Users', o.data.users], ['Active couples', o.data.couples],
        ['SNICKS verified', o.data.snicksVerified], ['Open reports', o.data.openReports],
        ['Messages', o.data.messages], ['Catalog size', o.data.catalogSize],
      ]
    : [];
  return (
    <View style={{ gap: 12 }}>
      <Err>{o.err}</Err>
      <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 10 }}>
        {tiles.map(([k, v]) => (
          <Card key={k as string} style={{ width: '48%', padding: 14 }}>
            <T v="caption" color={theme.muted}>{k}</T>
            <T style={{ fontFamily: font.bold, fontSize: 22 }}>{String(v ?? 0)}</T>
          </Card>
        ))}
      </View>
      {f.data && (
        <Card>
          <T v="title">Last 30 days</T>
          {[
            ['Sign-ups', f.data.signups], ['Couples formed', f.data.couplesFormed],
            ['SNICKS submitted', f.data.snicksSubmitted], ['SNICKS verified', f.data.snicksVerified],
            ['Mystery unlocked', f.data.mysteryUnlocked], ['Memories', f.data.memories],
          ].map(([k, v]) => (
            <View key={k as string} style={{ flexDirection: 'row', marginTop: 8 }}>
              <T style={{ flex: 1 }} color={theme.muted}>{k}</T>
              <T style={{ fontFamily: font.semibold }}>{String(v ?? 0)}</T>
            </View>
          ))}
        </Card>
      )}
      <Card>
        <T v="title">Recent admin actions</T>
        {(a.data?.items || []).slice(0, 15).map((x: any) => (
          <T key={x.id} v="caption" color={theme.muted} style={{ marginTop: 6 }}>
            {new Date(x.created_at).toLocaleString()} · {x.action} · {String(x.target).slice(0, 18)}
          </T>
        ))}
        {a.data && !a.data.items?.length && <T color={theme.muted}>None yet.</T>}
      </Card>
      <Button title="Refresh" variant="outline" onPress={() => { o.reload(); f.reload(); a.reload(); }} />
    </View>
  );
}

// ---------------------------------------------------------------- users --
function Users() {
  const [q, setQ] = useState('');
  const u = useLoad<any>(() => api.admin.users(q), []);
  const [err, setErr] = useState('');
  return (
    <View style={{ gap: 10 }}>
      <Field value={q} onChangeText={setQ} placeholder="Search email or username"
        autoCapitalize="none" onSubmitEditing={u.reload} returnKeyType="search" />
      <Button title="Search" variant="outline" onPress={u.reload} />
      <Err>{u.err || err}</Err>
      {(u.data?.items || []).map((x: any) => (
        <Card key={x.id} style={{ padding: 14 }}>
          <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
            <T style={{ fontFamily: font.semibold, flex: 1 }} numberOfLines={1}>{x.username}</T>
            {x.role === 'admin' && <Pill label="admin" />}
            {x.banned && <Pill label="banned" color={theme.soft} />}
          </View>
          <T v="caption" color={theme.muted}>{x.email}</T>
          <T v="caption" color={theme.muted}>
            Joined {new Date(x.created).toLocaleDateString()} · couple: {x.coupleState || 'none'}
          </T>
          {x.role !== 'admin' && (
            <Button
              title={x.banned ? 'Unban' : 'Ban'}
              variant="outline"
              onPress={() =>
                Alert.alert(
                  x.banned ? 'Unban user?' : 'Ban user?',
                  x.banned ? `${x.email} can sign in again.` : `${x.email} will be signed out and blocked.`,
                  [
                    { text: 'Cancel', style: 'cancel' },
                    {
                      text: x.banned ? 'Unban' : 'Ban',
                      style: 'destructive',
                      onPress: async () => {
                        try { await api.admin.ban(x.id, !x.banned); await u.reload(); }
                        catch (e: any) { setErr(friendly(e.message)); }
                      },
                    },
                  ],
                )
              }
            />
          )}
        </Card>
      ))}
    </View>
  );
}

// -------------------------------------------------------------- catalog --
function Catalog() {
  const c = useLoad<any>(() => api.admin.catalog());
  const [title, setTitle] = useState('');
  const [prompt, setPrompt] = useState('');
  const [category, setCategory] = useState('Communication');
  const [verification, setVerification] = useState('text');
  const [difficulty, setDifficulty] = useState(1);
  const [rarity, setRarity] = useState('NORMAL');
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);

  return (
    <View style={{ gap: 10 }}>
      <Card>
        <T v="title">Add a SNICK</T>
        <Field value={title} onChangeText={setTitle} placeholder="Title (e.g. 3-Word Vibe Check)" />
        <Field value={prompt} onChangeText={setPrompt} placeholder="Instruction" multiline
          style={{ minHeight: 80, textAlignVertical: 'top' }} />
        <Field value={category} onChangeText={setCategory} placeholder="Category" />
        <T v="caption" color={theme.muted} style={{ marginTop: 10 }}>Verification</T>
        <Row opts={['text', 'photo', 'partner']} value={verification} set={setVerification} />
        <T v="caption" color={theme.muted} style={{ marginTop: 10 }}>Difficulty</T>
        <Row opts={['1', '2', '3']} value={String(difficulty)} set={(v: string) => setDifficulty(+v)} />
        <T v="caption" color={theme.muted} style={{ marginTop: 10 }}>Rarity</T>
        <Row opts={['NORMAL', 'RARE', 'LEGENDARY']} value={rarity} set={setRarity} />
        <Err>{err}</Err>
        <Button title="Add SNICK" loading={busy}
          disabled={title.trim().length < 3 || prompt.trim().length < 5}
          onPress={async () => {
            setBusy(true); setErr('');
            try {
              await api.admin.catalogAdd({ title, prompt, category, difficulty, verification, rarity });
              setTitle(''); setPrompt('');
              await c.reload();
            } catch (e: any) { setErr(friendly(e.message)); } finally { setBusy(false); }
          }} />
      </Card>
      <Err>{c.err}</Err>
      <T v="caption" color={theme.muted}>{c.data?.items?.length ?? 0} SNICKS in catalog</T>
      {(c.data?.items || []).map((x: any) => (
        <Card key={x.id} style={{ padding: 14 }}>
          <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
            <T style={{ fontFamily: font.semibold, flex: 1 }}>{x.title}</T>
            <Pressable hitSlop={10} accessibilityLabel={`Delete ${x.title}`}
              onPress={() =>
                Alert.alert('Delete SNICK?', x.title, [
                  { text: 'Cancel', style: 'cancel' },
                  {
                    text: 'Delete', style: 'destructive',
                    onPress: async () => {
                      try { await api.admin.catalogDelete(x.id); await c.reload(); }
                      catch (e: any) {
                        setErr(String(e.message).includes('foreign key')
                          ? 'Ye SNICK pehle use ho chuka hai, delete nahi ho sakta.'
                          : friendly(e.message));
                      }
                    },
                  },
                ])}>
              <Ionicons name="trash-outline" size={18} color={theme.soft} />
            </Pressable>
          </View>
          <T v="caption" color={theme.muted}>{x.prompt}</T>
          <T v="caption" color={theme.accent} style={{ marginTop: 4 }}>
            {x.category} · {x.verification} · D{x.difficulty} · {x.rarity}
          </T>
        </Card>
      ))}
    </View>
  );
}

const Row = ({ opts, value, set }: any) => (
  <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 6 }}>
    {opts.map((o: string) => (
      <Chip key={o} label={o} selected={value === o} onPress={() => set(o)} />
    ))}
  </View>
);

// -------------------------------------------------------------- reports --
function Reports() {
  const r = useLoad<any>(() => api.admin.reports());
  const [err, setErr] = useState('');
  const act = async (id: string, a: 'remove' | 'restore' | 'dismiss') => {
    try { await api.admin.resolve(id, a); await r.reload(); }
    catch (e: any) { setErr(friendly(e.message)); }
  };
  return (
    <View style={{ gap: 10 }}>
      <Err>{r.err || err}</Err>
      {r.data && !r.data.items?.length && (
        <Card><T color={theme.muted}>No open reports. All clear.</T></Card>
      )}
      {(r.data?.items || []).map((x: any) => (
        <Card key={x.id} style={{ padding: 14 }}>
          <T style={{ fontFamily: font.semibold }}>{x.target_type} · {x.reason}</T>
          <T v="caption" color={theme.muted}>
            {x.target_id} · {new Date(x.created_at).toLocaleString()}
          </T>
          <View style={{ flexDirection: 'row', gap: 8 }}>
            <Button title="Remove" style={{ flex: 1 }} onPress={() => act(x.id, 'remove')} />
            <Button title="Dismiss" variant="outline" style={{ flex: 1 }}
              onPress={() => act(x.id, 'dismiss')} />
          </View>
        </Card>
      ))}
    </View>
  );
}

// ---------------------------------------------------------------- flags --
function Flags() {
  const f = useLoad<any>(() => api.admin.flags());
  const [key, setKey] = useState('');
  const [val, setVal] = useState('');
  const [err, setErr] = useState('');
  const set = async (k: string, v: string) => {
    try { await api.admin.setFlag(k, v); await f.reload(); }
    catch (e: any) { setErr(friendly(e.message)); }
  };
  const entries = Object.entries(f.data || {});
  return (
    <View style={{ gap: 10 }}>
      <Err>{f.err || err}</Err>
      {entries.map(([k, v]) => (
        <Card key={k} style={{ padding: 14, flexDirection: 'row', alignItems: 'center' }}>
          <View style={{ flex: 1 }}>
            <T style={{ fontFamily: font.semibold }}>{k}</T>
            <T v="caption" color={theme.muted}>{String(v)}</T>
          </View>
          {(v === 'true' || v === 'false') && (
            <Button title={v === 'true' ? 'Turn off' : 'Turn on'} variant="outline"
              style={{ marginTop: 0, paddingVertical: 8 }}
              onPress={() => set(k, v === 'true' ? 'false' : 'true')} />
          )}
        </Card>
      ))}
      <Card>
        <T v="title">Set a flag</T>
        <Field value={key} onChangeText={setKey} placeholder="key" autoCapitalize="none" />
        <Field value={val} onChangeText={setVal} placeholder="value (e.g. true)" autoCapitalize="none" />
        <Button title="Save flag" disabled={!key.trim()}
          onPress={async () => { await set(key.trim(), val.trim()); setKey(''); setVal(''); }} />
      </Card>
    </View>
  );
}
