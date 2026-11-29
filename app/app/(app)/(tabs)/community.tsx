import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  View, Text, ScrollView, Pressable, RefreshControl, Image, TextInput, Switch, Alert, Animated, Easing,
} from 'react-native';
import { useFocusEffect } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import * as ImagePicker from 'expo-image-picker';
import { api } from '../../../src/api';
import { useAuth } from '../../../src/auth';
import { T, Card, Field, Button, Err, friendly, PageHeader, Segmented } from '../../../src/ui';
import { theme, font, brand, tint } from '../../../src/theme';
import { Emoji, Pop, Wiggle } from '../../../src/fun';
import { CoupleAvatar } from '../../../src/avatars';
import { useMediaSource } from '../../../src/media';
import { UpcomingLeagues } from '../../../src/upcoming';

const REACTIONS = ['💗', '🔥', '😂', '💎'];
const MEDAL = ['🥇', '🥈', '🥉'];

function ago(ms: number) {
  const m = Math.max(1, Math.round((Date.now() - ms) / 60000));
  if (m < 60) return `${m}m`;
  const h = Math.round(m / 60);
  return h < 24 ? `${h}h` : `${Math.round(h / 24)}d`;
}

export default function Community() {
  const insets = useSafeAreaInsets();
  const [view, setView] = useState<'feed' | 'board'>('feed');
  const [busy, setBusy] = useState(false);
  const [reload, setReload] = useState(0);

  return (
    <ScrollView
      style={{ flex: 1, backgroundColor: theme.bg }}
      contentContainerStyle={{ padding: 20, paddingTop: insets.top + 14, paddingBottom: 36 }}
      keyboardShouldPersistTaps="handled"
      refreshControl={<RefreshControl refreshing={busy} tintColor={theme.accent}
        onRefresh={() => { setBusy(true); setReload((x) => x + 1); setTimeout(() => setBusy(false), 600); }} />}
    >
      <PageHeader title="Community" e="👫" sub="Real couples. Real moments. Real love. 💛" />
      <View style={{ marginTop: 18 }}>
        <Segmented value={view} onChange={(v: any) => setView(v)}
          options={[{ value: 'feed', label: '💬 Feed' }, { value: 'board', label: '🏆 Leaderboard' }]} />
      </View>

      {view === 'feed' ? <Feed reload={reload} /> : <Board reload={reload} />}
      <UpcomingLeagues onOpen={() => setView('board')} />
    </ScrollView>
  );
}

