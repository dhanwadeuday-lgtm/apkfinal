import React, { useEffect, useState } from 'react';
import { View, ScrollView } from 'react-native';
import { useRouter } from 'expo-router';
import { Emoji } from '../../src/fun';
import { api } from '../../src/api';
import { T, Card, friendly } from '../../src/ui';
import { theme, font } from '../../src/theme';

// Curiosity, never guilt (README §5.9)
function copy(raw: any): { icon: string; title: string; body: string; href?: string } {
  let payload = raw?.payload;
  if (typeof payload === 'string') { try { payload = JSON.parse(payload); } catch { payload = {}; } }
  const n = { ...raw, payload: payload || {} };
  switch (n.kind) {
    case 'SNICK_VERIFIED':
      return {
        icon: '🎉',
        title: 'SNICK complete',
        body: 'XP dono ke liye add ho gaya. Agla Snick saath karein?',
        href: n.payload?.snickId ? `/(app)/snick/${n.payload.snickId}` : undefined,
      };
    case 'SNICK_STARTED':
      return {
        icon: '✨',
        title: 'Partner ne ek SNICK start kiya ✨',
        body: 'Window khuli hai — saath karo!',
        href: n.payload?.snickId ? `/(app)/snick/${n.payload.snickId}` : undefined,
      };
    case 'SNICK_AWAITING_CONFIRM':
      return {
        icon: '💌',
        title: 'Partner ne SNICK done mark kiya',
        body: 'Tap karke confirm karo — tab XP dono ko milega.',
        href: n.payload?.snickId ? `/(app)/snick/${n.payload.snickId}` : undefined,
      };
    case 'SNICK_CONFIRMED':
      return {
        icon: '💞',
        title: 'Partner ne confirm kar diya',
        body: 'SNICK complete! XP Bond Score me add ho gaya.',
        href: n.payload?.snickId ? `/(app)/snick/${n.payload.snickId}` : undefined,
      };
    case 'MILESTONE':
      return {
        icon: '💎',
        title: `${n.payload?.milestone} SNICKS together`,
        body: 'Ek naya diamond unlock hua. Journey me dekho.',
        href: '/(app)/journey',
      };
    default:
      return { icon: '🌸', title: 'Something new is waiting', body: 'Ek nazar daalo ✨' };
  }
}

export default function Notifications() {
  const router = useRouter();
  const [items, setItems] = useState<any[] | null>(null);
  const [err, setErr] = useState('');

  useEffect(() => {
    api.notifications().then((r) => setItems(r.items || [])).catch((e) => setErr(friendly(e.message)));
  }, []);

  return (
    <ScrollView style={{ flex: 1, backgroundColor: theme.bg }}
      contentContainerStyle={{ padding: 20, gap: 10, paddingBottom: 40 }}>
      {!!err && <T color={theme.muted}>{err}</T>}
      {items && items.length === 0 && (
        <Card>
          <T v="title">All quiet ✨</T>
          <T color={theme.muted} style={{ marginTop: 4 }}>
            Jab partner kuch complete karega ya koi milestone aayega, yahan dikhega.
          </T>
        </Card>
      )}
      {(items || []).map((n) => {
        const c = copy(n);
        return (
          <Card key={n.id} onPress={c.href ? () => router.push(c.href as any) : undefined}
            style={{ flexDirection: 'row', alignItems: 'center', gap: 12 }}>
            <View style={{
              width: 40, height: 40, borderRadius: 20, backgroundColor: theme.cardStrong,
              alignItems: 'center', justifyContent: 'center',
            }}>
              <Emoji e={c.icon} size={22} />
            </View>
            <View style={{ flex: 1 }}>
              <T style={{ fontFamily: font.semibold }}>{c.title}</T>
              <T v="caption" color={theme.muted}>{c.body}</T>
              <T v="caption" color={theme.muted} style={{ marginTop: 2 }}>
                {new Date(Number(n.created_at) || Date.now()).toLocaleString([], {
                  month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit',
                })}
              </T>
            </View>
          </Card>
        );
      })}
    </ScrollView>
  );
}
