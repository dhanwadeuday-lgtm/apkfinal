// Emotional-design overlay (README §6). One overlay above every screen.
//   welcome  — after login / sign-up
//   day      — first open of each day: "5 new SNICKS"
//   complete — a SNICK got verified (partner confirmed): Done! badge,
//              star burst, XP count-up, streak bonus line
//   bonus    — Surprise Bonus: gift box shakes, pops open, +XP
//   milestone— Milestone Diamond: light rays, diamond floats in, Share
//   levelup  — full-screen burst + new level badge
//   paired   — two avatars travel on a curve, meet, heart pulse + particles
//   mystery  — Mystery SNICK unlocked: "?" card shimmer
// Tap anywhere to skip. Reduced-motion: no movement, shorter, still shown.
import React, { createContext, useCallback, useContext, useEffect, useRef, useState } from 'react';
import { Animated, Easing, Pressable, View, Image, Text, AccessibilityInfo, useWindowDimensions, Share } from 'react-native';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { Ionicons } from '@expo/vector-icons';
import { T } from './ui';
import { CardPaper, Medallion } from './snickCard';
import { theme, font, brand } from './theme';

export type Kind = 'welcome' | 'day' | 'complete' | 'bonus' | 'milestone' | 'levelup' | 'paired' | 'mystery';
type Item = { kind: Kind; data?: any };

const Ctx = createContext<{ celebrate: (kind: Kind, data?: any) => void }>({ celebrate: () => {} });
export const useCelebrate = () => useContext(Ctx);

const DURATION: Record<Kind, number> = {
  welcome: 2200, day: 2800, complete: 2800, bonus: 2800, milestone: 4200, levelup: 3600, paired: 3200, mystery: 2600,
};

export function CelebrationProvider({ children }: { children: React.ReactNode }) {
  const [queue, setQueue] = useState<Item[]>([]);
  const celebrate = useCallback((kind: Kind, data?: any) => {
    setQueue((q) => (q.some((x) => x.kind === kind) ? q : [...q, { kind, data }]));
  }, []);
  const current = queue[0];
  const next = () => setQueue((q) => q.slice(1));
  return (
    <Ctx.Provider value={{ celebrate }}>
      <View style={{ flex: 1 }}>
        {children}
        {current && <Overlay key={current.kind + queue.length} item={current} onDone={next} />}
      </View>
    </Ctx.Provider>
  );
}

function Overlay({ item, onDone }: { item: Item; onDone: () => void }) {
  const fade = useRef(new Animated.Value(0)).current;
  const pop = useRef(new Animated.Value(0)).current;
  const [reduce, setReduce] = useState(false);
  const done = useRef(false);

  const close = () => {
    if (done.current) return;
    done.current = true;
    Animated.timing(fade, { toValue: 0, duration: 220, useNativeDriver: true }).start(onDone);
  };

  useEffect(() => {
    let t: any;
    AccessibilityInfo.isReduceMotionEnabled()
      .catch(() => false)
      .then((r) => {
        setReduce(!!r);
        Animated.timing(fade, { toValue: 1, duration: 220, useNativeDriver: true }).start();
        if (r) pop.setValue(1);
        else
          Animated.spring(pop, { toValue: 1, friction: 6, tension: 70, useNativeDriver: true }).start();
        t = setTimeout(close, r ? 1400 : DURATION[item.kind]);
      });
    return () => clearTimeout(t);
  }, []);

  return (
    <Animated.View
      style={{
        position: 'absolute', left: 0, right: 0, top: 0, bottom: 0, opacity: fade,
        backgroundColor: theme.scrim,
      }}
    >
      <Pressable
        onPress={close}
        accessibilityRole="button"
        accessibilityLabel="Tap to continue"
        style={{ flex: 1, alignItems: 'center', justifyContent: 'center', padding: 32 }}
      >
        {item.kind === 'welcome' && <Welcome pop={pop} reduce={reduce} name={item.data?.name} />}
        {item.kind === 'day' && <DayStart pop={pop} reduce={reduce} total={item.data?.total ?? 5} />}
        {item.kind === 'complete' && <Complete pop={pop} reduce={reduce} xp={item.data?.xp} title={item.data?.title}
          streak={item.data?.streakBonus} />}
        {item.kind === 'bonus' && <Bonus pop={pop} reduce={reduce} amount={item.data?.amount} />}
        {item.kind === 'milestone' && <Milestone pop={pop} reduce={reduce} n={item.data?.milestone} share={item.data?.share} />}
        {item.kind === 'levelup' && <LevelUp pop={pop} reduce={reduce} name={item.data?.name} />}
        {item.kind === 'paired' && <Paired reduce={reduce} />}
        {item.kind === 'mystery' && <MysteryOpen pop={pop} reduce={reduce} />}
        <T v="caption" color={theme.muted} style={{ position: 'absolute', bottom: 48 }}>
          Tap to continue
        </T>
      </Pressable>
    </Animated.View>
  );
}