// ------------------------------------------------------------------ feed --
function Feed({ reload }: { reload: number }) {
  const { couple } = useAuth();
  const [scope, setScope] = useState<'all' | 'ours'>('all');
  const [items, setItems] = useState<any[] | null>(null);
  const [body, setBody] = useState('');
  const [photo, setPhoto] = useState<string | null>(null);
  const [isPublic, setIsPublic] = useState(true);
  const [err, setErr] = useState('');
  const [posting, setPosting] = useState(false);

  const load = () =>
    (scope === 'all' ? api.feed() : api.ourWall())
      .then((r) => setItems(r.items || []))
      .catch((e) => { setItems([]); setErr(friendly(e.message)); });
  useFocusEffect(useCallback(() => { load(); }, [scope, reload]));

  const pick = async () => {
    const r = await ImagePicker.launchImageLibraryAsync({ quality: 0.7, mediaTypes: ['images'] as any });
    if (!r.canceled && r.assets?.[0]) setPhoto(r.assets[0].uri);
  };

  const post = async () => {
    setErr(''); setPosting(true);
    try {
      let mediaId: string | undefined;
      if (photo) mediaId = (await api.uploadPhoto(photo)).mediaId;
      await api.createPost({ body: body.trim(), visibility: isPublic ? 'COMMUNITY' : 'PRIVATE_COUPLE', mediaId });
      setBody(''); setPhoto(null);
      load();
    } catch (e: any) {
      setErr(friendly(e.message));
    } finally {
      setPosting(false);
    }
  };

  return (
    <>
      {/* composer */}
      <Card style={{ marginTop: 16 }}>
        <View style={{ flexDirection: 'row', gap: 12 }}>
          <CoupleAvatar value={couple?.avatar} size={42} ring={false} />
          <TextInput
            value={body}
            onChangeText={setBody}
            placeholder="Share a little moment…"
            placeholderTextColor={theme.muted}
            multiline
            maxLength={500}
            style={{ flex: 1, minHeight: 44, fontFamily: font.regular, fontSize: 15, color: theme.text,
              textAlignVertical: 'top', paddingTop: 10 }}
          />
        </View>
        {photo && (
          <View style={{ marginTop: 10 }}>
            <Image source={{ uri: photo }} style={{ width: '100%', height: 180, borderRadius: 16 }} />
            <Pressable onPress={() => setPhoto(null)} hitSlop={8}
              style={{ position: 'absolute', top: 8, right: 8, width: 30, height: 30, borderRadius: 15,
                backgroundColor: tint.inkA(0.6), alignItems: 'center', justifyContent: 'center' }}>
              <Text style={{ color: brand.blush, fontSize: 14 }}>✕</Text>
            </Pressable>
          </View>
        )}
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8, marginTop: 12 }}>
          <Pill e="📷" label="Photo" onPress={pick} />
          <Pill e={isPublic ? '🌍' : '🔒'} label={isPublic ? 'Public' : 'Just us'} onPress={() => setIsPublic(!isPublic)} />
          <View style={{ flex: 1 }} />
          <Pressable onPress={post} disabled={posting || (!body.trim() && !photo)}
            style={({ pressed }) => ({
              paddingHorizontal: 18, height: 38, borderRadius: 19, alignItems: 'center', justifyContent: 'center',
              backgroundColor: theme.primary, opacity: posting || (!body.trim() && !photo) ? 0.45 : pressed ? 0.85 : 1,
            })}>
            <Text style={{ fontFamily: font.semibold, color: theme.onPrimary }}>{posting ? 'Posting…' : 'Post'}</Text>
          </Pressable>
        </View>
        <Err>{err}</Err>
      </Card>

      {/* everyone / ours */}
      <View style={{ flexDirection: 'row', gap: 8, marginTop: 18, marginBottom: 6 }}>
        {(['all', 'ours'] as const).map((s) => (
          <Pressable key={s} onPress={() => setScope(s)}
            style={{ paddingHorizontal: 14, height: 34, borderRadius: 17, justifyContent: 'center',
              backgroundColor: scope === s ? tint.peachA(theme.mode === 'light' ? 0.45 : 0.22) : 'transparent',
              borderWidth: 1, borderColor: scope === s ? 'transparent' : theme.line }}>
            <Text style={{ fontFamily: font.medium, fontSize: 13, color: theme.text }}>
              {s === 'all' ? '🌍 Everyone' : '💑 Our posts'}
            </Text>
          </Pressable>
        ))}
      </View>

      {items == null ? null : items.length === 0 ? (
        <Card style={{ alignItems: 'center', marginTop: 8 }}>
          <Emoji e="🌸" size={34} />
          <T color={theme.muted} style={{ textAlign: 'center', marginTop: 6 }}>
            Abhi yahan kuch nahi hai — pehla moment aap share karo ✨
          </T>
        </Card>
      ) : items.map((p, i) => <Post key={p.id} p={p} delay={i * 50} onChange={load} />)}
    </>
  );
}

const Pill = ({ e, label, onPress }: any) => (
  <Pressable onPress={onPress} style={({ pressed }) => ({
    flexDirection: 'row', alignItems: 'center', gap: 5, paddingHorizontal: 12, height: 34, borderRadius: 17,
    borderWidth: 1, borderColor: theme.line, opacity: pressed ? 0.7 : 1 })}>
    <Emoji e={e} size={14} />
    <Text style={{ fontFamily: font.medium, fontSize: 12.5, color: theme.text }}>{label}</Text>
  </Pressable>
);

function PostPhoto({ id }: { id: string }) {
  const src = useMediaSource(id);
  return src
    ? <Image source={{ uri: src }} style={{ width: '100%', aspectRatio: 1.1, borderRadius: 18, marginTop: 10 }} />
    : <View style={{ width: '100%', aspectRatio: 1.1, borderRadius: 18, marginTop: 10, backgroundColor: tint.peachA(0.2) }} />;
}

