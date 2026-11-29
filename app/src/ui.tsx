import React from 'react';
import {
  Text, TextInput, Pressable, View, ActivityIndicator, Image, ScrollView,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { theme, font, type, brand, radius, softShadow } from './theme';

// ----------------------------------------------------------------- layout --
export const Screen = ({ children, style, scroll }: any) => {
  const insets = useSafeAreaInsets();
  const pad = { paddingTop: 24, paddingBottom: 24 + insets.bottom };
  if (scroll)
    return (
      <ScrollView
        style={{ flex: 1, backgroundColor: theme.bg }}
        contentContainerStyle={[{ padding: 24 }, pad, style]}
        keyboardShouldPersistTaps="handled"
      >
        {children}
      </ScrollView>
    );
  return (
    <View style={[{ flex: 1, backgroundColor: theme.bg, padding: 24 }, pad, style]}>
      {children}
    </View>
  );
};

// ------------------------------------------------------------------- text --
export const T = ({ v = 'body', color, style, children, ...rest }: any) => (
  <Text
    {...rest}
    style={[(type as any)[v], { color: color ?? theme.text }, style]}
  >
    {children}
  </Text>
);

export const H1 = ({ children, style }: any) => (
  <T v="display" style={[{ marginBottom: 8 }, style]}>{children}</T>
);
export const P = ({ children, style }: any) => (
  <T color={theme.muted} style={[{ fontSize: 15, lineHeight: 22 }, style]}>{children}</T>
);
export const Label = ({ children, style }: any) => (
  <T v="caption" color={theme.muted} style={[{ marginTop: 18, marginBottom: 2 }, style]}>
    {children}
  </T>
);

// ----------------------------------------------------------------- inputs --
export const Field = (props: any) => (
  <TextInput
    {...props}
    placeholderTextColor={theme.muted}
    style={[
      {
        backgroundColor: theme.card,
        borderWidth: 1,
        borderColor: props.invalid ? theme.soft : theme.line,
        borderRadius: 16,
        paddingHorizontal: 16,
        paddingVertical: 13,
        color: theme.text,
        fontSize: 15,
        fontFamily: font.regular,
        marginTop: 8,
      },
      props.style,
    ]}
  />
);

export const Button = ({
  title, onPress, loading, variant = 'solid', disabled, style, icon,
}: any) => {
  const solid = variant === 'solid';
  const outline = variant === 'outline' || variant === 'ghost';
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={title}
      onPress={onPress}
      disabled={loading || disabled}
      style={({ pressed }) => [
        {
          borderRadius: 999,
          paddingVertical: 15,
          paddingHorizontal: 22,
          alignItems: 'center',
          justifyContent: 'center',
          flexDirection: 'row',
          gap: 8,
          marginTop: 14,
          backgroundColor: solid ? theme.primary : 'transparent',
          borderWidth: outline ? 1.5 : 0,
          borderColor: theme.accent,
          transform: [{ scale: pressed ? 0.98 : 1 }],
          opacity: disabled ? 0.5 : 1,
        },
        style,
      ]}
    >
      {loading ? (
        <ActivityIndicator color={solid ? theme.onPrimary : theme.accent} />
      ) : (
        <>
          {icon}
          <Text style={[type.button, { color: solid ? theme.onPrimary : theme.accent }]}>
            {title}
          </Text>
        </>
      )}
    </Pressable>
  );
};

export const LinkText = ({ title, onPress, color, style }: any) => (
  <Pressable onPress={onPress} hitSlop={10} accessibilityRole="button">
    <T
      style={[{ textAlign: 'center', marginTop: 14, fontFamily: font.medium }, style]}
      color={color ?? theme.muted}
    >
      {title}
    </T>
  </Pressable>
);

export const Err = ({ children }: any) =>
  children ? (
    <T style={{ marginTop: 12 }} color={theme.soft}>{String(children)}</T>
  ) : null;

// ------------------------------------------------------------ containers --
export const Card = ({ children, style, onPress, strong }: any) => {
  const base = {
    backgroundColor: strong ? theme.cardStrong : theme.surface,
    borderRadius: radius.card,
    padding: 18,
    borderWidth: 1,
    borderColor: theme.mode === 'light' ? 'rgba(107,43,60,0.05)' : 'rgba(232,185,156,0.12)',
    ...softShadow(1),
  };
  if (onPress)
    return (
      <Pressable
        onPress={onPress}
        style={({ pressed }) => [base, { transform: [{ scale: pressed ? 0.985 : 1 }] }, style]}
      >
        {children}
      </Pressable>
    );
  return <View style={[base, style]}>{children}</View>;
};

export const Chip = ({ label, selected, onPress, icon }: any) => (
  <Pressable
    onPress={onPress}
    accessibilityRole="button"
    accessibilityState={{ selected: !!selected }}
    style={{
      flexDirection: 'row', alignItems: 'center', gap: 6,
      paddingHorizontal: 14, paddingVertical: 9, borderRadius: 999,
      borderWidth: 1.2,
      borderColor: selected ? theme.accent : theme.line,
      backgroundColor: selected ? theme.accent : 'transparent',
    }}
  >
    {icon}
    <Text
      style={{
        fontFamily: font.medium, fontSize: 13,
        color: selected ? theme.onPrimary : theme.text,
      }}
    >
      {label}
    </Text>
  </Pressable>
);

