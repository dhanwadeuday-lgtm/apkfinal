import React, { useCallback, useEffect, useRef, useState } from 'react';
import { View, Text, ScrollView, RefreshControl, Pressable, useWindowDimensions } from 'react-native';
import { useRouter, useFocusEffect } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { api } from '../../../src/api';
import { T, friendly, PageHeader, Segmented } from '../../../src/ui';
import { useCelebrate, celebrateNewlyVerified, maybeDayIntro } from '../../../src/celebrate';
import { theme, font, brand } from '../../../src/theme';
import { Emoji, Wiggle, Pop } from '../../../src/fun';
import { SnickFlipCard } from '../../../src/flipCard';
import { pillarByKey } from '../../../src/pillars';
import { untilText } from '../../../src/leagues';
import { timeOf } from '../../../src/snicks';

type Period = 'DAY' | 'WEEK' | 'MONTH';

export default function Snicks() {
  const router = useRouter();
  const insets = useSafeAreaInsets();
  const { width, height } = useWindowDimensions();
  const { celebrate } = useCelebrate();
  const [period, setPeriod] = useState<Period>('DAY');
  const [lists, setLists] = useState<Record<Period, any[] | null>>({ DAY: null, WEEK: null, MONTH: null });
  const [revealed, setRevealed] = useState<string[]>([]);
  const [now, setNow] = useState(Date.now());
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const [hint, setHint] = useState('');
  const [page, setPage] = useState(0);
  const [focus, setFocus] = useState<string | null>(null);
  const pager = useRef<ScrollView>(null);

  const load = async (p: Period = period) => {
    try {
      const d = p === 'DAY' ? await api.dailySnicks() : await api.periodSnicks(p);
      const list = d.snicks || [];
      setLists((x) => ({ ...x, [p]: list }));
      setErr('');
      if (p === 'DAY' && list.length) maybeDayIntro(celebrate, String(d.date), list.length);
      celebrateNewlyVerified(celebrate, list);
    } catch (e: any) {
      setErr(friendly(e.message));
    }
  };

  useFocusEffect(useCallback(() => {
    load(period);
    setRevealed([]);   // every visit: all cards covered again until tapped
    api.pillarProgress().then((r) => setFocus(r?.focus || null)).catch(() => {});
  }, [period]));
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 30000);
    return () => clearInterval(t);
  }, []);

  // jump to the SNICK that matters now when a list arrives
  const list = lists[period];
  useEffect(() => {
    if (!list?.length) return;
    const i = Math.max(0, list.findIndex((s) => ['IN_PROGRESS', 'ACTIVE'].includes(s.state) || s.awaitingMe));
    setPage(i);
    setTimeout(() => pager.current?.scrollTo({ x: i * width, animated: false }), 0);
  }, [list?.length, period]);

  const reveal = (id: string) => {
    setRevealed((r) => [...new Set([...r, id])]);
    setHint('');
    api.track('snick_reveal', { period });
  };

  const pad = 20;
  const cardW = width - pad * 2;
  const cardH = Math.max(340, Math.min(Math.round(height - insets.top - 430), Math.round(cardW * 1.4)));

  const timed = (lists.DAY || []).filter((s) => !s.isMystery);
  const doneTimed = timed.filter((s) => s.state === 'VERIFIED').length;
  const doneHere = (list || []).filter((s) => s.state === 'VERIFIED').length;
  const endsAt = list?.[0]?.windowEnd;
  const fp = pillarByKey(focus);

  return (
    <ScrollView
      style={{ flex: 1, backgroundColor: theme.bg }}
      contentContainerStyle={{ paddingTop: insets.top + 14, paddingBottom: 24 }}
      refreshControl={
        <RefreshControl refreshing={busy} tintColor={theme.accent}
          onRefresh={async () => { setBusy(true); await load(); setBusy(false); }} />
      }
    >
      <View style={{ paddingHorizontal: pad }}>
        <PageHeader title="Snicks" e="✨" sub="Play. Grow. Closer. 💗"
          right={list?.length ? (
            <Text style={{ fontFamily: font.bold, fontSize: 15, color: theme.text, marginTop: 2 }}>
              {page + 1}/{list.length}
            </Text>
          ) : null} />

        <View style={{ marginTop: 18 }}>
          <Segmented value={period} onChange={(v: Period) => { setPeriod(v); setHint(''); setPage(0); }}
            options={[{ value: 'DAY', label: 'Daily' }, { value: 'WEEK', label: 'Weekly' }, { value: 'MONTH', label: 'Monthly' }]} />
        </View>

        <View style={{ flexDirection: 'row', alignItems: 'center', marginTop: 12, minHeight: 22, gap: 8 }}>
          <T v="caption" color={theme.muted} style={{ flex: 1 }}>
            {period === 'DAY'
              ? '3 SNICKS + 1 Mystery bonus after 3/3 🎁'
              : endsAt ? `${doneHere}/${list?.length || 0} done · ends in ${untilText(endsAt)}` : ''}
          </T>
          {period === 'DAY' && fp && (
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 4, paddingHorizontal: 10, paddingVertical: 4,
              borderRadius: 999, borderWidth: 1, borderColor: theme.line }}>
              <Emoji e={fp.e} size={12} />
              <Text style={{ fontFamily: font.medium, fontSize: 11, color: theme.muted }}>Focus: {fp.name.split(' ')[0]}</Text>
            </View>
          )}
        </View>
        {!!err && <T color={theme.muted} style={{ marginTop: 12 }}>{err}</T>}
      </View>

      {/* one full-display card at a time */}
      <ScrollView
        ref={pager}
        horizontal pagingEnabled showsHorizontalScrollIndicator={false}
        style={{ marginTop: 14 }}
        onMomentumScrollEnd={(e) => setPage(Math.round(e.nativeEvent.contentOffset.x / width))}
      >
        {list == null ? (
          <View style={{ width, paddingHorizontal: pad }}>
            <View style={{ width: cardW, height: cardH, borderRadius: 32, backgroundColor: theme.surface, opacity: 0.6 }} />
          </View>
        ) : list.map((s, i) => (
          <View key={s.id} style={{ width, paddingHorizontal: pad, paddingVertical: 6 }}>
            <Pop delay={i === page ? 0 : 90}>
              <SnickFlipCard
                s={s} w={cardW} h={cardH} now={now} big
                revealed={revealed.includes(s.id)}
                onReveal={() => reveal(s.id)}
                onOpen={() => router.push(`/(app)/snick/${s.id}`)}
                onLocked={() => setHint(s.locked
                  ? 'Pehle 3 SNICKS poore karo — phir Mystery khulega 🎁'
                  : `Ye SNICK ${timeOf(s.windowStart)} pe khulega ⏰`)}
              />
            </Pop>
          </View>
        ))}
      </ScrollView>

      <View style={{ paddingHorizontal: pad }}>
        <View style={{ minHeight: 22, marginTop: 8, alignItems: 'center' }}>
          <T v="caption" color={theme.muted} style={{ textAlign: 'center' }}>
            {hint || (list && list.length > 1 ? 'Swipe for the next card · tap to reveal' : '')}
          </T>
        </View>

        {/* dots + completed + gift */}
        <View style={{ flexDirection: 'row', alignItems: 'center', marginTop: 10 }}>
          <View style={{ flexDirection: 'row', gap: 7, alignItems: 'center' }}>
            {(list || []).map((s, i) => {
              const done = s.state === 'VERIFIED';
              const on = i === page;
              return (
                <Pressable key={s.id} hitSlop={6} accessibilityLabel={`Card ${i + 1}`}
                  onPress={() => { setPage(i); pager.current?.scrollTo({ x: i * width, animated: true }); }}>
                  <View style={{
                    width: on ? 14 : 12, height: on ? 14 : 12, borderRadius: 7,
                    borderWidth: on ? 2 : 0, borderColor: theme.mode === 'light' ? brand.wine : brand.peach,
                    backgroundColor: done ? (theme.mode === 'light' ? brand.wine : brand.peach)
                      : theme.mode === 'light' ? 'rgba(107,43,60,0.10)' : 'rgba(232,185,156,0.18)',
                  }} />
                </Pressable>
              );
            })}
          </View>
          <Text style={{ fontFamily: font.semibold, fontSize: 13, color: theme.muted, marginLeft: 10, flex: 1 }}>
            {period === 'DAY' ? `${doneTimed}/${timed.length || 3} completed` : `${doneHere}/${list?.length || 0} completed`}
          </Text>
          {period === 'DAY' && (doneTimed >= 3
            ? <Wiggle deg={16}><Emoji e="🎁" size={26} /></Wiggle>
            : <Emoji e="🎁" size={24} style={{ opacity: 0.55 }} />)}
        </View>
      </View>
    </ScrollView>
  );
}
