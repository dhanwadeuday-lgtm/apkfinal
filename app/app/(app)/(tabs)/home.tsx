import React, { useCallback, useEffect, useState } from 'react';
import { View, Text, ScrollView, Pressable, RefreshControl } from 'react-native';
import { useRouter, useFocusEffect } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { api } from '../../../src/api';
import { useAuth } from '../../../src/auth';
import { T, Card, Field, Button, Err, friendly, MiniWordmark, RoundBtn, SectionTitle } from '../../../src/ui';
import { theme, font, brand, tint, softShadow } from '../../../src/theme';
import { countdown, pickToday, timeOf } from '../../../src/snicks';
import { useCelebrate, maybeDayIntro, celebrateNewlyVerified, celebrateConfirm, markCelebrated } from '../../../src/celebrate';
import { Emoji, Pop, Pulse, Wiggle, Float, Bounce, greeting } from '../../../src/fun';
import { snickEmoji } from '../../../src/pillars';
import { UpcomingLeagues } from '../../../src/upcoming';
import { CoupleAvatar } from '../../../src/avatars';
import { DIAMONDS } from '../../../src/levels';

const NOTIF: Record<string, [string, string]> = {
  SNICK_VERIFIED: ['🎉', 'SNICK verified — XP added!'],
  SNICK_STARTED: ['✨', 'Partner ne SNICK start kiya'],
  SNICK_AWAITING_CONFIRM: ['💌', 'Partner ne SNICK done mark kiya'],
  SNICK_CONFIRMED: ['💞', 'Partner ne confirm kar diya'],
  MILESTONE: ['💎', 'Naya milestone diamond unlock hua!'],
  SURPRISE_BONUS: ['🎁', 'Surprise Bonus XP mila!'],
};
const KIND_E: Record<string, string> = { anniversary: '💍', birthday: '🎂', date: '🌹', plan: '📌' };
const K_STREAK = 'snickylink.lastStreak';

function ago(ms: number) {
  const m = Math.max(1, Math.round((Date.now() - ms) / 60000));
  if (m < 60) return `${m}m ago`;
  const h = Math.round(m / 60);
  return h < 24 ? `${h}h ago` : `${Math.round(h / 24)}d ago`;
}
function daysUntil(iso: string) {
  const d = new Date(iso + 'T00:00:00');
  const t = new Date(); t.setHours(0, 0, 0, 0);
  return Math.round((d.getTime() - t.getTime()) / 86400000);
}