export const Pill = ({ label, color, bg }: any) => (
  <View
    style={{
      alignSelf: 'flex-start', paddingHorizontal: 12, paddingVertical: 5,
      borderRadius: 999, backgroundColor: bg ?? theme.cardStrong,
    }}
  >
    <Text style={{ fontFamily: font.semibold, fontSize: 12, color: color ?? theme.accent }}>
      {label}
    </Text>
  </View>
);

export const Segmented = ({ options, value, onChange }: any) => (
  <View
    style={{
      flexDirection: 'row', borderRadius: 999, padding: 5,
      backgroundColor: theme.mode === 'light' ? 'rgba(107,43,60,0.07)' : theme.card,
    }}
  >
    {options.map((o: any) => {
      const on = o.value === value;
      return (
        <Pressable
          key={o.value}
          onPress={() => onChange(o.value)}
          accessibilityRole="tab"
          accessibilityState={{ selected: on }}
          style={{
            flex: 1, paddingVertical: 11, borderRadius: 999, alignItems: 'center',
            backgroundColor: on ? brand.wine : 'transparent',
          }}
        >
          <Text
            style={{
              fontFamily: font.semibold, fontSize: 13.5,
              color: on ? brand.blush : theme.muted,
            }}
          >
            {o.label}
          </Text>
        </Pressable>
      );
    })}
  </View>
);

// ------------------------------------------------------------ page header --
const hair = () => (theme.mode === 'light' ? 'rgba(107,43,60,0.06)' : 'rgba(232,185,156,0.14)');

/** Letter-spaced SNICKYLINK wordmark (reference header). */
export const MiniWordmark = ({ style }: any) => (
  <Text accessibilityLabel="SnickyLink" style={[{ fontFamily: font.serifBold, fontSize: 20, lineHeight: 26, letterSpacing: 5,
    color: theme.mode === 'light' ? brand.wine : brand.peach }, style]}>
    SNICKYLINK
  </Text>
);

/** Round 46px icon button (calendar, settings, search...). */
export const RoundBtn = ({ children, onPress, label, dot, style }: any) => (
  <Pressable onPress={onPress} accessibilityRole="button" accessibilityLabel={label} hitSlop={6}
    style={({ pressed }) => [{
      width: 46, height: 46, borderRadius: 23, alignItems: 'center', justifyContent: 'center',
      backgroundColor: theme.surface, borderWidth: 1, borderColor: hair(),
      transform: [{ scale: pressed ? 0.92 : 1 }], ...softShadow(1),
    }, style]}>
    {children}
    {dot && <View style={{ position: 'absolute', top: 8, right: 8, width: 9, height: 9, borderRadius: 5,
      backgroundColor: theme.accent, borderWidth: 1.5, borderColor: theme.surface }} />}
  </Pressable>
);

/** SNICKYLINK / big serif title + emoji / subtitle, optional right slot. */
export const PageHeader = ({ title, e, sub, right }: any) => (
  <View style={{ flexDirection: 'row', alignItems: 'flex-start' }}>
    <View style={{ flex: 1 }}>
      <MiniWordmark />
      <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8, marginTop: 6 }}>
        <Text style={{ fontFamily: font.display, fontSize: 36, lineHeight: 46, color: theme.text }}>{title}</Text>
        {!!e && <Text style={{ fontSize: 28, lineHeight: 36 }}>{e}</Text>}
      </View>
      {!!sub && <Text style={{ fontFamily: font.regular, fontSize: 14, color: theme.muted, marginTop: 2 }}>{sub}</Text>}
    </View>
    {right}
  </View>
);

/** "Our Progress ............ View Leagues >" */
export const SectionTitle = ({ title, action, onAction, style }: any) => (
  <View style={[{ flexDirection: 'row', alignItems: 'center', marginTop: 28, marginBottom: 12 }, style]}>
    <Text style={{ flex: 1, fontFamily: font.display, fontSize: 22, color: theme.text }}>{title}</Text>
    {!!action && (
      <Pressable onPress={onAction} hitSlop={10} accessibilityRole="button">
        <Text style={{ fontFamily: font.semibold, fontSize: 13, color: theme.accent }}>{action} ›</Text>
      </Pressable>
    )}
  </View>
);