// ---------------------------------------------------------- welcome --
function Welcome({ pop, reduce, name }: any) {
  const merge = useRef(new Animated.Value(reduce ? 1 : 0)).current;
  useEffect(() => {
    if (reduce) return;
    Animated.timing(merge, {
      toValue: 1, duration: 900, delay: 350, easing: Easing.out(Easing.cubic), useNativeDriver: true,
    }).start();
  }, []);
  const left = merge.interpolate({ inputRange: [0, 1], outputRange: [-70, -14] });
  const right = merge.interpolate({ inputRange: [0, 1], outputRange: [70, 14] });
  return (
    <View style={{ alignItems: 'center' }}>
      <Animated.View style={{ transform: [{ scale: pop }] }}>
        <Image source={require('../assets/emblem.png')}
          style={{ width: 150, height: 150, borderRadius: 75 }} />
      </Animated.View>
      <View style={{ height: 60, width: 200, marginTop: 18, alignItems: 'center', justifyContent: 'center' }}>
        <Animated.View style={{ position: 'absolute', transform: [{ translateX: left }] }}>
          <View style={{ width: 38, height: 38, borderRadius: 19, borderWidth: 4, borderColor: brand.wine }} />
        </Animated.View>
        <Animated.View style={{ position: 'absolute', transform: [{ translateX: right }] }}>
          <View style={{ width: 38, height: 38, borderRadius: 19, borderWidth: 4, borderColor: brand.peach }} />
        </Animated.View>
      </View>
      <Animated.View style={{ opacity: merge, alignItems: 'center' }}>
        <T style={{ textAlign: 'center', fontFamily: font.serif, fontSize: 32, lineHeight: 40 }}>Hi{name ? `, ${name}` : ''}</T>
        <T color={theme.muted} style={{ marginTop: 4 }}>Welcome to your space.</T>
      </Animated.View>
    </View>
  );
}

// --------------------------------------------------------- day start --
function DayStart({ pop, reduce, total }: any) {
  const { width } = useWindowDimensions();
  const cards = Array.from({ length: total });
  const deal = useRef(cards.map(() => new Animated.Value(reduce ? 1 : 0))).current;
  useEffect(() => {
    if (reduce) return;
    Animated.stagger(140, deal.map((v) =>
      Animated.spring(v, { toValue: 1, friction: 6, tension: 60, useNativeDriver: true }))).start();
  }, []);
  const spread = Math.min(54, (width - 120) / total);
  return (
    <View style={{ alignItems: 'center' }}>
      <Animated.View style={{ transform: [{ scale: pop }], alignItems: 'center' }}>
        <Text style={{ fontSize: 54 }}>☀️</Text>
        <T style={{ textAlign: 'center', marginTop: 6, fontFamily: font.serif, fontSize: 32, lineHeight: 40 }}>Naya din</T>
        <T color={theme.muted} style={{ textAlign: 'center', marginTop: 4 }}>
          {Math.max(1, total - 1)} SNICKS + 1 Mystery bonus 🎁 tumhara wait kar rahe hain
        </T>
      </Animated.View>
      <View style={{ height: 150, width: '100%', marginTop: 28, alignItems: 'center', justifyContent: 'center' }}>
        {cards.map((_, i) => {
          const mid = (total - 1) / 2;
          const x = (i - mid) * spread;
          const rot = (i - mid) * 7;
          return (
            <Animated.View
              key={i}
              style={{
                position: 'absolute', width: 76, height: 104,
                alignItems: 'center', justifyContent: 'center',
                opacity: deal[i],
                transform: [
                  { translateY: deal[i].interpolate({ inputRange: [0, 1], outputRange: [140, Math.abs(i - mid) * 6] }) },
                  { translateX: deal[i].interpolate({ inputRange: [0, 1], outputRange: [0, x] }) },
                  { rotate: `${rot}deg` },
                ],
              }}
            >
              <CardPaper w={76} h={104} compact>
                <Text style={{ fontSize: 26 }}>{i === total - 1 ? '❓' : ['💬', '💞', '🌱', '🤝', '💫'][i % 5]}</Text>
              </CardPaper>
            </Animated.View>
          );
        })}
      </View>
    </View>
  );
}

