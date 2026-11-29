import React, { useEffect, useRef, useState } from 'react';
import { View, Image, ScrollView, Pressable, Animated, Easing } from 'react-native';
import { useLocalSearchParams, useRouter, Stack } from 'expo-router';
import { Ionicons } from '@expo/vector-icons';
import * as ImagePicker from 'expo-image-picker';
import { T, Field, Button, Err, Pill, Card, LinkText, friendly } from '../../../src/ui';
import { api } from '../../../src/api';
import { useMediaSource } from '../../../src/media';
import { useCelebrate, celebrateNewlyVerified, celebrateConfirm, markCelebrated } from '../../../src/celebrate';
import { Wiggle } from '../../../src/fun';
import { theme, font, brand } from '../../../src/theme';
import { countdown, timeOf } from '../../../src/snicks';
import { Medallion } from '../../../src/snickCard';
import { pillarOf, snickEmoji } from '../../../src/pillars';
import { untilText } from '../../../src/leagues';

// Flow (server-authoritative):
// ACTIVE      -> "Start SNICK" (only inside the 2-hour window)
// IN_PROGRESS -> do it -> "We've Done It!" (either partner)
// SUBMITTED   -> the OTHER partner taps "Confirm" -> VERIFIED + XP
export default function SnickDetail() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const router = useRouter();
  const { celebrate } = useCelebrate();
  const [snick, setSnick] = useState<any>(null);
  const [text, setText] = useState('');
  const [photo, setPhoto] = useState<string | null>(null);
  const [err, setErr] = useState('');
  const [loading, setLoading] = useState('');
  const [now, setNow] = useState(Date.now());
  const [partner, setPartner] = useState('Partner');
  const enter = useRef(new Animated.Value(0)).current;

  const sub = snick?.submission;
  const subImg = useMediaSource(sub?.media_id); // hooks before any early return

  const load = async () => {
    try {
      const s = await api.snick(id!);
      setSnick(s);
      if (s.state === 'VERIFIED') celebrateNewlyVerified(celebrate, [s]);
    } catch (e: any) {
      setErr(friendly(e.message));
    }
  };

  useEffect(() => {
    load();
    api.coupleStatus().then((c) => c.partner?.name && setPartner(c.partner.name)).catch(() => {});
    Animated.timing(enter, { toValue: 1, duration: 380, easing: Easing.out(Easing.cubic), useNativeDriver: true }).start();
  }, [id]);

  // keep both phones in sync while something is pending
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 15000);
    const pending = snick && ['SUBMITTED', 'IN_PROGRESS', 'ACTIVE'].includes(snick.state);
    const p = pending ? setInterval(load, 6000) : null;
    return () => { clearInterval(t); if (p) clearInterval(p); };
  }, [snick?.state]);

  if (!snick)
    return (
      <View style={{ flex: 1, backgroundColor: theme.bg, padding: 24 }}>
        <Err>{err}</Err>
      </View>
    );

  const st = snick.state;
  const missed = ['EXPIRED', 'FAILED'].includes(st);
  const left = snick.windowEnd - now;

  const run = async (key: string, fn: () => Promise<any>) => {
    if (loading) return; // one tap = one action
    setErr('');
    setLoading(key);
    try {
      await fn();
      await load();
    } catch (e: any) {
      setErr(friendly(e.message));
    } finally {
      setLoading('');
    }
  };

  const markDone = () =>
    run('done', async () => {
      let mediaId: string | undefined;
      if (snick.verification === 'photo') {
        if (!photo) throw new Error('media_required');
        mediaId = (await api.uploadPhoto(photo)).mediaId;
      }
      await api.submit(id!, { text, mediaId });
      api.track('snick_done', { period: snick.period, photo: !!mediaId });
    });

  return (
    <>
      <Stack.Screen options={{ title: snick.isMystery ? 'Mystery SNICK'
        : snick.period === 'WEEK' ? 'Weekly SNICK' : snick.period === 'MONTH' ? 'Monthly SNICK' : "Today's SNICK" }} />
      <ScrollView style={{ flex: 1, backgroundColor: theme.bg }}
        contentContainerStyle={{ padding: 20, paddingBottom: 40 }}
        keyboardShouldPersistTaps="handled">
        <Animated.View style={{
          opacity: enter,
          transform: [{ translateY: enter.interpolate({ inputRange: [0, 1], outputRange: [16, 0] }) },
        { scale: enter.interpolate({ inputRange: [0, 1], outputRange: [0.92, 1] }) }],
        }}>
          <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
            <Pill label={snick.isMystery && !snick.category ? '🎁 Mystery'
              : pillarOf(snick.category, snick.pillar) ? `${pillarOf(snick.category, snick.pillar)!.e} ${pillarOf(snick.category, snick.pillar)!.name}` : 'SNICK'} />
            {snick.rarity && snick.rarity !== 'NORMAL' && <Pill label={snick.rarity} />}
            <View style={{ flex: 1 }} />
            <Pill label={`+${snick.xp} XP`} color={theme.onPrimary} bg={theme.primary} />
          </View>

          <View style={{ alignItems: 'center', marginTop: 8 }}>
            <Medallion size={78} e={snickEmoji(snick)}
              tone={['ACTIVE', 'IN_PROGRESS'].includes(snick.state) ? 'glow' : 'muted'} />
          </View>
          <T style={{ marginTop: 4, fontFamily: font.display, fontSize: 30, lineHeight: 38, textAlign: 'center' }}>
            {snick.title}
          </T>
          <T style={{ fontSize: 16, lineHeight: 24, marginTop: 6, textAlign: 'center' }}>{snick.prompt}</T>
          {!!snick.identity && (
            <T style={{ fontFamily: font.serifItalic, fontSize: 16, lineHeight: 23, marginTop: 10, textAlign: 'center' }}
              color={theme.accent}>“{snick.identity}”</T>
          )}
          {!!snick.cue && !['VERIFIED', 'EXPIRED', 'FAILED'].includes(snick.state) && (
            <T v="caption" color={theme.muted} style={{ textAlign: 'center', marginTop: 6 }}>💡 Kab karein: {snick.cue}</T>
          )}

          {/* Window timer */}
          {!!snick.windowStart && !['VERIFIED', 'SUBMITTED'].includes(st) && (
            <Card style={{ marginTop: 16, flexDirection: 'row', alignItems: 'center', gap: 10, padding: 14 }}>
              <Ionicons name="time-outline" size={20} color={st === 'IN_PROGRESS' || st === 'ACTIVE' ? theme.accent : theme.muted} />
              <View style={{ flex: 1 }}>
                <T style={{ fontFamily: font.semibold }}>
                  {st === 'ACTIVE' || st === 'IN_PROGRESS'
                    ? (snick.period && snick.period !== 'DAY' ? `${untilText(snick.windowEnd)} left` : `${countdown(left)} left in the window`)
                    : st === 'LOCKED'
                      ? `Opens at ${timeOf(snick.windowStart)}`
                      : 'Window closed'}
                </T>
                <T v="caption" color={theme.muted}>
                  {snick.period === 'WEEK' ? 'Poora hafta hai — aaram se karo'
                    : snick.period === 'MONTH' ? 'Poora mahina hai — plan karke karo'
                    : `2-hour window · ${timeOf(snick.windowStart)}–${timeOf(snick.windowEnd)}`}
                </T>
              </View>
            </Card>
          )}
        </Animated.View>

        {/* ---- STEP 1: start ---- */}
        {st === 'ACTIVE' && (
          <Card style={{ marginTop: 18 }}>
            <Steps step={1} />
            <T color={theme.muted} style={{ marginTop: 10 }}>
              Start dabao, window khatam hone se pehle Snick karo, phir "We've Done It!" dabao.
              {` ${partner}`} confirm karega tab XP milega.
            </T>
            <Button title="Start SNICK" loading={loading === 'start'}
              onPress={() => run('start', async () => { await api.start(id!); api.track('snick_start', { period: snick.period }); })} />
          </Card>
        )}

        {/* ---- STEP 2: do it + mark done ---- */}
        {st === 'IN_PROGRESS' && (
          <View style={{ marginTop: 18 }}>
            <Card>
              <Steps step={2} />
              <T color={theme.muted} style={{ marginTop: 10 }}>
                {snick.startedByMe ? 'Tumne start kiya.' : `${partner} ne start kiya.`} Ab saath karo.
              </T>
            </Card>

            {snick.verification === 'partner' && (
              <Field value={text} onChangeText={setText} placeholder="Ek line likhna chaho to (optional)..."
                maxLength={200} style={{ marginTop: 14 }} />
            )}
            {snick.verification === 'text' && (
              <Field value={text} onChangeText={setText} placeholder="Kya kiya? Yahan likho..."
                multiline style={{ minHeight: 110, textAlignVertical: 'top', marginTop: 14 }} />
            )}
            {snick.verification === 'photo' && (
              <Pressable
                onPress={async () => {
                  const r = await ImagePicker.launchImageLibraryAsync({ quality: 0.7 });
                  if (!r.canceled) setPhoto(r.assets[0].uri);
                }}
                style={{
                  marginTop: 14, height: 210, borderRadius: 20, overflow: 'hidden',
                  backgroundColor: theme.card, borderWidth: 1.5, borderStyle: 'dashed',
                  borderColor: theme.line, alignItems: 'center', justifyContent: 'center',
                }}
                accessibilityLabel={photo ? 'Change photo' : 'Add photo'}
              >
                {photo ? (
                  <Image source={{ uri: photo }} style={{ width: '100%', height: '100%' }} />
                ) : (
                  <>
                    <Ionicons name="image-outline" size={34} color={theme.accent} />
                    <T color={theme.muted} style={{ marginTop: 6 }}>Tap to add a photo</T>
                  </>
                )}
              </Pressable>
            )}
            <Button title="We've Done It! ✨" loading={loading === 'done'} onPress={markDone}
              style={{ marginTop: 18 }} />
          </View>
        )}

        {/* ---- STEP 3: partner confirms ---- */}
        {st === 'SUBMITTED' && sub && (
          <Card style={{ marginTop: 18 }}>
            <Steps step={3} />
            {sub.canConfirm ? (
              <>
                <T v="title" style={{ marginTop: 10 }}>{partner} ne mark kiya hai</T>
                <T color={theme.muted} style={{ marginTop: 4 }}>
                  Tum dono ne saath kiya? Confirm karo — tab XP dono ko milega.
                </T>
                {!!sub.text && (
                  <Card strong style={{ marginTop: 12 }}><T>“{sub.text}”</T></Card>
                )}
                {!!subImg && (
                  <Image source={{ uri: subImg }} style={{ height: 200, borderRadius: 16, marginTop: 12 }} />
                )}
                <Button title="Confirm ✓" loading={loading === 'confirm'}
                  onPress={() => run('confirm', async () => {
                    const r = await api.confirm(sub.id);
                    await markCelebrated([snick.id]);
                    api.track('snick_confirm', { period: snick.period });
                    celebrateConfirm(celebrate, r?.xp != null ? r : { xp: snick.xp }, snick.title,
                      `${snick.title} — done together on SnickyLink 💞`);
                  })} />
              </>
            ) : (
              <>
                <T v="title" style={{ marginTop: 10 }}>Sent</T>
                <T color={theme.muted} style={{ marginTop: 4 }}>
                  {partner} ke confirm karne ka wait hai. Confirm hote hi XP dono ko milega.
                </T>
                <WaitingDots />
              </>
            )}
          </Card>
        )}

        {/* ---- done ---- */}
        {st === 'VERIFIED' && (
          <Card strong style={{ marginTop: 18, alignItems: 'center' }}>
            <Medallion size={70} e="💞" />
            <T style={{ fontFamily: font.serif, fontSize: 26, lineHeight: 33 }}>Done together!</T>
            <T color={theme.xp} style={{ fontFamily: font.bold, fontSize: 22, marginTop: 4 }}>
              +{snick.xp} XP
            </T>
            {!!sub?.text && <T color={theme.muted} style={{ marginTop: 6 }}>“{sub.text}”</T>}
            {!!subImg && (
              <Image source={{ uri: subImg }} style={{ height: 200, width: '100%', borderRadius: 16, marginTop: 12 }} />
            )}
          </Card>
        )}

        {missed && (
          <Card style={{ marginTop: 18, flexDirection: 'row', alignItems: 'center', gap: 14, opacity: 0.92 }}>
            <Wiggle deg={8} period={3200}><T style={{ fontSize: 40 }}>🥺</T></Wiggle>
            <View style={{ flex: 1 }}>
              <T v="title">Ye window nikal gayi</T>
              <T color={theme.muted} style={{ marginTop: 4 }}>
                Koi baat nahi — guilt nahi, bas agla SNICK saath pakadte hain. 🤍
              </T>
            </View>
          </Card>
        )}

        {st === 'LOCKED' && snick.locked && (
          <Card style={{ marginTop: 18 }}><T color={theme.muted}>{snick.prompt}</T></Card>
        )}

        <Err>{err}</Err>

        {(st === 'ACTIVE' || st === 'IN_PROGRESS') && (
          <LinkText title="Skip this SNICK" onPress={() => router.back()} />
        )}

        <T v="caption" color={theme.muted} style={{ textAlign: 'center', marginTop: 24 }}>
          {snick.period === 'WEEK' ? `Weekly SNICK • ${(snick.slot ?? 10) - 9} of ${snick.total ?? 2}`
            : snick.period === 'MONTH' ? 'Monthly SNICK'
            : `Daily SNICK • ${(snick.slot ?? 0) + 1} of ${snick.total ?? 4}`}
        </T>
      </ScrollView>
    </>
  );
}