/** Separated rounded settings row (reference profile list). */
export const RowCard = ({ e, label, sub, onPress, right, danger }: any) => (
  <Pressable onPress={onPress} accessibilityRole="button" accessibilityLabel={label}
    style={({ pressed }) => ({
      flexDirection: 'row', alignItems: 'center', minHeight: 66, paddingHorizontal: 18, paddingVertical: 12,
      marginBottom: 12, borderRadius: radius.row, backgroundColor: theme.surface, borderWidth: 1,
      borderColor: hair(), transform: [{ scale: pressed && onPress ? 0.985 : 1 }], ...softShadow(1),
    })}>
    {!!e && <Text style={{ fontSize: 22, width: 38 }}>{e}</Text>}
    <View style={{ flex: 1 }}>
      <Text style={{ fontFamily: font.semibold, fontSize: 15.5, color: danger ? theme.accent : theme.text }}>{label}</Text>
      {!!sub && <Text style={{ fontFamily: font.regular, fontSize: 12.5, color: theme.muted, marginTop: 1 }}>{sub}</Text>}
    </View>
    {right ?? (onPress ? <Text style={{ fontSize: 20, color: theme.muted }}>›</Text> : null)}
  </Pressable>
);

// ------------------------------------------------------------------ brand --
export const Emblem = ({ size = 120 }: any) => (
  <View
    style={{
      width: size, height: size, borderRadius: size / 2, overflow: 'hidden',
      backgroundColor: brand.blush,
      borderWidth: theme.mode === 'dark' ? 2 : 0, borderColor: brand.peach,
    }}
  >
    <Image
      source={require('../assets/emblem.png')}
      style={{ width: size, height: size }}
      resizeMode="cover"
      accessibilityLabel="SnickyLink logo"
    />
  </View>
);

export const Wordmark = ({ size = 30, tagline = true }: any) => (
  <View style={{ alignItems: 'center' }}>
    <Text
      style={{ fontFamily: font.bold, fontSize: size, letterSpacing: size * 0.12 }}
      accessibilityLabel="SnickyLink"
    >
      <Text style={{ color: theme.mode === 'light' ? brand.wine : brand.blush }}>SNICKY</Text>
      <Text style={{ color: brand.peach }}>LINK</Text>
    </Text>
    {tagline && (
      <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8, marginTop: 6 }}>
        <View style={{ height: 1, width: 28, backgroundColor: theme.line }} />
        <Text
          style={{
            fontFamily: font.medium, fontSize: 10, letterSpacing: 2.4, color: theme.muted,
          }}
        >
          LITTLE TASKS · REAL CONNECTIONS
        </Text>
        <View style={{ height: 1, width: 28, backgroundColor: theme.line }} />
      </View>
    )}
  </View>
);

// Kind, human copy for server error codes (README: supportive negative states)
export function friendly(msg: string): string {
  const m = String(msg || '');
  const map: Record<string, string> = {
    invalid_code: 'Ye code kaam nahi kar raha. Ek baar check karke dobara try karo.',
    own_code: 'Ye tumhara apna code hai. Partner ko bhejo, woh daalenge.',
    couple_full: 'Is couple me pehle se do log hain.',
    already_in_couple: 'Tum pehle se ek couple space me ho.',
    already_paired: 'Tum pehle se paired ho.',
    window_not_active: 'Is Snick ka 2-ghante ka window abhi open nahi hai.',
    not_started: 'Pehle "Start SNICK" dabao, phir mark done karo.',
    already_submitted: 'Ye Snick already mark ho chuka hai — partner ke confirm ka wait karo.',
    cannot_confirm_own: 'Apna Snick khud confirm nahi kar sakte — partner karega.',
    confirm_expired: 'Ye Snick kal ka tha, ab confirm nahi ho sakta.',
    not_awaiting_confirmation: 'Ye Snick abhi confirm karne ke liye ready nahi hai.',
    invalid_media: 'Photo upload nahi hui. Dobara choose karke try karo.',
    username_taken: 'Ye username le liya gaya hai. Koi aur try karo.',
    username_reserved: 'Ye username use nahi ho sakta. Koi aur try karo.',
    username_invalid: 'Username 3–20 characters: a–z, 0–9, _ ya . (letter se shuru).',
    consent_required: 'Terms accept karo aur confirm karo ki tum 18+ ho.',
    text_required: 'Thoda sa likh do — kam se kam 3 characters.',
    media_required: 'Pehle ek photo choose karo.',
    no_active_couple: 'Pehle partner ke saath pair karo.',
    nickname_length: 'Nickname 2–24 characters ka rakho.',
    'Invalid login credentials': 'Email ya password match nahi hua.',
    'User already registered': 'Is email se account pehle se hai. Sign in karo.',
    'Not signed in': 'Session khatam ho gaya. Dobara sign in karo.',
    'Network request failed': 'Internet connection check karo aur dobara try karo.',
  };
  for (const k of Object.keys(map)) if (m.includes(k)) return map[k];
  if (m.includes('Could not find the function') || m.includes('is not unique') || m.includes('schema cache'))
    return 'Server update baaki hai (database migration). Admin se bolo mig13 run kare.';
  if (m.includes('Database error saving new user'))
    return 'Ye username abhi available nahi hai. Koi aur try karo.';
  if (m.includes('Password should be')) return 'Password kam se kam 8 characters ka rakho.';
  return m;
}