// ---------------------------------------------------------- complete --
const BURST = 14;
function Complete({ pop, reduce, xp, title, streak }: any) {
  const badge = useRef(new Animated.Value(reduce ? 1 : 0)).current;
  useEffect(() => {
    if (!reduce) Animated.spring(badge, { toValue: 1, delay: 420, friction: 6, tension: 80, useNativeDriver: true }).start();
  }, []);
  const burst = useRef(new Animated.Value(reduce ? 1 : 0)).current;
  const count = useRef(new Animated.Value(0)).current;
  const [shown, setShown] = useState(reduce ? xp ?? 0 : 0);
  useEffect(() => {
    if (!reduce) {
      Animated.timing(burst, { toValue: 1, duration: 1100, easing: Easing.out(Easing.quad), useNativeDriver: true }).start();
      const id = count.addListener(({ value }) => setShown(Math.round(value)));
      Animated.timing(count, { toValue: xp ?? 0, duration: 900, delay: 250, useNativeDriver: false }).start();
      return () => count.removeListener(id);
    }
  }, []);
  return (
    <View style={{ alignItems: 'center' }}>
      <View style={{ width: 1, height: 1, alignItems: 'center', justifyContent: 'center' }}>
        {!reduce && Array.from({ length: BURST }).map((_, i) => {
          const a = (i / BURST) * Math.PI * 2;
          const r = 120 + (i % 3) * 30;
          return (
            <Animated.View
              key={i}
              style={{
                position: 'absolute',
                opacity: burst.interpolate({ inputRange: [0, 0.2, 1], outputRange: [0, 1, 0] }),
                transform: [
                  { translateX: burst.interpolate({ inputRange: [0, 1], outputRange: [0, Math.cos(a) * r] }) },
                  { translateY: burst.interpolate({ inputRange: [0, 1], outputRange: [0, Math.sin(a) * r] }) },
                  { scale: burst.interpolate({ inputRange: [0, 1], outputRange: [0.4, 1.1] }) },
                ],
              }}
            >
              <Text style={{ fontSize: 18 + (i % 3) * 6 }}>{['🎉', '✨', '💖', '🥳', '💫', '🎊'][i % 6]}</Text>
            </Animated.View>
          );
        })}
      </View>
      <Animated.View style={{ alignItems: 'center', transform: [{ scale: pop }] }}>
        <Medallion size={110} e="💞" />
        <Animated.View style={{ marginTop: -14, paddingHorizontal: 14, paddingVertical: 5, borderRadius: 999,
          backgroundColor: brand.peach, opacity: badge,
          transform: [{ translateY: badge.interpolate({ inputRange: [0, 1], outputRange: [24, 0] }) }] }}>
          <Text style={{ fontFamily: font.bold, fontSize: 13, color: brand.wineBlack }}>Done! ✓</Text>
        </Animated.View>
        <T style={{ textAlign: 'center', marginTop: 10, fontFamily: font.serif, fontSize: 32, lineHeight: 40 }}>Done together!</T>
        {!!title && <T color={theme.muted} style={{ textAlign: 'center' }}>{title}</T>}
        {xp != null && (
          <View style={{ alignItems: 'center', justifyContent: 'center', marginTop: 10 }}>
            <StarBurst reduce={reduce} />
            <T style={{ fontFamily: font.bold, fontSize: 34 }} color={theme.xp}>+{shown} XP</T>
          </View>
        )}
        {!!streak && (
          <T color={theme.muted} style={{ marginTop: 2 }}>🔥 includes +{streak} streak bonus</T>
        )}
      </Animated.View>
    </View>
  );
}

