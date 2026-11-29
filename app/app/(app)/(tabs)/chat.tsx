// Couple chat — minimal, dual-tone: my bubbles in the primary tone,
// partner's on the surface tone; outlined chrome, no colour bands.
import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  View, Text, FlatList, KeyboardAvoidingView, Platform, Pressable, Modal, TextInput, Keyboard, Linking, Alert,
  Dimensions,
} from 'react-native';
import { useFocusEffect } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Field, Button, Err, P } from '../../../src/ui';
import { api } from '../../../src/api';
import { useAuth } from '../../../src/auth';
import { encrypt, decrypt, initKey, hasPassphrase, setPassphrase } from '../../../src/crypto';
import { callRoomUrl } from '../../../src/calls';
import { theme, brand, tint, font } from '../../../src/theme';
import { CoupleAvatar } from '../../../src/avatars';
import { Emoji, Pop, Float } from '../../../src/fun';

const QUICK = ['💗', '🥰', '😂', '🔥', '🙈', '🤗'];
const TTLS: { label: string; v: number | null }[] = [
  { label: 'Keeps', v: null }, { label: '1h', v: 3600 }, { label: '24h', v: 86400 },
];

const hhmm = (ms: number) => new Date(ms).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
function dayLabel(ms: number) {
  const d = new Date(ms); const t = new Date();
  const y = new Date(); y.setDate(t.getDate() - 1);
  if (d.toDateString() === t.toDateString()) return 'Today';
  if (d.toDateString() === y.toDateString()) return 'Yesterday';
  return d.toLocaleDateString([], { day: 'numeric', month: 'short' });
}

