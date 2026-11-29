// Couple avatars: 6 cartoon presets drawn with plain Views (no image assets),
// or the couple's own photo ("media:<id>"). Backgrounds/outfits use only the
// brand palette; skin and hair use natural illustration tones.
import React, { useState } from 'react';
import { View, Image, Text, Pressable, Modal, ActivityIndicator, ScrollView } from 'react-native';
import * as ImagePicker from 'expo-image-picker';
import { brand, tint, theme, font } from './theme';
import { useMediaSource } from './media';
import { api } from './api';
import { friendly } from './ui';

// The couple illustrations supplied by the team (snickylink-couple-jpegs,
// 20 images). "preset:N" picks image N; older saved values 1-6 still work.
export const COUPLE_IMAGES = [
  require('../assets/couples/couple-01.jpg'),
  require('../assets/couples/couple-02.jpg'),
  require('../assets/couples/couple-03.jpg'),
  require('../assets/couples/couple-04.jpg'),
  require('../assets/couples/couple-05.jpg'),
  require('../assets/couples/couple-06.jpg'),
  require('../assets/couples/couple-07.jpg'),
  require('../assets/couples/couple-08.jpg'),
  require('../assets/couples/couple-09.jpg'),
  require('../assets/couples/couple-10.jpg'),
  require('../assets/couples/couple-11.jpg'),
  require('../assets/couples/couple-12.jpg'),
  require('../assets/couples/couple-13.jpg'),
  require('../assets/couples/couple-14.jpg'),
  require('../assets/couples/couple-15.jpg'),
  require('../assets/couples/couple-16.jpg'),
  require('../assets/couples/couple-17.jpg'),
  require('../assets/couples/couple-18.jpg'),
  require('../assets/couples/couple-19.jpg'),
  require('../assets/couples/couple-20.jpg'),
];
export const PRESETS = COUPLE_IMAGES.map((src, i) => ({ name: `Couple ${i + 1}`, src }));

/** Couple illustration in a circle (faces kept in frame: zoomed toward the top). */
export function CartoonCouple({ preset = 1, size = 96 }: { preset?: number; size?: number }) {
  const src = COUPLE_IMAGES[((preset - 1) % COUPLE_IMAGES.length + COUPLE_IMAGES.length) % COUPLE_IMAGES.length];
  const z = size * 1.28;
  return (
    <View style={{ width: size, height: size, borderRadius: size / 2, overflow: 'hidden', backgroundColor: brand.blush }}>
      <Image source={src} resizeMode="cover" accessibilityIgnoresInvertColors
        style={{ position: 'absolute', width: z, height: z, left: (size - z) / 2, top: -size * 0.02 }} />
    </View>
  );
}

/** Square-ish tile version for pickers (whole illustration visible). */
export function CoupleTile({ preset = 1, w = 74, h = 84 }: { preset?: number; w?: number; h?: number }) {
  const src = COUPLE_IMAGES[((preset - 1) % COUPLE_IMAGES.length + COUPLE_IMAGES.length) % COUPLE_IMAGES.length];
  return (
    <View style={{ width: w, height: h, borderRadius: 20, overflow: 'hidden', backgroundColor: brand.blush }}>
      <Image source={src} resizeMode="cover" style={{ width: w, height: h }} />
    </View>
  );
}

/** "preset:N" -> cartoon, "media:<id>" -> photo, empty -> preset 1. */
export function CoupleAvatar({ value, size = 96, ring = true }: { value?: string | null; size?: number; ring?: boolean }) {
  const mediaId = value?.startsWith('media:') ? value.slice(6) : null;
  const src = useMediaSource(mediaId);
  const preset = value?.startsWith('preset:') ? Number(value.slice(7)) || 1 : 1;
  const inner = mediaId
    ? (src ? <Image source={{ uri: src }} style={{ width: size, height: size, borderRadius: size / 2 }} />
           : <View style={{ width: size, height: size, borderRadius: size / 2, backgroundColor: theme.card }} />)
    : <CartoonCouple preset={preset} size={size} />;
  if (!ring) return inner;
  return (
    <View style={{ padding: Math.max(2, size * 0.035), borderRadius: size, backgroundColor: brand.peach }}>
      {inner}
    </View>
  );
}