// ------------------------------------------------------- shared bits --
function StarBurst({ reduce }: any) {
  const v = useRef(new Animated.Value(reduce ? 1 : 0)).current;
  useEffect(() => {
    if (!reduce) Animated.timing(v, { toValue: 1, duration: 900, delay: 300, easing: Easing.out(Easing.quad), useNativeDriver: true }).start();
  }, []);
  return (
    <View style={{ position: 'absolute', width: 1, height: 1, alignItems: 'center', justifyContent: 'center' }}>
      {Array.from({ length: 8 }).map((_, i) => {
        const a = (i / 8) * Math.PI * 2;
        return (
          <Animated.Text key={i} style={{
            position: 'absolute', fontSize: 14,
            opacity: v.interpolate({ inputRange: [0, 0.3, 1], outputRange: [0, 1, 0] }),
            transform: [
              { translateX: v.interpolate({ inputRange: [0, 1], outputRange: [0, Math.cos(a) * 90] }) },
              { translateY: v.interpolate({ inputRange: [0, 1], outputRange: [0, Math.sin(a) * 46] }) },
            ],
          }}>⭐</Animated.Text>
        );
      })}
    </View>
  );
}

function Rays({ reduce, size = 260 }: any) {
  const spin = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    if (reduce) return;
    const l = Animated.loop(Animated.timing(spin, { toValue: 1, duration: 9000, easing: Easing.linear, useNativeDriver: true }));
    l.start();
    return () => l.stop();
  }, []);
  const rot = spin.interpolate({ inputRange: [0, 1], outputRange: ['0deg', '360deg'] });
  return (
    <Animated.View style={{ position: 'absolute', width: size, height: size, alignItems: 'center', justifyContent: 'center',
      transform: [{ rotate: rot }] }}>
      {Array.from({ length: 12 }).map((_, i) => (
        <View key={i} style={{ position: 'absolute', width: 3, height: size / 2, borderRadius: 2,
          backgroundColor: brand.peach, opacity: 0.22, top: 0,
          transform: [{ translateY: size / 4 }, { rotate: `${i * 30}deg` }, { translateY: -size / 4 }] }} />
      ))}
    </Animated.View>
  );
}

// ------------------------------------------------------------- bonus --
function Bonus({ pop, reduce, amount }: any) {
  const shake = useRef(new Animated.Value(0)).current;
  const open = useRef(new Animated.Value(reduce ? 1 : 0)).current;
  useEffect(() => {
    if (reduce) return;
    Animated.sequence([
      Animated.sequence([0, 1, 2, 3, 4, 5].map((i) =>
        Animated.timing(shake, { toValue: i % 2 ? -1 : 1, duration: 70, useNativeDriver: true }))),
      Animated.timing(shake, { toValue: 0, duration: 60, useNativeDriver: true }),
      Animated.spring(open, { toValue: 1, friction: 5, tension: 70, useNativeDriver: true }),
    ]).start();
  }, []);
  return (
    <Animated.View style={{ alignItems: 'center', transform: [{ scale: pop }] }}>
      <Animated.Text style={{ fontSize: 86, transform: [
        { rotate: shake.interpolate({ inputRange: [-1, 1], outputRange: ['-10deg', '10deg'] }) },
        { scale: open.interpolate({ inputRange: [0, 1], outputRange: [1, 0.8] }) }] }}>🎁</Animated.Text>
      <Animated.View style={{ alignItems: 'center', opacity: open,
        transform: [{ translateY: open.interpolate({ inputRange: [0, 1], outputRange: [20, 0] }) }] }}>
        <T style={{ fontFamily: font.serif, fontSize: 30, lineHeight: 38, textAlign: 'center' }}>Surprise Bonus!</T>
        <T style={{ fontFamily: font.bold, fontSize: 34, marginTop: 6 }} color={theme.xp}>+{amount ?? 10} XP</T>
        <T color={theme.muted} style={{ marginTop: 4 }}>Kabhi kabhi... kismat bhi saath deti hai ✨</T>
      </Animated.View>
    </Animated.View>
  );
}