function Post({ p, delay, onChange }: any) {
  const total = (p.reactions || []).reduce((a: number, r: any) => a + r.n, 0);
  const count = (e: string) => (p.reactions || []).find((r: any) => r.emoji === e)?.n || 0;
  const [floaters, setFloaters] = useState<{ id: number; e: string }[]>([]);
  const more = () => {
    if (p.isMine) {
      Alert.alert('Delete post?', 'Ye post hamesha ke liye hat jayegi.', [
        { text: 'Cancel', style: 'cancel' },
        { text: 'Delete', style: 'destructive', onPress: async () => { await api.deletePost(p.id).catch(() => {}); onChange(); } },
      ]);
    } else {
      Alert.alert('Report post?', 'Hamari team ise check karegi.', [
        { text: 'Cancel', style: 'cancel' },
        { text: 'Report', onPress: () => api.report({ targetType: 'post', targetId: p.id, reason: 'user_report' }).catch(() => {}) },
      ]);
    }
  };
  return (
    <Pop delay={delay}>
      <Card style={{ marginTop: 12 }}>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10 }}>
          <CoupleAvatar value={p.avatar} size={40} ring={false} />
          <View style={{ flex: 1 }}>
            <Text style={{ fontFamily: font.semibold, fontSize: 14.5, color: theme.text }} numberOfLines={1}>
              {p.isMine ? 'You two' : p.coupleName}
            </Text>
            <Text style={{ fontFamily: font.regular, fontSize: 11.5, color: theme.muted }}>
              {ago(p.created_at)} · {p.visibility === 'COMMUNITY' ? '🌍 Public' : '🔒 Just us'}
            </Text>
          </View>
          <Pressable onPress={more} hitSlop={10} accessibilityLabel="More">
            <Text style={{ fontSize: 18, color: theme.muted }}>⋯</Text>
          </Pressable>
        </View>
        {!!p.body && (
          <Text style={{ fontFamily: font.regular, fontSize: 15, lineHeight: 22, color: theme.text, marginTop: 10 }}>
            {p.body}
          </Text>
        )}
        {!!p.media_id && <PostPhoto id={p.media_id} />}
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8, marginTop: 12 }}>
          {REACTIONS.map((e) => {
            const on = p.myReaction === e;
            const n = count(e);
            return (
              <Pressable key={e}
                onPress={async () => {
                  if (!on) setFloaters((f) => [...f.slice(-4), { id: Date.now(), e }]);
                  await api.reactToPost(p.id, on ? null : e).catch(() => {}); onChange();
                }}
                style={({ pressed }) => ({
                  flexDirection: 'row', alignItems: 'center', gap: 4, paddingHorizontal: 10, height: 32,
                  borderRadius: 16, backgroundColor: on ? tint.peachA(theme.mode === 'light' ? 0.5 : 0.25) : 'transparent',
                  borderWidth: 1, borderColor: on ? 'transparent' : theme.line, transform: [{ scale: pressed ? 1.15 : 1 }],
                })}>
                <Text style={{ fontSize: 15 }}>{e}</Text>
                {n > 0 && <Text style={{ fontFamily: font.medium, fontSize: 12, color: theme.text }}>{n}</Text>}
              </Pressable>
            );
          })}
          <View style={{ flex: 1 }} />
          {total > 0 && <Text style={{ fontFamily: font.regular, fontSize: 12, color: theme.muted }}>{total} ❤</Text>}
          {floaters.map((f, k) => <FloatUp key={f.id} e={f.e} x={20 + k * 14} />)}
        </View>
      </Card>
    </Pop>
  );
}