export function AvatarPicker({ visible, current, onClose, onSaved }: any) {
  const [busy, setBusy] = useState('');
  const [err, setErr] = useState('');
  const save = async (value: string) => {
    setErr('');
    setBusy(value);
    try {
      await api.updateCouple({ avatar: value });
      await onSaved?.();
      onClose();
    } catch (e: any) {
      setErr(friendly(e.message));
    } finally {
      setBusy('');
    }
  };
  const upload = async () => {
    setErr('');
    try {
      const r = await ImagePicker.launchImageLibraryAsync({
        quality: 0.7, allowsEditing: true, aspect: [1, 1], mediaTypes: ['images'] as any,
      });
      if (r.canceled || !r.assets?.[0]) return;
      setBusy('upload');
      const { mediaId } = await api.uploadPhoto(r.assets[0].uri);
      await save(`media:${mediaId}`);
    } catch (e: any) {
      setErr(friendly(e.message));
      setBusy('');
    }
  };
  return (
    <Modal visible={visible} transparent animationType="fade" onRequestClose={onClose}>
      <Pressable onPress={onClose} style={{ flex: 1, backgroundColor: tint.inkA(0.6), justifyContent: 'flex-end' }}>
        <Pressable style={{ backgroundColor: theme.bg, borderTopLeftRadius: 28, borderTopRightRadius: 28,
          padding: 22, paddingBottom: 34 }}>
          <View style={{ alignSelf: 'center', width: 44, height: 5, borderRadius: 3, backgroundColor: theme.line }} />
          <Text style={{ fontFamily: font.serifBold, fontSize: 22, color: theme.text, marginTop: 14 }}>
            Choose your couple look ✨
          </Text>
          <Text style={{ fontFamily: font.regular, fontSize: 13, color: theme.muted, marginTop: 2 }}>
            Pick an illustration, or put your own photo.
          </Text>
          <ScrollView style={{ maxHeight: 380, marginTop: 16 }} showsVerticalScrollIndicator={false}>
          <View style={{ flexDirection: 'row', flexWrap: 'wrap', justifyContent: 'space-between', rowGap: 14 }}>
            {PRESETS.map((p, i) => {
              const v = `preset:${i + 1}`;
              const on = current === v || (!current && i === 0);
              return (
                <Pressable key={v} onPress={() => save(v)} accessibilityRole="button"
                  accessibilityLabel={p.name}
                  style={({ pressed }) => ({ width: '31%', alignItems: 'center', transform: [{ scale: pressed ? 0.95 : 1 }] })}>
                  <View style={{ padding: 3, borderRadius: 60, borderWidth: 2.5,
                    borderColor: on ? theme.accent : 'transparent' }}>
                    <CartoonCouple preset={i + 1} size={86} />
                    {busy === v && <ActivityIndicator style={{ position: 'absolute', top: 36, left: 36 }} color={brand.blush} />}
                  </View>
                </Pressable>
              );
            })}
          </View>
          </ScrollView>
          <Pressable onPress={upload} disabled={!!busy} accessibilityRole="button"
            style={({ pressed }) => ({
              marginTop: 18, height: 52, borderRadius: 16, alignItems: 'center', justifyContent: 'center',
              flexDirection: 'row', gap: 8, backgroundColor: theme.primary, opacity: pressed ? 0.85 : 1,
            })}>
            {busy === 'upload'
              ? <ActivityIndicator color={theme.onPrimary} />
              : <Text style={{ fontFamily: font.semibold, fontSize: 15, color: theme.onPrimary }}>📷  Use our own photo</Text>}
          </Pressable>
          {!!err && <Text style={{ fontFamily: font.regular, color: theme.accent, marginTop: 10 }}>{err}</Text>}
        </Pressable>
      </Pressable>
    </Modal>
  );
}