// --------------------------------------------------------- milestone --
function Milestone({ pop, reduce, n, share }: any) {
  const fl = useRef(new Animated.Value(reduce ? 1 : 0)).current;
  useEffect(() => {
    if (!reduce) Animated.timing(fl, { toValue: 1, duration: 900, easing: Easing.out(Easing.back(1.6)), useNativeDriver: true }).start();
  }, []);
  return (
    <View style={{ alignItems: 'center' }}>
      <View style={{ alignItems: 'center', justifyContent: 'center', width: 220, height: 220 }}>
        <Rays reduce={reduce} />
        <Animated.Text style={{ fontSize: 96, opacity: fl,
          transform: [{ translateY: fl.interpolate({ inputRange: [0, 1], outputRange: [80, 0] }) }, { scale: pop }] }}>💎</Animated.Text>
      </View>
      <T style={{ fontFamily: font.serif, fontSize: 30, lineHeight: 38, textAlign: 'center' }}>{n} SNICKS together</T>
      <T color={theme.muted} style={{ textAlign: 'center', marginTop: 4 }}>Naya diamond tumhare Memory Vault mein 💎</T>
      {!!share && (
        <Pressable onPress={() => Share.share({ message: share }).catch(() => {})} accessibilityRole="button"
          style={{ marginTop: 18, paddingHorizontal: 22, paddingVertical: 12, borderRadius: 999, backgroundColor: theme.primary }}>
          <Text style={{ fontFamily: font.semibold, color: theme.onPrimary }}>Share our story ↗</Text>
        </Pressable>
      )}
    </View>
  );
}

// ----------------------------------------------------------- level up --
function LevelUp({ pop, reduce, name }: any) {
  return (
    <View style={{ alignItems: 'center' }}>
      <View style={{ alignItems: 'center', justifyContent: 'center', width: 240, height: 240 }}>
        <Rays reduce={reduce} size={300} />
        <Animated.View style={{ transform: [{ scale: pop }] }}>
          <Medallion size={120} e="👑" />
        </Animated.View>
      </View>
      <View style={{ paddingHorizontal: 14, paddingVertical: 5, borderRadius: 999, borderWidth: 1, borderColor: brand.peach }}>
        <Text style={{ fontFamily: font.bold, fontSize: 12, letterSpacing: 2, color: brand.peach }}>LEVEL UP!</Text>
      </View>
      <T style={{ fontFamily: font.serif, fontSize: 30, lineHeight: 38, textAlign: 'center', marginTop: 10 }}>{name}</T>
      <T color={theme.muted} style={{ textAlign: 'center', marginTop: 4 }}>Tum dono ek level upar pahunch gaye 💞</T>
    </View>
  );
}

// ------------------------------------------------------------- paired --
function Paired({ reduce }: any) {
  const t = useRef(new Animated.Value(reduce ? 1 : 0)).current;
  const heart = useRef(new Animated.Value(reduce ? 1 : 0)).current;
  useEffect(() => {
    if (reduce) return;
    Animated.sequence([
      Animated.timing(t, { toValue: 1, duration: 1100, easing: Easing.inOut(Easing.cubic), useNativeDriver: true }),
      Animated.spring(heart, { toValue: 1, friction: 4, tension: 90, useNativeDriver: true }),
    ]).start();
  }, []);
  // curved path: x moves in, y dips like an arc
  const lx = t.interpolate({ inputRange: [0, 1], outputRange: [-110, -26] });
  const rx = t.interpolate({ inputRange: [0, 1], outputRange: [110, 26] });
  const y = t.interpolate({ inputRange: [0, 0.5, 1], outputRange: [0, -36, 0] });
  return (
    <View style={{ alignItems: 'center' }}>
      <View style={{ width: 280, height: 160, alignItems: 'center', justifyContent: 'center' }}>
        <Animated.Text style={{ position: 'absolute', fontSize: 56, transform: [{ translateX: lx }, { translateY: y }] }}>🧑</Animated.Text>
        <Animated.Text style={{ position: 'absolute', fontSize: 56, transform: [{ translateX: rx }, { translateY: y }] }}>👩</Animated.Text>
        <Animated.Text style={{ position: 'absolute', top: 6, fontSize: 40, opacity: heart,
          transform: [{ scale: heart.interpolate({ inputRange: [0, 1], outputRange: [0.2, 1] }) }] }}>💞</Animated.Text>
        {!reduce && [0, 1, 2, 3, 4, 5].map((i) => (
          <Animated.Text key={i} style={{ position: 'absolute', top: 30, fontSize: 14, opacity: heart.interpolate({ inputRange: [0, 0.5, 1], outputRange: [0, 1, 0.4] }),
            transform: [{ translateX: heart.interpolate({ inputRange: [0, 1], outputRange: [0, Math.cos(i) * 80] }) },
              { translateY: heart.interpolate({ inputRange: [0, 1], outputRange: [0, Math.sin(i) * 50 - 30] }) }] }}>✨</Animated.Text>
        ))}
      </View>
      <T style={{ fontFamily: font.serif, fontSize: 30, lineHeight: 38, textAlign: 'center' }}>You're linked!</T>
      <T color={theme.muted} style={{ textAlign: 'center', marginTop: 4 }}>Ab har din, chhote SNICKS — saath mein.</T>
    </View>
  );
}

