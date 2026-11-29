import React, { useCallback, useState } from 'react';
import { View, Text, ScrollView, Pressable, Switch, Share } from 'react-native';
import { useFocusEffect, useRouter } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { api } from '../../../src/api';
import { useAuth } from '../../../src/auth';
import { usePrefs } from '../../../src/prefs';
import {
  T, Card, Chip, Segmented, Field, Button, Err, friendly, PageHeader, RoundBtn, SectionTitle, RowCard,
} from '../../../src/ui';
import { theme, font, brand, tint, softShadow } from '../../../src/theme';
import { GENDERS, STATUSES } from '../../../src/options';
import { Emoji, Pop, Float } from '../../../src/fun';
import { CoupleAvatar, CoupleTile, AvatarPicker, PRESETS } from '../../../src/avatars';
import { levelFor, DIAMONDS } from '../../../src/levels';
import { PILLARS, pillarStep, LIFE_STAGES } from '../../../src/pillars';

export default function Profile() {
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const { signOut, user, couple, refresh } = useAuth();
  const { themePref, setThemePref, setIntroSeen } = usePrefs();
  const [stats, setStats] = useState<any>(null);
  const [partner, setPartner] = useState<any>(null);
  const [rank, setRank] = useState<number | null>(null);
  const [pillars, setPillars] = useState<any[]>([]);
  const [nick, setNick] = useState('');
  const [city, setCity] = useState('');
  const [picker, setPicker] = useState(false);
  const [editing, setEditing] = useState(false);
  const [err, setErr] = useState('');
  const [saving, setSaving] = useState('');

  useFocusEffect(useCallback(() => {
    api.stats().then(setStats).catch(() => {});
    api.coupleStatus().then((s) => setPartner(s.partner)).catch(() => {});
    api.leagues('alltime', couple?.city ? 'local' : 'global').then((l) => setRank(l?.me?.rank ?? null)).catch(() => {});
    api.pillarProgress().then((r) => setPillars(r?.pillars || [])).catch(() => {});
    setNick(couple?.nickname || '');
    setCity(couple?.city || '');
  }, [couple?.nickname, couple?.city]));

  const save = async (key: string, fn: () => Promise<any>) => {
    setErr(''); setSaving(key);
    try { await fn(); await refresh(); }
    catch (e: any) { setErr(friendly(e.message)); }
    finally { setSaving(''); }
  };

  const me = user?.username || user?.name || 'You';
  const xp = stats?.totalXp ?? 0;
  const done = stats?.snicksCompleted ?? 0;
  const lv = levelFor(xp);
  const isPublic = couple?.leagueVisibility === 'public';
  const light = theme.mode === 'light';
  const accent = light ? brand.wine : brand.peach;
  const team = couple?.nickname || `${me}${partner ? ` & ${partner.name}` : ''}`;
  const stages: string[] = couple?.lifeStages || [];
  const story = `${team} — ${done} SNICKS together, ${lv.level.name} ${lv.level.e}, ${stats?.longestStreak ?? 0}-day best streak. Little tasks, real connection 💞 #SnickyLink`;

  const ACH = [
    { e: '🌱', name: 'First Sprout', on: done >= 1 },
    { e: '🔗', name: 'Linked', on: couple?.state === 'ACTIVE' },
    { e: '🔥', name: 'Seven Days', on: (stats?.longestStreak ?? 0) >= 7 },
    { e: '💎', name: 'First Diamond', on: done >= 25 },
    { e: '🌙', name: 'Month Strong', on: (stats?.longestStreak ?? 0) >= 30 },
    { e: '🌌', name: 'Celestial', on: xp >= 4000 },
  ];

  return (
    <ScrollView
      style={{ flex: 1, backgroundColor: theme.bg }}
      contentContainerStyle={{ padding: 20, paddingTop: insets.top + 12, paddingBottom: 40 }}
      keyboardShouldPersistTaps="handled"
    >
      <PageHeader title="Profile" e="💗" sub="Our space, our story."
        right={<RoundBtn label="Settings" onPress={() => setEditing((x) => !x)}><Emoji e="⚙️" size={20} /></RoundBtn>} />

      {/* identity row */}
      <Pop delay={40}>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 16, marginTop: 20 }}>
          <Pressable onPress={() => setPicker(true)} accessibilityRole="button" accessibilityLabel="Change couple picture">
            <Float dy={3}><CoupleAvatar value={couple?.avatar} size={92} /></Float>
          </Pressable>
          <View style={{ flex: 1 }}>
            <Text numberOfLines={1} style={{ fontFamily: font.display, fontSize: 24, color: theme.text }}>{team}</Text>
            <Text style={{ fontFamily: font.regular, fontSize: 13, color: theme.muted, marginTop: 2 }}>
              💗 {me}{partner ? ` & ${partner.name}` : ''}
            </Text>
            <Pressable onPress={() => setEditing((x) => !x)} accessibilityRole="button"
              style={({ pressed }) => ({ alignSelf: 'flex-start', marginTop: 10, flexDirection: 'row', alignItems: 'center', gap: 6,
                paddingHorizontal: 14, paddingVertical: 8, borderRadius: 999, backgroundColor: theme.surface,
                borderWidth: 1, borderColor: theme.line, opacity: pressed ? 0.7 : 1 })}>
              <Emoji e="✏️" size={13} />
              <Text style={{ fontFamily: font.semibold, fontSize: 13, color: theme.text }}>{editing ? 'Done' : 'Edit Profile'}</Text>
            </Pressable>
          </View>
        </View>
      </Pop>

      {/* edit profile */}
      {editing && (
        <Pop>
          <Card style={{ marginTop: 16 }}>
            <T style={{ fontFamily: font.semibold }}>💞 Team name</T>
            <Field value={nick} onChangeText={setNick} placeholder="e.g. Chai & Chaos" maxLength={24} />
            <Button title="Save team name" variant="outline" loading={saving === 'nick'}
              disabled={nick.trim().length < 2 || nick.trim() === couple?.nickname}
              onPress={() => save('nick', () => api.updateCouple({ nickname: nick }))} />
            <T style={{ fontFamily: font.semibold, marginTop: 18 }}>📍 Our city</T>
            <T v="caption" color={theme.muted}>Local leaderboard ke liye (optional).</T>
            <Field value={city} onChangeText={setCity} placeholder="e.g. Pune" maxLength={40} />
            <Button title="Save city" variant="outline" loading={saving === 'city'}
              disabled={city.trim().length < 2 || city.trim() === couple?.city}
              onPress={() => save('city', () => api.updateCouple({ city: city.trim() }))} />
            <T v="caption" color={theme.muted} style={{ marginTop: 18 }}>Gender — sirf personalisation ke liye</T>
            <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 8 }}>
              {GENDERS.map((g) => (
                <Chip key={g.value} label={g.label} selected={user?.gender === g.value}
                  onPress={() => save('g', () => api.updateProfile({ gender: g.value }))} />
              ))}
            </View>
            <T v="caption" color={theme.muted} style={{ marginTop: 16 }}>Relationship status</T>
            <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 8 }}>
              {STATUSES.map((g) => (
                <Chip key={g.value} label={g.label} selected={user?.relationshipStatus === g.value}
                  onPress={() => save('s', () => api.updateProfile({ relationshipStatus: g.value }))} />
              ))}
            </View>
          </Card>
        </Pop>
      )}

      {/* couple photo */}
      <Card style={{ marginTop: 18 }}>
        <Text style={{ fontFamily: font.bold, fontSize: 15, color: theme.text }}>Couple photo</Text>
        <ScrollView horizontal showsHorizontalScrollIndicator={false} style={{ marginTop: 12 }}
          contentContainerStyle={{ gap: 12, paddingRight: 4 }}>
          {PRESETS.map((p, i) => {
            const v = `preset:${i + 1}`;
            const on = couple?.avatar === v || (!couple?.avatar && i === 0);
            return (
              <Pressable key={v} accessibilityLabel={p.name} disabled={!!saving}
                onPress={() => save('av', () => api.updateCouple({ avatar: v }))}
                style={({ pressed }) => ({ padding: 3, borderRadius: 26, borderWidth: 2,
                  borderColor: on ? accent : 'transparent', transform: [{ scale: pressed ? 0.95 : 1 }] })}>
                <CoupleTile preset={i + 1} w={78} h={92} />
              </Pressable>
            );
          })}
          <Pressable onPress={() => setPicker(true)} accessibilityLabel="Use our own photo"
            style={{ width: 80, height: 90, borderRadius: 24, borderWidth: 1.5, borderStyle: 'dashed', borderColor: theme.line,
              alignItems: 'center', justifyContent: 'center' }}>
            <Emoji e="📷" size={22} />
            <Text style={{ fontFamily: font.medium, fontSize: 11, color: theme.muted, marginTop: 2 }}>Own photo</Text>
          </Pressable>
        </ScrollView>
      </Card>

      {/* stats */}
      <Pop delay={100}>
        <View style={{ flexDirection: 'row', marginTop: 16, borderRadius: 26, backgroundColor: theme.surface,
          borderWidth: 1, borderColor: theme.cardBorder, ...softShadow(1) }}>
          <Stat e="⭐" value={xp.toLocaleString()} label="Total XP" />
          <Stat e="🔥" value={stats?.currentStreak ?? 0} label="Day Streak" border />
          <Stat e="🏆" value={rank ? `#${rank}` : '—'} label={couple?.city ? 'Local Rank' : 'Rank'} border />
        </View>
      </Pop>

      {/* our progress */}
      <SectionTitle title="Our Progress" action="View Leagues" onAction={() => router.push('/(app)/(tabs)/community')} />
      <Card style={{ flexDirection: 'row', alignItems: 'center', gap: 16 }}>
        <View style={{ width: 64, height: 64, borderRadius: 32, alignItems: 'center', justifyContent: 'center',
          backgroundColor: brand.wine }}>
          <Emoji e={lv.level.e} size={28} />
        </View>
        <View style={{ flex: 1 }}>
          <Text style={{ fontFamily: font.display, fontSize: 19, color: theme.text }}>{lv.level.name}</Text>
          <Text style={{ fontFamily: font.regular, fontSize: 12.5, color: theme.muted, marginTop: 1 }}>
            {Math.max(0, lv.next.at - xp).toLocaleString()} XP to {lv.next.name}
          </Text>
          <View style={{ height: 9, borderRadius: 5, marginTop: 10,
            backgroundColor: light ? 'rgba(107,43,60,0.08)' : 'rgba(232,185,156,0.14)' }}>
            <View style={{ height: 9, borderRadius: 5, width: `${lv.pct * 100}%`, backgroundColor: accent }} />
          </View>
          <Text style={{ fontFamily: font.regular, fontSize: 11, color: theme.muted, marginTop: 4, textAlign: 'right' }}>
            {xp.toLocaleString()} / {lv.next.at.toLocaleString()} XP
          </Text>
        </View>
      </Card>

      {/* achievements */}
      <SectionTitle title="Achievements" action="Our Journey" onAction={() => router.push('/(app)/journey')} />
      <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: 14, paddingRight: 8 }}>
        {ACH.map((a) => (
          <View key={a.name} style={{ width: 80, alignItems: 'center', opacity: a.on ? 1 : 0.45 }}>
            <View style={{ width: 62, height: 62, borderRadius: 31, alignItems: 'center', justifyContent: 'center',
              backgroundColor: a.on ? tint.peachA(light ? 0.35 : 0.18) : theme.surface,
              borderWidth: 1, borderColor: theme.line }}>
              <Emoji e={a.on ? a.e : '🔒'} size={26} />
            </View>
            <Text numberOfLines={2} style={{ fontFamily: a.on ? font.bold : font.medium, fontSize: 11.5,
              color: a.on ? theme.text : theme.muted, textAlign: 'center', marginTop: 6 }}>{a.name}</Text>
          </View>
        ))}
      </ScrollView>

      {/* pillar progress (category progress visibility) */}
      <SectionTitle title="Pillar progress" />
      <Card>
        {PILLARS.map((p, i) => {
          const n = pillars.find((x) => x.pillar === p.key)?.done ?? 0;
          const st = pillarStep(n);
          return (
            <View key={p.key} style={{ marginTop: i ? 14 : 0 }}>
              <View style={{ flexDirection: 'row', alignItems: 'center' }}>
                <Emoji e={p.e} size={16} />
                <Text style={{ fontFamily: font.semibold, fontSize: 13.5, color: theme.text, marginLeft: 8, flex: 1 }}>{p.name}</Text>
                <Text style={{ fontFamily: font.medium, fontSize: 12, color: theme.muted }}>
                  {st.next ? `${n} / ${st.next} → next unlock` : `${n} · maxed ✨`}
                </Text>
              </View>
              <View style={{ height: 7, borderRadius: 4, marginTop: 6,
                backgroundColor: light ? 'rgba(107,43,60,0.08)' : 'rgba(232,185,156,0.14)' }}>
                <View style={{ height: 7, borderRadius: 4, width: `${Math.max(4, st.pct * 100)}%`, backgroundColor: accent }} />
              </View>
            </View>
          );
        })}
        <T v="caption" color={theme.muted} style={{ marginTop: 14 }}>
          Game progress, not a relationship score. Kam wale pillar ke SNICKS thode zyada aate hain.
        </T>
      </Card>

      {/* memory vault diamonds */}
      <SectionTitle title="Memory Vault" />
      <Card>
        <View style={{ flexDirection: 'row', flexWrap: 'wrap', justifyContent: 'space-between', rowGap: 14 }}>
          {DIAMONDS.map((m) => {
            const on = done >= m;
            return (
              <View key={m} style={{ width: '31%', alignItems: 'center', opacity: on ? 1 : 0.4 }}>
                <Emoji e={on ? '💎' : '◇'} size={28} />
                <Text style={{ fontFamily: font.bold, fontSize: 13, color: theme.text, marginTop: 2 }}>{m}</Text>
                <Text style={{ fontFamily: font.regular, fontSize: 11, color: theme.muted }}>SNICKS</Text>
              </View>
            );
          })}
        </View>
      </Card>

      {/* our story share card */}
      <View style={{ marginTop: 18, borderRadius: 30, padding: 22, overflow: 'hidden', backgroundColor: brand.wine, ...softShadow(2) }}>
        <View style={{ position: 'absolute', width: 140, height: 140, borderRadius: 70, top: -50, right: -40,
          backgroundColor: 'rgba(251,244,241,0.1)' }} />
        <Text style={{ fontFamily: font.semibold, fontSize: 11, letterSpacing: 2, color: brand.peach }}>OUR STORY</Text>
        <Text style={{ fontFamily: font.display, fontSize: 24, color: brand.blush, marginTop: 6 }}>{team}</Text>
        <Text style={{ fontFamily: font.serifItalic, fontSize: 16, color: brand.blush, marginTop: 4, opacity: 0.9 }}>
          {done} SNICKS · {lv.level.name} {lv.level.e}
        </Text>
        <Pressable onPress={() => { api.track('story_share'); Share.share({ message: story }).catch(() => {}); }}
          accessibilityRole="button"
          style={({ pressed }) => ({ alignSelf: 'flex-start', marginTop: 14, paddingHorizontal: 18, paddingVertical: 10,
            borderRadius: 999, backgroundColor: brand.peach, opacity: pressed ? 0.85 : 1 })}>
          <Text style={{ fontFamily: font.bold, fontSize: 13.5, color: brand.wineBlack }}>Share our story ↗</Text>
        </Pressable>
      </View>

      {/* life stage */}
      <SectionTitle title="Our situation" />
      <Card>
        <T v="caption" color={theme.muted}>Iske hisaab se special SNICKS bhi aayenge. Kuch nahi chuna to sab universal.</T>
        <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 10 }}>
          {LIFE_STAGES.map((s) => {
            const on = stages.includes(s.key);
            return (
              <Chip key={s.key} label={`${s.e} ${s.label}`} selected={on}
                onPress={() => save('ls', () => api.setLifeStages(on ? stages.filter((x) => x !== s.key) : [...stages, s.key]))} />
            );
          })}
        </View>
      </Card>

      {/* settings rows */}
      <SectionTitle title="Settings" />
      <RowCard e="📅" label="Calendar" sub="Plan dates, set reminders" onPress={() => router.push('/(app)/calendar')} />
      <RowCard e="🗺️" label="Our Journey" sub="Timeline, streaks and milestones" onPress={() => router.push('/(app)/journey')} />
      <RowCard e="📸" label="Saved Memories" sub="Our moments" onPress={() => router.push('/(app)/memories')} />
      <RowCard e="🔔" label="Notifications" sub="Stay updated" onPress={() => router.push('/(app)/notifications')} />
      <RowCard e={light ? '☀️' : '🌙'} label={light ? 'Day mode' : 'Night mode'} sub="Tap to switch"
        right={<Switch value={!light} onValueChange={(v) => setThemePref(v ? 'dark' : 'light')}
          trackColor={{ true: brand.wine, false: theme.line }} thumbColor={brand.blush} />} />
      {themePref === 'system' && (
        <T v="caption" color={theme.muted} style={{ marginTop: -6, marginBottom: 10, marginLeft: 6 }}>Following your phone setting</T>
      )}
      <RowCard e="🏆" label="Show us on leaderboards" sub="Opt-in. Sirf team name — kabhi real name ya email nahi."
        right={<Switch value={isPublic} disabled={saving === 'vis'}
          onValueChange={(v) => save('vis', () => api.updateCouple({ leagueVisibility: v ? 'public' : 'private' }))}
          trackColor={{ true: brand.wine, false: theme.line }} thumbColor={brand.blush} />} />
      <Err>{err}</Err>

      <SectionTitle title="Legal & Safety" />
      <RowCard e="📜" label="Terms of Service" onPress={() => router.push('/legal?doc=terms')} />
      <RowCard e="🔒" label="Privacy Policy" sub="What we collect and why" onPress={() => router.push('/legal?doc=privacy')} />
      <RowCard e="🤍" label="Community Guidelines" onPress={() => router.push('/legal?doc=community')} />
      <RowCard e="📮" label="Grievance Officer" sub="Report a problem" onPress={() => router.push('/legal?doc=grievance')} />
      <RowCard e="ℹ️" label="Disclaimers" sub="Game progress, not relationship science" onPress={() => router.push('/legal?doc=disclaimer')} />

      <SectionTitle title="More" />
      {user?.role === 'admin' && (
        <RowCard e="🛡️" label="Admin panel" sub="Users, SNICKS, reports" onPress={() => router.push('/(app)/admin')} />
      )}
      <RowCard e="❓" label="Help & app intro" sub="How SnickyLink works" onPress={() => setIntroSeen(false)} />
      <RowCard e="👋" label="Log out" onPress={signOut} danger />

      <T v="caption" color={theme.muted} style={{ textAlign: 'center', marginTop: 10 }}>SnickyLink v2.5.1</T>

      <AvatarPicker visible={picker} current={couple?.avatar} onClose={() => setPicker(false)} onSaved={refresh} />
    </ScrollView>
  );
}

const Stat = ({ e, value, label, border }: any) => (
  <View style={{ flex: 1, paddingVertical: 16, alignItems: 'center',
    borderLeftWidth: border ? 1 : 0, borderLeftColor: theme.line }}>
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
      <Emoji e={e} size={18} />
      <Text style={{ fontFamily: font.display, fontSize: 20, color: theme.text }}>{value}</Text>
    </View>
    <Text style={{ fontFamily: font.medium, fontSize: 11.5, color: theme.muted, marginTop: 4 }}>{label}</Text>
  </View>
);