export default function Home() {
  const router = useRouter();
  const insets = useSafeAreaInsets();
  const { user, couple, refresh } = useAuth();
  const { celebrate } = useCelebrate();
  const [snicks, setSnicks] = useState<any[]>([]);
  const [verify, setVerify] = useState<any[]>([]);
  const [stats, setStats] = useState<any>(null);
  const [partner, setPartner] = useState('');
  const [unread, setUnread] = useState(0);
  const [dates, setDates] = useState<any[]>([]);
  const [notifs, setNotifs] = useState<any[]>([]);
  const [now, setNow] = useState(Date.now());
  const [busy, setBusy] = useState(false);
  const [confirming, setConfirming] = useState('');
  const [loadErr, setLoadErr] = useState('');
  const [flame, setFlame] = useState(0);

  const load = async () => {
    const [d, v, s, c, m, cal, n] = await Promise.allSettled([
      api.dailySnicks(), api.toVerify(), api.stats(), api.coupleStatus(),
      api.messages(0), api.calendar(), api.notifications(),
    ]);
    if (d.status === 'fulfilled') {
      const list = d.value.snicks || [];
      setSnicks(list);
      setLoadErr('');
      if (list.length) maybeDayIntro(celebrate, String(d.value.date), list.length);
      celebrateNewlyVerified(celebrate, list);
    } else setLoadErr(friendly(d.reason?.message || ''));
    if (v.status === 'fulfilled') setVerify(v.value.items || []);
    if (s.status === 'fulfilled') {
      setStats(s.value);
      // streak flame grows with a bounce when the streak goes up
      const cur = s.value?.currentStreak ?? 0;
      AsyncStorage.getItem(K_STREAK).then((p) => {
        if (p != null && cur > Number(p)) setFlame((x) => x + 1);
        AsyncStorage.setItem(K_STREAK, String(cur)).catch(() => {});
      }).catch(() => {});
    }
    if (c.status === 'fulfilled') setPartner(c.value.partner?.name || '');
    if (m.status === 'fulfilled')
      setUnread((m.value.items || []).filter((x: any) => x.sender_id !== user?.id && !x.read_at).length);
    if (cal.status === 'fulfilled')
      setDates((cal.value.items || [])
        .map((e: any) => ({ ...e, inDays: daysUntil(String(e.nextOccurrence)) }))
        .filter((e: any) => e.inDays >= 0 && e.inDays <= 30)
        .sort((a: any, b: any) => a.inDays - b.inDays).slice(0, 2));
    if (n.status === 'fulfilled') setNotifs((n.value.items || []).slice(0, 3));
  };

  useFocusEffect(useCallback(() => { load(); }, []));
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 30000);
    return () => clearInterval(t);
  }, []);

  const timed = snicks.filter((s) => !s.isMystery);
  const mine = pickToday(snicks.filter((s) => s.state !== 'SUBMITTED'));
  const done = timed.filter((s) => s.state === 'VERIFIED').length;
  const g = greeting();
  const me = user?.username || user?.name || 'You';
  const streak = stats?.currentStreak ?? 0;
  const diamonds = DIAMONDS.filter((m) => (stats?.snicksCompleted ?? 0) >= m).length;
  const anyOpenLeft = snicks.some((s) => ['ACTIVE', 'IN_PROGRESS', 'LOCKED'].includes(s.state) && !s.locked);
  const atRisk = streak > 0 && done === 0 && anyOpenLeft;

  const doConfirm = async (it: any) => {
    setConfirming(it.submissionId);
    try {
      const r = await api.confirm(it.submissionId);
      await markCelebrated([it.snickId]);
      api.track('snick_confirm', { period: it.period });
      celebrateConfirm(celebrate, r?.xp != null ? r : { xp: it.xp }, it.title,
        `${couple?.nickname || 'Hum dono'} — ${(stats?.snicksCompleted ?? 0) + 1} SNICKS together on SnickyLink 💞`);
      await load();
    } catch (e: any) {
      setLoadErr(friendly(e.message));
    } finally {
      setConfirming('');
    }
  };

  const hasNotes = unread > 0 || dates.length > 0 || notifs.length > 0;
  const light = theme.mode === 'light';

  return (
    <ScrollView
      style={{ flex: 1, backgroundColor: theme.bg }}
      contentContainerStyle={{ padding: 20, paddingTop: insets.top + 12, paddingBottom: 30 }}
      refreshControl={
        <RefreshControl refreshing={busy} tintColor={theme.accent}
          onRefresh={async () => { setBusy(true); await load(); setBusy(false); }} />
      }
    >
      {/* header: wordmark left, calendar + couple avatar right */}
      <View style={{ flexDirection: 'row', alignItems: 'center' }}>
        <MiniWordmark style={{ flex: 1 }} />
        <RoundBtn label="Calendar" dot={dates.length > 0} onPress={() => router.push('/(app)/calendar')}>
          <Emoji e="📅" size={20} />
        </RoundBtn>
        <Pressable onPress={() => router.push('/(app)/(tabs)/profile')} accessibilityLabel="Profile" style={{ marginLeft: 10 }}>
          <CoupleAvatar value={couple?.avatar} size={46} />
        </Pressable>
      </View>

      <Pop>
        <Text style={{ fontFamily: font.serifItalic, fontSize: 20, color: theme.muted, marginTop: 14, paddingRight: 6 }}>{g.text},{' '}</Text>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
          <Text numberOfLines={1} style={{ fontFamily: font.display, fontSize: 36, lineHeight: 46, color: theme.text, flexShrink: 1 }}>
            {me}!
          </Text>
          <Wiggle><Emoji e={g.e} size={30} /></Wiggle>
        </View>
        <T color={theme.muted}>Small steps. A stronger us. 💛</T>
        <View style={{ flexDirection: 'row', gap: 8, marginTop: 12, flexWrap: 'wrap' }}>
          <View style={chip()}>
            <Bounce trigger={flame}><Emoji e="🔥" size={13} /></Bounce>
            <Text style={chipText()}>{streak} day streak</Text>
          </View>
          <View style={chip()}><Emoji e="⭐" size={12} /><Text style={chipText()}>{(stats?.totalXp ?? 0).toLocaleString()} XP</Text></View>
          <View style={chip()}><Emoji e="💎" size={12} /><Text style={chipText()}>{diamonds} diamonds</Text></View>
        </View>
      </Pop>

      {/* hero: a little moment for you two */}
      <Pop delay={60}>
        <View style={{ marginTop: 18, borderRadius: 32, overflow: 'hidden', paddingVertical: 26, paddingHorizontal: 20,
          alignItems: 'center', backgroundColor: brand.wine, ...softShadow(2) }}>
          <View style={{ position: 'absolute', width: 150, height: 150, borderRadius: 75, top: -50, left: -50,
            backgroundColor: 'rgba(251,244,241,0.10)' }} />
          <View style={{ position: 'absolute', width: 170, height: 170, borderRadius: 85, bottom: -70, right: -50,
            backgroundColor: 'rgba(251,244,241,0.09)' }} />
          <Float dy={4}>
            <View style={{ padding: 6, borderRadius: 999, backgroundColor: 'rgba(251,244,241,0.9)' }}>
              <CoupleAvatar value={couple?.avatar} size={104} ring={false} />
            </View>
          </Float>
          <Text style={{ fontFamily: font.serifItalic, fontSize: 21, color: brand.blush, marginTop: 14, textAlign: 'center',
            alignSelf: 'stretch', paddingHorizontal: 6 }}>
            A little moment for you two.{' '}
          </Text>
          <Text style={{ fontFamily: font.serifBold, fontSize: 17, color: brand.blush, marginTop: 6 }}>
            {couple?.nickname || `${me}${partner ? ` & ${partner}` : ''}`}
          </Text>
        </View>
      </Pop>

      {couple && !couple.nickname && <NicknameCard onSaved={refresh} />}

      {/* loss framing, never guilt (Engagement 2.3) */}
      {atRisk && (
        <Pop delay={90}>
          <Card style={{ marginTop: 14, flexDirection: 'row', alignItems: 'center', gap: 12 }}>
            <Pulse><Emoji e="🔥" size={28} /></Pulse>
            <View style={{ flex: 1 }}>
              <T style={{ fontFamily: font.semibold }}>
                {streak}-din streak{diamonds ? ` aur ${diamonds} diamond${diamonds > 1 ? 's' : ''} risk mein hain` : ' risk mein hai'}
              </T>
              <T v="caption" color={theme.muted}>Aaj ka ek SNICK use bacha lega. Tum dono kar loge 💪</T>
            </View>
          </Card>
        </Pop>
      )}

      {/* today's snick row */}
      <Pop delay={110}>
        <Pressable
          onPress={() => (mine ? router.push(`/(app)/snick/${mine.id}`) : router.push('/(app)/(tabs)/snicks'))}
          accessibilityRole="button"
          style={({ pressed }) => ({
            marginTop: 14, borderRadius: 26, padding: 16, flexDirection: 'row', alignItems: 'center', gap: 14,
            backgroundColor: theme.surface, borderWidth: 1, borderColor: theme.cardBorder,
            transform: [{ scale: pressed ? 0.985 : 1 }], ...softShadow(1),
          })}>
          <View style={{ width: 54, height: 54, borderRadius: 27, alignItems: 'center', justifyContent: 'center',
            backgroundColor: tint.peachA(light ? 0.35 : 0.18) }}>
            <Pulse><Emoji e={mine ? (mine.state === 'LOCKED' ? '👀' : snickEmoji(mine)) : done >= 3 ? '🎁' : '💛'} size={26} /></Pulse>
          </View>
          <View style={{ flex: 1 }}>
            <Text style={{ fontFamily: font.display, fontSize: 19, color: theme.text }}>Today's Snick</Text>
            <Text numberOfLines={2} style={{ fontFamily: font.regular, fontSize: 13, color: theme.muted, marginTop: 2 }}>
              {loadErr && !snicks.length ? loadErr
                : !mine ? (done >= 3 ? 'Sab ho gaya! Mystery bonus check karo 🎁' : 'Agla SNICK jaldi aayega ⏰')
                : mine.state === 'LOCKED' ? `Tumhara ${timeOf(mine.windowStart)} wala SNICK ready ho raha hai 👀`
                : mine.state === 'IN_PROGRESS' ? `In progress · ${countdown(mine.windowEnd - now)} left`
                : mine.state === 'ACTIVE' ? `Open now · ${countdown(mine.windowEnd - now)} left — tap to reveal`
                : 'Tap to reveal your Snick'}
            </Text>
          </View>
          <View style={{ paddingHorizontal: 10, paddingVertical: 4, borderRadius: 999,
            backgroundColor: light ? 'rgba(107,43,60,0.08)' : 'rgba(232,185,156,0.14)' }}>
            <Text style={{ fontFamily: font.bold, fontSize: 12, color: theme.text }}>{done}/{timed.length || 3}</Text>
          </View>
          <Text style={{ fontSize: 20, color: theme.muted }}>›</Text>
        </Pressable>
      </Pop>

      {/* today's progress */}
      <Pop delay={150}>
        <Card style={{ marginTop: 14 }}>
          <View style={{ flexDirection: 'row', alignItems: 'center' }}>
            <Text style={{ flex: 1, fontFamily: font.bold, fontSize: 15, color: theme.text }}>Today's Progress</Text>
            <Text style={{ fontFamily: font.medium, fontSize: 12.5, color: theme.muted }}>{done}/{timed.length || 3} completed</Text>
          </View>
          <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8, marginTop: 14 }}>
            {[0, 1, 2].map((i) => (
              <View key={i} style={{ flex: 1, height: 12, borderRadius: 6,
                backgroundColor: i < done ? (light ? brand.wine : brand.peach)
                  : light ? 'rgba(107,43,60,0.08)' : 'rgba(232,185,156,0.14)' }} />
            ))}
            {done >= 3 ? <Wiggle deg={16}><Emoji e="🎁" size={24} /></Wiggle> : <Emoji e="🎁" size={22} style={{ opacity: 0.6 }} />}
          </View>
        </Card>
      </Pop>

      {/* to verify */}
      {verify.length > 0 && <SectionTitle title="To verify 💌" />}
      {verify.map((it) => (
        <Card key={it.submissionId} style={{ marginBottom: 12 }}>
          <View style={{ flexDirection: 'row', alignItems: 'center', gap: 12 }}>
            <Emoji e={snickEmoji({ category: it.category, pillar: it.pillar })} size={30} />
            <View style={{ flex: 1 }}>
              <T style={{ fontFamily: font.semibold }} numberOfLines={1}>{it.title}</T>
              <T v="caption" color={theme.muted} numberOfLines={2}>
                {partner || 'Partner'} ne done mark kiya{it.hasPhoto ? ' · 📸 photo' : it.text ? ` · “${it.text}”` : ''}
                {it.period !== 'DAY' ? (it.period === 'WEEK' ? ' · weekly' : ' · monthly') : ''}
              </T>
            </View>
          </View>
          <View style={{ flexDirection: 'row', gap: 10, marginTop: 12 }}>
            <Pressable onPress={() => router.push(`/(app)/snick/${it.snickId}`)} style={({ pressed }) => ({
              flex: 1, height: 44, borderRadius: 999, alignItems: 'center', justifyContent: 'center',
              borderWidth: 1.2, borderColor: theme.accent, opacity: pressed ? 0.7 : 1 })}>
              <Text style={{ fontFamily: font.semibold, color: theme.accent }}>View</Text>
            </Pressable>
            <Pressable onPress={() => doConfirm(it)} disabled={!!confirming} style={({ pressed }) => ({
              flex: 1.4, height: 44, borderRadius: 999, alignItems: 'center', justifyContent: 'center',
              backgroundColor: theme.primary, opacity: confirming ? 0.6 : pressed ? 0.85 : 1 })}>
              <Text style={{ fontFamily: font.semibold, color: theme.onPrimary }}>
                {confirming === it.submissionId ? 'Confirming…' : `Confirm · +${it.xp} XP`}
              </Text>
            </Pressable>
          </View>
        </Card>
      ))}

      {/* notifications */}
      <SectionTitle title="Notifications" action={notifs.length ? 'See all' : ''}
        onAction={() => router.push('/(app)/notifications')} />
      {!hasNotes && (
        <Card><T color={theme.muted}>No updates yet — your partner's Snicks and memories will show here. 💛</T></Card>
      )}
      {unread > 0 && (
        <Note e="💬" title={`${unread} new message${unread > 1 ? 's' : ''}`} sub={partner ? `from ${partner}` : 'in your chat'}
          onPress={() => router.push('/(app)/(tabs)/chat')} ring />
      )}
      {dates.map((e) => (
        <Note key={e.id} e={KIND_E[e.kind] || '📅'} title={e.title}
          sub={e.inDays === 0 ? 'Today! 🎉' : e.inDays === 1 ? 'Tomorrow' : `In ${e.inDays} days`}
          onPress={() => router.push('/(app)/calendar')} />
      ))}
      {notifs.map((n) => {
        const [e, title] = NOTIF[n.kind] || ['✨', 'Something new'];
        return <Note key={n.id} e={e} title={title} sub={ago(Number(n.created_at))} dot={!n.read} ring={!n.read}
          onPress={() => router.push('/(app)/notifications')} />;
      })}

      {/* upcoming league */}
      <SectionTitle title="Upcoming league" action="Leaderboard" onAction={() => router.push('/(app)/(tabs)/community')} />
      <UpcomingLeagues compact onOpen={() => router.push('/(app)/(tabs)/community')} />
    </ScrollView>
  );
}

