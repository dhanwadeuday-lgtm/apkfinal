import React, { useEffect, useState } from 'react';
import { View, Text, ScrollView, Pressable } from 'react-native';
import { Field, Button, Err, T, Card, friendly } from '../../src/ui';
import { api } from '../../src/api';
import { theme, font, tint } from '../../src/theme';
import { Emoji, Pop } from '../../src/fun';

const KINDS = [
  { k: 'anniversary', e: '💍', l: 'Anniversary' },
  { k: 'birthday', e: '🎂', l: 'Birthday' },
  { k: 'date', e: '🌹', l: 'Date' },
  { k: 'plan', e: '📌', l: 'Plan' },
];
const emojiOf = (k: string) => KINDS.find((x) => x.k === k)?.e || '📅';

function inDays(iso: string) {
  const d = new Date(iso + 'T00:00:00'); const t = new Date(); t.setHours(0, 0, 0, 0);
  return Math.round((d.getTime() - t.getTime()) / 86400000);
}

export default function Calendar() {
  const [items, setItems] = useState<any[]>([]);
  const [title, setTitle] = useState('');
  const [date, setDate] = useState('');
  const [kind, setKind] = useState('date');
  const [yearly, setYearly] = useState(false);
  const [err, setErr] = useState('');
  const [loading, setLoading] = useState(false);

  const load = () => api.calendar().then((r) => setItems(r.items || [])).catch(() => {});
  useEffect(() => { load(); }, []);

  const sorted = [...items].sort((a, b) => String(a.nextOccurrence).localeCompare(String(b.nextOccurrence)));

  return (
    <ScrollView style={{ flex: 1, backgroundColor: theme.bg }} contentContainerStyle={{ padding: 20, paddingBottom: 40 }}
      keyboardShouldPersistTaps="handled">
      <Text style={{ fontFamily: font.serifBold, fontSize: 28, color: theme.text }}>Dates that matter 📅</Text>
      <T color={theme.muted}>Reminder ek din pehle aayega.</T>

      <Card style={{ marginTop: 16 }}>
        <Field value={title} onChangeText={setTitle} placeholder="Kya hai? e.g. First date" />
        <Field value={date} onChangeText={setDate} placeholder="YYYY-MM-DD" keyboardType="numbers-and-punctuation" />
        <View style={{ flexDirection: 'row', gap: 8, marginTop: 12, flexWrap: 'wrap' }}>
          {KINDS.map((x) => (
            <Pressable key={x.k} onPress={() => setKind(x.k)} style={{
              flexDirection: 'row', alignItems: 'center', gap: 5, paddingHorizontal: 12, height: 34, borderRadius: 17,
              backgroundColor: kind === x.k ? tint.peachA(theme.mode === 'light' ? 0.5 : 0.25) : 'transparent',
              borderWidth: 1, borderColor: kind === x.k ? 'transparent' : theme.line }}>
              <Emoji e={x.e} size={14} />
              <Text style={{ fontFamily: font.medium, fontSize: 12.5, color: theme.text }}>{x.l}</Text>
            </Pressable>
          ))}
          <Pressable onPress={() => setYearly(!yearly)} style={{
            flexDirection: 'row', alignItems: 'center', gap: 5, paddingHorizontal: 12, height: 34, borderRadius: 17,
            borderWidth: 1, borderColor: yearly ? theme.accent : theme.line }}>
            <Emoji e="🔁" size={13} />
            <Text style={{ fontFamily: font.medium, fontSize: 12.5, color: yearly ? theme.accent : theme.muted }}>Every year</Text>
          </Pressable>
        </View>
        <Button title="Add date" loading={loading} disabled={!title.trim() || !/^\d{4}-\d{2}-\d{2}$/.test(date)}
          onPress={async () => {
            setErr(''); setLoading(true);
            try { await api.createEvent({ title, eventDate: date, kind, recursYearly: yearly }); setTitle(''); setDate(''); load(); }
            catch (e: any) { setErr(friendly(e.message)); } finally { setLoading(false); }
          }} />
        <Err>{err}</Err>
      </Card>

      <Text style={{ fontFamily: font.serifBold, fontSize: 20, color: theme.text, marginTop: 24, marginBottom: 8 }}>Coming up</Text>
      {sorted.map((e, i) => {
        const d = inDays(String(e.nextOccurrence));
        return (
          <Pop key={e.id} delay={i * 50}>
            <Card style={{ flexDirection: 'row', alignItems: 'center', gap: 12, marginBottom: 10 }}>
              <View style={{ width: 48, height: 48, borderRadius: 24, alignItems: 'center', justifyContent: 'center',
                backgroundColor: tint.peachA(theme.mode === 'light' ? 0.4 : 0.18) }}>
                <Emoji e={emojiOf(e.kind)} size={22} />
              </View>
              <View style={{ flex: 1 }}>
                <T style={{ fontFamily: font.semibold, fontSize: 15.5 }} numberOfLines={1}>{e.title}</T>
                <T v="caption" color={theme.muted}>
                  {String(e.nextOccurrence)}{e.recurs_yearly ? ' · every year' : ''}
                  {d >= 0 ? ` · ${d === 0 ? 'today 🎉' : d === 1 ? 'tomorrow' : `in ${d} days`}` : ' · passed'}
                </T>
              </View>
              <Pressable onPress={async () => { await api.deleteEvent(e.id).catch(() => {}); load(); }} hitSlop={10}
                accessibilityLabel="Remove">
                <Text style={{ fontSize: 16, color: theme.muted }}>✕</Text>
              </Pressable>
            </Card>
          </Pop>
        );
      })}
      {!items.length && (
        <Card style={{ alignItems: 'center' }}>
          <Emoji e="🗓️" size={30} />
          <T color={theme.muted} style={{ marginTop: 4, textAlign: 'center' }}>Koi date add nahi hui abhi.</T>
        </Card>
      )}
    </ScrollView>
  );
}