export default function Chat() {
  const insets = useSafeAreaInsets();
  const { user, couple } = useAuth();
  const [items, setItems] = useState<any[]>([]);
  const [partner, setPartner] = useState<string>('Partner');
  const [draft, setDraft] = useState('');
  const [ttl, setTtl] = useState(0);
  const [locked, setLocked] = useState(false);
  const [phraseOpen, setPhraseOpen] = useState(false);
  const [pass1, setPass1] = useState('');
  const [pass2, setPass2] = useState('');
  const [phraseErr, setPhraseErr] = useState('');
  const [sendErr, setSendErr] = useState('');
  const [, setTick] = useState(0);
  const listRef = useRef<any>(null);
  const lastH = useRef(0);
  const [kb, setKb] = useState(false);
  // Android edge-to-edge: the window is NOT resized for the keyboard, so lift
  // the chat by the keyboard height ourselves (minus any resize that did happen).
  const [kbPad, setKbPad] = useState(0);
  useEffect(() => {
    const baseH = Dimensions.get('window').height;
    const a = Keyboard.addListener('keyboardDidShow', (e) => {
      setKb(true);
      if (Platform.OS === 'android') {
        const shrunk = Math.max(0, baseH - Dimensions.get('window').height);
        // keyboard top edge (incl. suggestion strip) measured from the screen bottom
        const fromTop = Dimensions.get('screen').height - (e.endCoordinates?.screenY ?? Dimensions.get('screen').height);
        setKbPad(Math.max(0, Math.max(fromTop, e.endCoordinates?.height || 0) - shrunk));
      }
    });
    const b = Keyboard.addListener('keyboardDidHide', () => { setKb(false); setKbPad(0); });
    return () => { a.remove(); b.remove(); };
  }, []);

  // decrypt each message once (decrypting the whole list on every render and
  // every keystroke made the screen stutter)
  const plain = useRef(new Map<string, string>());
  const sig = useRef('');
  const textOf = (m: any) => {
    let t = plain.current.get(m.id);
    if (t === undefined) {
      t = decrypt(m.ciphertext);
      if (t !== '[locked]') plain.current.set(m.id, t);
    }
    return t;
  };
  const load = async () => {
    try {
      const r = await api.messages(0);
      const list = r.items || [];
      const s = list.map((m: any) => `${m.id}${m.read_at ? 'r' : ''}`).join(',');
      if (s !== sig.current) {           // only re-render when something changed
        sig.current = s;
        setItems(list);
        if (list.some((m: any) => m.sender_id !== user?.id && !m.read_at)) api.markRead().catch(() => {});
      }
    } catch {}
  };

  useFocusEffect(useCallback(() => {
    if (!couple?.id) return;
    initKey(couple.id).then(async () => {
      plain.current.clear();
      setLocked(!(await hasPassphrase())); setTick((x) => x + 1);
    });
    api.coupleStatus().then((c) => c.partner?.name && setPartner(c.partner.name)).catch(() => {});
    sig.current = '';
    load();
    const t = setInterval(load, 5000);
    return () => clearInterval(t);
  }, [couple?.id]));

  const [saving, setSaving] = useState(false);
  const savePhrase = async () => {
    setPhraseErr('');
    if (pass1 !== pass2) return setPhraseErr('Dono phrases same nahi hain.');
    setSaving(true);
    await new Promise((r) => setTimeout(r, 60)); // paint the spinner before the one-time key setup
    try {
      await setPassphrase(pass1);
      plain.current.clear();
      setPhraseOpen(false); setPass1(''); setPass2(''); setLocked(false); setTick((x) => x + 1);
    } catch (e: any) {
      setPhraseErr(e.message);
    } finally {
      setSaving(false);
    }
  };

  const send = async (text: string) => {
    const body = text.trim();
    if (!body) return;
    let ciphertext: string;
    try {
      ciphertext = encrypt(body).ciphertext;
    } catch (e: any) {
      setSendErr(e.message);
      setPhraseOpen(true);
      return;
    }
    setDraft(''); setSendErr('');
    try {
      await api.sendMessage({ ciphertext, ttlSeconds: TTLS[ttl].v });
    } catch (e: any) {
      setSendErr(e.message);
    }
    load();
  };

  // Voice / video call: opens a private Jitsi Meet room unique to this couple
  // and drops a "join me" message in the chat so the partner can tap in.
  const startCall = (video: boolean) => {
    if (!couple?.id) return;
    const url = callRoomUrl(couple.id, video);
    const go = async () => {
      api.track(video ? 'call_video' : 'call_voice');
      if (!locked) {
        try { await send(`${video ? '🎥 Video' : '📞 Voice'} call — join me: ${url}`); } catch {}
      }
      Linking.openURL(url).catch(() => Alert.alert('Call', 'Call open nahi ho paaya. Internet check karo.'));
    };
    Alert.alert(video ? '🎥 Video call' : '📞 Voice call',
      `${partner} ko chat me call link chala jayega, phir call khulegi.`,
      [{ text: 'Cancel', style: 'cancel' }, { text: 'Call now', onPress: go }]);
  };

  // tones: my bubbles in the primary tone, partner's on the surface tone
  const mineBg = theme.primary;
  const mineInk = theme.onPrimary;
  const theirBg = theme.surface;
  const hasText = !!draft.trim();

  const rows: any[] = [];
  let lastDay = '';
  for (const m of items) {
    const d = dayLabel(m.created_at);
    if (d !== lastDay) { rows.push({ id: `d-${d}`, day: d }); lastDay = d; }
    rows.push(m);
  }

  return (
    <KeyboardAvoidingView style={{ flex: 1, backgroundColor: theme.bg, paddingBottom: kbPad }}
      behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
      {/* header (reference): serif title + partner card */}
      <View style={{ paddingTop: insets.top + 10, paddingBottom: 10, paddingHorizontal: 16, backgroundColor: theme.bg }}>
        <View style={{ flexDirection: 'row', alignItems: 'flex-start' }}>
          <View style={{ flex: 1 }}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
              <Text style={{ fontFamily: font.display, fontSize: 34, lineHeight: 42, color: theme.text }}>Chat</Text>
              <Text style={{ fontSize: 26 }}>💗</Text>
            </View>
            <Text style={{ fontFamily: font.regular, fontSize: 13.5, color: theme.muted }}>Real conversations. A closer you.</Text>
          </View>
          <Pressable onPress={() => setPhraseOpen(true)} accessibilityLabel="Secret phrase" hitSlop={8}
            style={({ pressed }) => ({ flexDirection: 'row', alignItems: 'center', gap: 6, paddingHorizontal: 14, height: 40,
              borderRadius: 20, backgroundColor: theme.surface, borderWidth: 1, borderColor: theme.line, opacity: pressed ? 0.6 : 1 })}>
            <Emoji e="🔑" size={15} />
            <Text style={{ fontFamily: font.semibold, fontSize: 12.5, color: theme.text }}>Phrase</Text>
          </Pressable>
        </View>
        <View style={{ marginTop: 12, flexDirection: 'row', alignItems: 'center', gap: 12, padding: 12, borderRadius: 26,
          backgroundColor: theme.surface, borderWidth: 1, borderColor: theme.cardBorder }}>
          <CoupleAvatar value={couple?.avatar} size={48} />
          <View style={{ flex: 1 }}>
            <Text style={{ fontFamily: font.display, fontSize: 19, color: theme.text }} numberOfLines={1}>{partner}</Text>
            <Text style={{ fontFamily: font.regular, fontSize: 12, color: theme.muted, marginTop: 1 }}>
              {locked ? '🔒 Locked · set secret phrase' : '🔒 End-to-end encrypted 💚'}
            </Text>
          </View>
          <CallBtn e="📞" label="Voice call" onPress={() => startCall(false)} />
          <CallBtn e="🎥" label="Video call" onPress={() => startCall(true)} />
        </View>
      </View>

      {/* locked banner */}
      {locked && (
        <Pressable onPress={() => setPhraseOpen(true)} style={{ margin: 12, marginBottom: 0, padding: 14, borderRadius: 16,
          flexDirection: 'row', alignItems: 'center', gap: 12, borderWidth: 1, borderColor: theme.cardBorder,
          backgroundColor: theme.surface }}>
          <Emoji e="🔐" size={24} />
          <View style={{ flex: 1 }}>
            <Text style={{ fontFamily: font.semibold, fontSize: 14, color: theme.text }}>Set your secret phrase</Text>
            <Text style={{ fontFamily: font.regular, fontSize: 12, color: theme.muted, marginTop: 1 }}>
              Dono phones pe same phrase — phir chat khulegi.
            </Text>
          </View>
          <Text style={{ fontFamily: font.semibold, fontSize: 13, color: theme.accent }}>Set ›</Text>
        </Pressable>
      )}

      <FlatList
        ref={listRef}
        data={rows}
        keyExtractor={(m) => m.id}
        keyboardShouldPersistTaps="handled"
        contentContainerStyle={{ paddingHorizontal: 14, paddingTop: 12, paddingBottom: 6, flexGrow: 1,
          justifyContent: rows.length ? 'flex-end' : 'center' }}
        onContentSizeChange={(_, h) => { if (h !== lastH.current) { lastH.current = h; listRef.current?.scrollToEnd({ animated: false }); } }}
        removeClippedSubviews
        initialNumToRender={20}
        windowSize={9}
        ListEmptyComponent={
          <View style={{ alignItems: 'center', paddingVertical: 40 }}>
            <Float><Emoji e="💌" size={48} /></Float>
            <Text style={{ fontFamily: font.bold, fontSize: 17, color: theme.text, marginTop: 10 }}>
              Say hi to {partner}
            </Text>
            <Text style={{ fontFamily: font.regular, fontSize: 13, color: theme.muted, marginTop: 4 }}>
              Ek emoji se shuru karo 👇
            </Text>
          </View>
        }
        renderItem={({ item, index }) => {
          if (item.day) {
            return (
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10, marginVertical: 12 }}>
                <View style={{ flex: 1, height: 1, backgroundColor: theme.line }} />
                <Text style={{ fontFamily: font.medium, fontSize: 11, color: theme.muted }}>{item.day}</Text>
                <View style={{ flex: 1, height: 1, backgroundColor: theme.line }} />
              </View>
            );
          }
          const mine = item.sender_id === user?.id;
          const raw = textOf(item);
          const sealed = raw === '[unreadable]' || raw === '[locked]';
          const text = sealed ? (raw === '[locked]' ? 'Locked — set your secret phrase' : 'Sent with an old phrase') : raw;
          const onlyEmoji = !sealed && text.length > 0 && text.length <= 12
            && !/[A-Za-z0-9ऀ-ॿ.,!?'"()-]/.test(text);
          const next = rows[index + 1];
          const tail = !next || next.day || next.sender_id !== item.sender_id;
          return (
            <View style={{ alignSelf: mine ? 'flex-end' : 'flex-start', maxWidth: '80%', marginBottom: tail ? 10 : 3 }}>
              {onlyEmoji ? (
                <Text style={{ fontSize: 38, textAlign: mine ? 'right' : 'left' }}>{text}</Text>
              ) : sealed ? (
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6, paddingHorizontal: 12, paddingVertical: 8,
                  borderRadius: 18, borderWidth: 1, borderStyle: 'dashed', borderColor: theme.line }}>
                  <Text style={{ fontSize: 12 }}>🔒</Text>
                  <Text style={{ fontFamily: font.regular, fontSize: 13, color: theme.muted }}>{text}</Text>
                </View>
              ) : (
                <View style={{
                  backgroundColor: mine ? mineBg : theirBg, paddingHorizontal: 14, paddingVertical: 9,
                  borderRadius: 20, borderBottomRightRadius: mine && tail ? 6 : 20,
                  borderBottomLeftRadius: !mine && tail ? 6 : 20,
                  borderWidth: mine ? 0 : 1, borderColor: theme.line,
                }}>
                  <Text style={{ fontFamily: font.regular, fontSize: 15, lineHeight: 21, color: mine ? mineInk : theme.text }}
                    onPress={/https:\/\/meet\.jit\.si\//.test(text) ? () => Linking.openURL(text.match(/https:\/\/\S+/)![0]).catch(() => {}) : undefined}>
                    {text}
                  </Text>
                  {/https:\/\/meet\.jit\.si\//.test(text) && (
                    <Text style={{ fontFamily: font.semibold, fontSize: 13, marginTop: 4, color: mine ? mineInk : theme.accent }}>
                      Tap to join ›
                    </Text>
                  )}
                </View>
              )}
              {tail && (
                <Text style={{ fontFamily: font.regular, fontSize: 10.5, color: theme.muted, marginTop: 3,
                  alignSelf: mine ? 'flex-end' : 'flex-start' }}>
                  {hhmm(item.created_at)}
                  {item.expires_at ? ' · ⏳' : ''}
                  {mine && item.read_at ? ' · Seen' : ''}
                </Text>
              )}
            </View>
          );
        }}
      />

      {!!sendErr && <View style={{ paddingHorizontal: 16 }}><Err>{sendErr}</Err></View>}

      {/* composer (extra bottom space keeps it clear of the raised Snicks button) */}
      <View style={{ paddingHorizontal: 12, paddingTop: 8, paddingBottom: kb ? 8 : 26,
        borderTopWidth: 1, borderTopColor: theme.line, backgroundColor: theme.bg }}>
        {!hasText && !locked && (
          <View style={{ flexDirection: 'row', gap: 8, marginBottom: 8 }}>
            {QUICK.map((e) => (
              <Pressable key={e} onPress={() => send(e)} accessibilityLabel={`Send ${e}`}
                style={({ pressed }) => ({ flex: 1, height: 38, borderRadius: 12, alignItems: 'center', justifyContent: 'center',
                  borderWidth: 1, borderColor: theme.line, transform: [{ scale: pressed ? 0.9 : 1 }] })}>
                <Text style={{ fontSize: 19 }}>{e}</Text>
              </Pressable>
            ))}
          </View>
        )}
        <View style={{ flexDirection: 'row', alignItems: 'flex-end', gap: 8 }}>
          <Pressable onPress={() => setTtl((ttl + 1) % TTLS.length)} accessibilityLabel="Disappearing messages"
            style={{ height: 44, paddingHorizontal: 12, borderRadius: 22, alignItems: 'center', justifyContent: 'center',
              flexDirection: 'row', gap: 4, borderWidth: 1, borderColor: ttl ? theme.accent : theme.line }}>
            <Emoji e="⏳" size={14} />
            <Text style={{ fontFamily: font.medium, fontSize: 12, color: ttl ? theme.accent : theme.muted }}>
              {ttl ? TTLS[ttl].label : 'Off'}
            </Text>
          </Pressable>
          <TextInput
            value={draft}
            onChangeText={setDraft}
            editable={!locked}
            multiline
            placeholder={locked ? 'Chat is locked' : 'Message…'}
            placeholderTextColor={theme.muted}
            style={{ flex: 1, minHeight: 44, maxHeight: 120, borderRadius: 22, paddingHorizontal: 16,
              paddingTop: 11, paddingBottom: 11, fontFamily: font.regular, fontSize: 15, color: theme.text,
              backgroundColor: theme.surface, borderWidth: 1, borderColor: theme.line, textAlignVertical: 'center' }}
          />
          <Pressable onPress={() => send(draft)} disabled={!hasText} accessibilityLabel="Send"
            style={({ pressed }) => ({ width: 44, height: 44, borderRadius: 22, alignItems: 'center',
              justifyContent: 'center', backgroundColor: hasText ? theme.primary : 'transparent',
              borderWidth: hasText ? 0 : 1, borderColor: theme.line, transform: [{ scale: pressed ? 0.9 : 1 }] })}>
            <Text style={{ fontSize: 17, color: hasText ? theme.onPrimary : theme.muted, marginLeft: 2 }}>➤</Text>
          </Pressable>
        </View>
      </View>

      <Modal visible={phraseOpen} transparent animationType="fade" onRequestClose={() => setPhraseOpen(false)}>
        <View style={{ flex: 1, backgroundColor: theme.scrim, justifyContent: 'center', padding: 24 }}>
          <Pop>
            <View style={{ backgroundColor: theme.bg, borderRadius: 22, padding: 20, borderWidth: 1, borderColor: theme.line }}>
              <Text style={{ fontFamily: font.bold, color: theme.text, fontSize: 20 }}>🔑 Secret phrase</Text>
              <P style={{ marginTop: 8 }}>
                Dono phones pe yahi phrase set karo — saamne baith ke, chat se nahi.
                Isi se messages seal hote hain.
              </P>
              <Field value={pass1} onChangeText={setPass1} placeholder="Secret phrase (8+)" secureTextEntry />
              <Field value={pass2} onChangeText={setPass2} placeholder="Repeat" secureTextEntry />
              <Err>{phraseErr}</Err>
              <Button title={saving ? 'Securing chat… (one time)' : 'Save phrase'} loading={saving} onPress={savePhrase} />
              <Button title="Cancel" variant="ghost" onPress={() => setPhraseOpen(false)} />
            </View>
          </Pop>
        </View>
      </Modal>
    </KeyboardAvoidingView>
  );
}

const CallBtn = ({ e, label, onPress }: any) => (
  <Pressable onPress={onPress} accessibilityRole="button" accessibilityLabel={label} hitSlop={4}
    style={({ pressed }) => ({ width: 44, height: 44, borderRadius: 22, alignItems: 'center', justifyContent: 'center',
      backgroundColor: tint.peachA(theme.mode === 'light' ? 0.3 : 0.14), transform: [{ scale: pressed ? 0.9 : 1 }] })}>
    <Text style={{ fontSize: 19 }}>{e}</Text>
  </Pressable>
);