const chip = (): any => ({
  flexDirection: 'row', alignItems: 'center', gap: 5, paddingHorizontal: 11, paddingVertical: 6,
  borderRadius: 999, backgroundColor: theme.surface, borderWidth: 1, borderColor: theme.line,
});
const chipText = (): any => ({ fontFamily: font.semibold, fontSize: 11.5, color: theme.text });

const Note = ({ e, title, sub, onPress, dot, ring }: any) => (
  <Card style={{ flexDirection: 'row', alignItems: 'center', gap: 12, marginBottom: 10 }} onPress={onPress}>
    {/* partner notification: bell-like wiggle on new items */}
    {ring ? <Wiggle deg={14}><Emoji e={e} size={26} /></Wiggle> : <Emoji e={e} size={26} />}
    <View style={{ flex: 1 }}>
      <T style={{ fontFamily: font.semibold }} numberOfLines={1}>{title}</T>
      <T v="caption" color={theme.muted}>{sub}</T>
    </View>
    {dot ? <View style={{ width: 8, height: 8, borderRadius: 4, backgroundColor: theme.accent }} />
      : <Text style={{ fontSize: 18, color: theme.muted }}>›</Text>}
  </Card>
);

function NicknameCard({ onSaved }: any) {
  const [name, setName] = useState('');
  const [err, setErr] = useState('');
  const [loading, setLoading] = useState(false);
  return (
    <Card style={{ marginTop: 16 }}>
      <T style={{ fontFamily: font.semibold, fontSize: 17 }}>💑 Name your team</T>
      <T color={theme.muted} style={{ marginTop: 2 }}>Profile aur leaderboards pe yahi naam dikhega.</T>
      <Field value={name} onChangeText={setName} placeholder="e.g. Chai & Chaos" maxLength={24} />
      <Err>{err}</Err>
      <Button title="Save name" loading={loading} disabled={name.trim().length < 2}
        onPress={async () => {
          setErr(''); setLoading(true);
          try { await api.updateCouple({ nickname: name }); await onSaved(); }
          catch (e: any) { setErr(friendly(e.message)); } finally { setLoading(false); }
        }} />
    </Card>
  );
}