const STEP_LABELS = ['Start', 'Do it', 'Partner confirms'];
function Steps({ step }: { step: number }) {
  // the line fills smoothly to the current step; each finished dot pops
  const fill = useRef(new Animated.Value(Math.max(0, step - 2))).current;
  const pop = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    Animated.timing(fill, { toValue: step - 1, duration: 600, easing: Easing.out(Easing.cubic), useNativeDriver: false }).start();
    pop.setValue(0);
    Animated.spring(pop, { toValue: 1, friction: 4, tension: 120, useNativeDriver: true }).start();
  }, [step]);
  return (
    <View style={{ flexDirection: 'row', alignItems: 'center' }}>
      {STEP_LABELS.map((l, i) => {
        const n = i + 1;
        const on = n <= step;
        return (
          <React.Fragment key={l}>
            <View style={{ alignItems: 'center', width: 76 }}>
              <Animated.View style={{
                width: 26, height: 26, borderRadius: 13, alignItems: 'center', justifyContent: 'center',
                backgroundColor: on ? theme.primary : 'transparent',
                borderWidth: 1.5, borderColor: on ? theme.primary : theme.line,
                transform: [{ scale: n === step ? pop.interpolate({ inputRange: [0, 1], outputRange: [0.6, 1] }) : 1 }],
              }}>
                {n < step
                  ? <Ionicons name="checkmark" size={14} color={theme.onPrimary} />
                  : <T v="caption" color={on ? theme.onPrimary : theme.muted} style={{ fontFamily: font.semibold }}>{n}</T>}
              </Animated.View>
              <T v="caption" color={n === step ? theme.accent : theme.muted}
                style={{ marginTop: 4, textAlign: 'center', fontSize: 11 }}>{l}</T>
            </View>
            {n < 3 && (
              <View style={{ flex: 1, height: 2, marginBottom: 18, backgroundColor: theme.line }}>
                <Animated.View style={{ height: 2, backgroundColor: theme.primary,
                  width: fill.interpolate({ inputRange: [i, i + 1], outputRange: ['0%', '100%'], extrapolate: 'clamp' }) }} />
              </View>
            )}
          </React.Fragment>
        );
      })}
    </View>
  );
}

function WaitingDots() {
  const v = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    const loop = Animated.loop(Animated.timing(v, { toValue: 1, duration: 1200, useNativeDriver: true }));
    loop.start();
    return () => loop.stop();
  }, []);
  return (
    <View style={{ flexDirection: 'row', gap: 8, marginTop: 14, justifyContent: 'center' }}>
      {[0, 1, 2].map((i) => (
        <Animated.View key={i} style={{
          width: 10, height: 10, borderRadius: 5, backgroundColor: theme.accent,
          opacity: v.interpolate({
            inputRange: [0, (i + 0.5) / 3, 1],
            outputRange: [0.25, 1, 0.25],
          }),
        }} />
      ))}
    </View>
  );
}
