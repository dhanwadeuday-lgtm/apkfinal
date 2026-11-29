import React, { useEffect, useState } from 'react';
import { View, ScrollView } from 'react-native';
import { Emoji } from '../../src/fun';
import { api } from '../../src/api';
import { T, Card, Segmented, friendly } from '../../src/ui';
import { theme, font, tint } from '../../src/theme';
import { prettyCategory } from '../../src/snicks';

const KIND_ICON: Record<string, string> = {
  snicks: '✅', first: '🌱', streak: '🔥', milestone: '💎',
  bonus: '🎁', mystery: '🔮', paired: '🔗',
};

function dayLabel(ms: number) {
  const d = new Date(ms);
  const today = new Date();
  const y = new Date(); y.setDate(today.getDate() - 1);
  const same = (a: Date, b: Date) => a.toDateString() === b.toDateString();
  if (same(d, today)) return 'Today';
  if (same(d, y)) return 'Yesterday';
  return d.toLocaleDateString([], { month: 'short', day: 'numeric' });
}

export default function Journey() {
  const [tab, setTab] = useState<'timeline' | 'stats'>('timeline');
  const [items, setItems] = useState<any[] | null>(null);
  const [stats, setStats] = useState<any>(null);
  const [err, setErr] = useState('');

  useEffect(() => {
    api.journey().then((r) => setItems(r.items || [])).catch((e) => setErr(friendly(e.message)));
    api.stats().then(setStats).catch(() => {});
  }, []);

  return (
    <ScrollView style={{ flex: 1, backgroundColor: theme.bg }}
      contentContainerStyle={{ padding: 20, paddingBottom: 40 }}>
      <Segmented
        value={tab}
        onChange={setTab}
        options={[{ value: 'timeline', label: 'Timeline' }, { value: 'stats', label: 'Stats' }]}
      />

      {!!err && <T color={theme.muted} style={{ marginTop: 16 }}>{err}</T>}

      {tab === 'timeline' ? (
        <View style={{ marginTop: 22 }}>
          {items && items.length === 0 && (
            <Card>
              <T v="title">Kahani yahin se shuru hoti hai ✨</T>
              <T color={theme.muted} style={{ marginTop: 4 }}>
                Pehla Snick saath karo — har milestone yahan aayega.
              </T>
            </Card>
          )}
          {(items || []).map((it, i) => (
            <View key={i} style={{ flexDirection: 'row' }}>
              {/* rail */}
              <View style={{ width: 34, alignItems: 'center' }}>
                <View style={{
                  width: 32, height: 32, borderRadius: 16, backgroundColor: tint.peachA(0.35),
                  borderWidth: 1.5, borderColor: theme.accent,
                  alignItems: 'center', justifyContent: 'center',
                }}>
                  <Emoji e={KIND_ICON[it.kind] || '✨'} size={15} />
                </View>
                {i < (items || []).length - 1 && (
                  <View style={{ width: 2, flex: 1, backgroundColor: theme.line, marginVertical: 2 }} />
                )}
              </View>
              <View style={{ flex: 1, paddingLeft: 12, paddingBottom: 22 }}>
                <T v="caption" color={theme.muted}>{dayLabel(it.at)}</T>
                <T style={{ fontFamily: font.semibold }}>{it.title} ✦</T>
                {it.xp > 0 && (
                  <T v="caption" color={theme.xp} style={{ fontFamily: font.semibold }}>
                    +{it.xp} XP
                  </T>
                )}
              </View>
            </View>
          ))}
        </View>
      ) : (
        stats && (
          <View style={{ marginTop: 22, gap: 12 }}>
            <View style={{ flexDirection: 'row', gap: 12 }}>
              <Stat label="Bond Score" value={`${stats.totalXp} XP`} />
              <Stat label="Level" value={stats.level?.name} />
            </View>
            <View style={{ flexDirection: 'row', gap: 12 }}>
              <Stat label="SNICKS done" value={stats.snicksCompleted} />
              <Stat label="Completion" value={`${stats.completionRate}%`} />
            </View>
            <View style={{ flexDirection: 'row', gap: 12 }}>
              <Stat label="Current streak" value={`${stats.currentStreak}d`} />
              <Stat label="Longest streak" value={`${stats.longestStreak}d`} />
            </View>
            <T v="caption" color={theme.muted}>
              Next level at {stats.level?.nextAt} XP
            </T>

            <T v="title" style={{ marginTop: 12 }}>By category</T>
            <Card style={{ gap: 12 }}>
              {(stats.categories || []).length === 0 && (
                <T color={theme.muted}>Abhi koi data nahi.</T>
              )}
              {(() => {
                const cats = stats.categories || [];
                const max = Math.max(1, ...cats.map((c: any) => c.completed));
                return cats.map((c: any) => (
                  <View key={c.category}>
                    <View style={{ flexDirection: 'row' }}>
                      <T style={{ flex: 1 }}>{prettyCategory(c.category)}</T>
                      <T color={theme.muted}>{c.completed}</T>
                    </View>
                    <View style={{ height: 6, borderRadius: 3, backgroundColor: theme.cardStrong, marginTop: 6 }}>
                      <View style={{
                        height: 6, borderRadius: 3, backgroundColor: theme.accent,
                        width: `${(c.completed / max) * 100}%`,
                      }} />
                    </View>
                  </View>
                ));
              })()}
            </Card>

            <T v="title" style={{ marginTop: 12 }}>Milestones</T>
            <Card>
              <T color={theme.muted}>
                {stats.milestones?.length
                  ? stats.milestones.map((m: number) => `${m} SNICKS`).join('   ')
                  : 'Pehla diamond 25 SNICKS pe.'}
              </T>
            </Card>
          </View>
        )
      )}
    </ScrollView>
  );
}

const Stat = ({ label, value }: any) => (
  <Card style={{ flex: 1 }}>
    <T v="caption" color={theme.muted}>{label}</T>
    <T style={{ fontFamily: font.bold, fontSize: 20, marginTop: 4 }} numberOfLines={1}>
      {value ?? '-'}
    </T>
  </Card>
);