// ------------------------------------------------------------ leaderboard --
function Board({ reload }: { reload: number }) {
  const { couple, refresh } = useAuth();
  const [scope, setScope] = useState<'local' | 'global'>('global');
  const [win, setWin] = useState<'weekly' | 'monthly' | 'alltime'>('weekly');
  const [data, setData] = useState<any>(null);
  const [city, setCity] = useState('');
  const [err, setErr] = useState('');
  const [saving, setSaving] = useState(false);

  const load = () => api.leagues(win, scope).then((d) => { setData(d); setErr(''); })
    .catch((e) => setErr(friendly(e.message)));
  useFocusEffect(useCallback(() => { load(); }, [scope, win, reload]));

  const entries: any[] = data?.entries || [];
  const top = entries.slice(0, 3);
  const rest = entries.slice(3);
  const podium = [top[1], top[0], top[2]];
  const me = data?.me;
  const isPublic = couple?.leagueVisibility === 'public';

  return (
    <>
      <View style={{ flexDirection: 'row', marginTop: 16, padding: 4, borderRadius: 18,
        borderWidth: 1, borderColor: theme.line }}>
        {(['local', 'global'] as const).map((s) => {
          const on = scope === s;
          return (
            <Pressable key={s} onPress={() => setScope(s)} style={{ flex: 1, height: 40, borderRadius: 14,
              alignItems: 'center', justifyContent: 'center', backgroundColor: on ? theme.primary : 'transparent' }}>
              <Text style={{ fontFamily: font.semibold, fontSize: 13.5, color: on ? theme.onPrimary : theme.muted }}>
                {s === 'local' ? `📍 Local${data?.city && scope === 'local' ? ` · ${data.city}` : ''}` : '🌍 Global'}
              </Text>
            </Pressable>
          );
        })}
      </View>
      <View style={{ flexDirection: 'row', gap: 8, marginTop: 10 }}>
        {([['weekly', 'This week'], ['monthly', 'This month'], ['alltime', 'All time']] as const).map(([k, l]) => (
          <Pressable key={k} onPress={() => setWin(k)} style={{ paddingHorizontal: 12, height: 32, borderRadius: 16,
            justifyContent: 'center', borderWidth: 1, borderColor: win === k ? theme.accent : theme.line }}>
            <Text style={{ fontFamily: font.medium, fontSize: 12, color: win === k ? theme.accent : theme.muted }}>{l}</Text>
          </Pressable>
        ))}
      </View>

      {!!err && <T color={theme.muted} style={{ marginTop: 12 }}>{err}</T>}

      {data?.needCity ? (
        <Card style={{ marginTop: 16 }}>
          <T style={{ fontFamily: font.semibold, fontSize: 16 }}>📍 Aap kis shehar me ho?</T>
          <T v="caption" color={theme.muted} style={{ marginTop: 2 }}>
            Local leaderboard me aapke shehar ke couples dikhenge.
          </T>
          <Field value={city} onChangeText={setCity} placeholder="e.g. Pune" maxLength={40} />
          <Button title="Save city" loading={saving} disabled={city.trim().length < 2}
            onPress={async () => {
              setSaving(true);
              try { await api.updateCouple({ city: city.trim() }); await refresh(); load(); }
              catch (e: any) { setErr(friendly(e.message)); } finally { setSaving(false); }
            }} />
        </Card>
      ) : (
        <>
          {top.length > 0 && (
            <View style={{ flexDirection: 'row', alignItems: 'flex-end', gap: 10, marginTop: 22 }}>
              {podium.map((e, i) => {
                if (!e) return <View key={`x${i}`} style={{ flex: 1 }} />;
                const first = e.rank === 1;
                return (
                  <Pop key={e.rank} delay={first ? 220 : e.rank === 2 ? 100 : 340} style={{ flex: 1 }}>
                    <View style={{ alignItems: 'center' }}>
                      {first ? <Wiggle deg={8}><Emoji e="👑" size={26} /></Wiggle> : <Emoji e={MEDAL[e.rank - 1]} size={22} />}
                      <View style={{ marginTop: 4 }}>
                        <CoupleAvatar value={e.avatar} size={first ? 66 : 54} />
                      </View>
                      <View style={{ width: '100%', height: first ? 120 : e.rank === 2 ? 98 : 86, marginTop: 8,
                        borderTopLeftRadius: 16, borderTopRightRadius: 16, padding: 8, alignItems: 'center',
                        backgroundColor: first ? tint.peachA(theme.mode === 'light' ? 0.18 : 0.1) : theme.surface,
                        borderWidth: first || e.isMe ? 1.5 : 1, borderColor: first || e.isMe ? theme.accent : theme.line }}>
                        <Text numberOfLines={2} style={{ fontFamily: font.semibold, fontSize: 12.5, color: theme.text, textAlign: 'center' }}>
                          {e.name}{e.isMe ? ' (you)' : ''}
                        </Text>
                        <Text style={{ fontFamily: font.serifBold, fontSize: first ? 19 : 16, color: theme.xp, marginTop: 4 }}>
                          {e.xp} XP
                        </Text>
                      </View>
                    </View>
                  </Pop>
                );
              })}
            </View>
          )}
          {rest.length > 0 && (
            <Card style={{ paddingVertical: 4 }}>
              {rest.map((e, i) => (
                <View key={`${e.rank}-${e.name}`} style={{ flexDirection: 'row', alignItems: 'center', gap: 10,
                  paddingVertical: 10, borderBottomWidth: i < rest.length - 1 ? 1 : 0, borderBottomColor: theme.line,
                  backgroundColor: e.isMe ? tint.peachA(0.16) : 'transparent', borderRadius: 10 }}>
                  <Text style={{ width: 26, fontFamily: font.semibold, color: theme.muted, textAlign: 'center' }}>{e.rank}</Text>
                  <CoupleAvatar value={e.avatar} size={36} ring={false} />
                  <View style={{ flex: 1 }}>
                    <Text style={{ fontFamily: font.semibold, color: theme.text }} numberOfLines={1}>
                      {e.name}{e.isMe ? ' (you)' : ''}
                    </Text>
                    <Text style={{ fontFamily: font.regular, fontSize: 11.5, color: theme.muted }}>🔥 {e.streak} days</Text>
                  </View>
                  <Text style={{ fontFamily: font.semibold, color: theme.xp }}>{e.xp} XP</Text>
                </View>
              ))}
            </Card>
          )}
          {data && entries.length <= 1 && (
            <Card style={{ marginTop: 14, alignItems: 'center' }}>
              <Emoji e="🌱" size={30} />
              <T color={theme.muted} style={{ textAlign: 'center', marginTop: 4 }}>
                {scope === 'local' ? 'Aapke shehar me abhi zyada couples nahi hain.' : 'League abhi shuru ho rahi hai.'} Jaldi aur aayenge ✨
              </T>
            </Card>
          )}
          {me && (
            <Card strong style={{ marginTop: 14, flexDirection: 'row', alignItems: 'center', gap: 12 }}>
              <CoupleAvatar value={me.avatar} size={44} />
              <View style={{ flex: 1 }}>
                <T v="caption" color={theme.muted}>Your couple</T>
                <T style={{ fontFamily: font.semibold, fontSize: 16 }}>{me.name}</T>
              </View>
              <View style={{ alignItems: 'flex-end' }}>
                <Text style={{ fontFamily: font.serifBold, fontSize: 24, color: theme.accent }}>#{me.rank}</Text>
                <T v="caption" color={theme.muted}>{me.xp} XP</T>
              </View>
            </Card>
          )}
          <Card style={{ marginTop: 12, flexDirection: 'row', alignItems: 'center' }}>
            <View style={{ flex: 1, paddingRight: 10 }}>
              <T style={{ fontFamily: font.medium }}>Show us on leaderboards</T>
              <T v="caption" color={theme.muted}>Sirf couple nickname dikhega.</T>
            </View>
            <Switch value={isPublic} trackColor={{ true: theme.primary, false: theme.line }} thumbColor={brand.blush}
              onValueChange={async (v) => {
                await api.updateCouple({ leagueVisibility: v ? 'public' : 'private' }).catch(() => {});
                await refresh(); load();
              }} />
          </Card>
        </>
      )}
    </>
  );
}

// Reactions float up one by one (Emotional Design 13).
function FloatUp({ e, x }: { e: string; x: number }) {
  const v = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    Animated.timing(v, { toValue: 1, duration: 1100, easing: Easing.out(Easing.quad), useNativeDriver: true }).start();
  }, []);
  return (
    <Animated.Text pointerEvents="none" style={{
      position: 'absolute', left: x, bottom: 10, fontSize: 22,
      opacity: v.interpolate({ inputRange: [0, 0.2, 1], outputRange: [0, 1, 0] }),
      transform: [{ translateY: v.interpolate({ inputRange: [0, 1], outputRange: [0, -90] }) },
        { scale: v.interpolate({ inputRange: [0, 0.3, 1], outputRange: [0.6, 1.25, 1] }) }],
    }}>{e}</Animated.Text>
  );
}