// ------------------------------------------------------- mystery open --
function MysteryOpen({ pop, reduce }: any) {
  const sh = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    if (reduce) return;
    const l = Animated.loop(Animated.timing(sh, { toValue: 1, duration: 1300, easing: Easing.inOut(Easing.quad), useNativeDriver: true }));
    l.start();
    return () => l.stop();
  }, []);
  return (
    <Animated.View style={{ alignItems: 'center', transform: [{ scale: pop }] }}>
      <View style={{ width: 150, height: 200, borderRadius: 24, overflow: 'hidden', backgroundColor: theme.cardFace,
        borderWidth: 1.5, borderColor: brand.peach, alignItems: 'center', justifyContent: 'center' }}>
        <Text style={{ fontFamily: font.display, fontSize: 84, color: brand.peach }}>?</Text>
        <Animated.View style={{ position: 'absolute', top: -40, bottom: -40, width: 46, backgroundColor: 'rgba(251,244,241,0.22)',
          transform: [{ translateX: sh.interpolate({ inputRange: [0, 1], outputRange: [-140, 140] }) }, { rotate: '18deg' }] }} />
      </View>
      <T style={{ fontFamily: font.serif, fontSize: 30, lineHeight: 38, textAlign: 'center', marginTop: 18 }}>Mystery unlocked!</T>
      <T color={theme.muted} style={{ textAlign: 'center', marginTop: 4 }}>3/3 done — bonus SNICK khul gaya 🎁</T>
    </Animated.View>
  );
}

/** After a partner confirm: chain the right moments from the server reply. */
export function celebrateConfirm(celebrate: (k: Kind, d?: any) => void, r: any, title?: string, share?: string) {
  if (!r) return;
  celebrate('complete', { xp: (r.xp ?? 0) + (r.streakBonus ?? 0), streakBonus: r.streakBonus, title });
  if (r.bonus) celebrate('bonus', { amount: r.bonus });
  if (r.milestone) celebrate('milestone', { milestone: r.milestone, share });
  if (r.levelUp) celebrate('levelup', { name: r.levelUp });
  if (r.mysteryUnlocked) celebrate('mystery');
}

// --------------------------------------------------------- triggers --
const K_DAY = 'snickylink.dayIntro';
const K_DONE = 'snickylink.celebrated';

/** Show the day-start moment once per local date. */
export async function maybeDayIntro(celebrate: (k: Kind, d?: any) => void, date: string, total: number) {
  try {
    if ((await AsyncStorage.getItem(K_DAY)) === date) return;
    await AsyncStorage.setItem(K_DAY, date);
  } catch {}
  celebrate('day', { total });
}

/** Remember SNICKS already celebrated on this device (e.g. right after Confirm). */
export async function markCelebrated(ids: string[]) {
  try {
    const raw = await AsyncStorage.getItem(K_DONE);
    const seen: string[] = raw ? JSON.parse(raw) : [];
    await AsyncStorage.setItem(K_DONE, JSON.stringify([...seen, ...ids].slice(-200)));
  } catch {}
}

/** Celebrate each verified SNICK exactly once on this device (both partners). */
export async function celebrateNewlyVerified(
  celebrate: (k: Kind, d?: any) => void, snicks: any[],
) {
  try {
    const raw = await AsyncStorage.getItem(K_DONE);
    if (raw == null) {
      // first run on this device: remember what's already done, no fireworks
      const ids = snicks.filter((s) => s.state === 'VERIFIED').map((s) => s.id);
      await AsyncStorage.setItem(K_DONE, JSON.stringify(ids));
      return;
    }
    const seen: string[] = JSON.parse(raw);
    const fresh = snicks.filter((s) => s.state === 'VERIFIED' && !seen.includes(s.id));
    if (!fresh.length) return;
    const next = [...seen, ...fresh.map((s) => s.id)].slice(-200);
    await AsyncStorage.setItem(K_DONE, JSON.stringify(next));
    const xp = fresh.reduce((a, s) => a + (s.xp || 0), 0);
    celebrate('complete', { xp, title: fresh.length === 1 ? fresh[0].title : `${fresh.length} SNICKS` });
  } catch {}
}
