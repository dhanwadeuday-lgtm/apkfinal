import React from 'react';
import { View, Text, ScrollView, Pressable } from 'react-native';
import { theme, font, brand, tint } from './theme';
import { Emoji } from './fun';
import { upcomingLeagues, untilText } from './leagues';

// -------------------------------------------------------- upcoming leagues --
export function UpcomingLeagues({ onOpen, compact }: { onOpen?: () => void; compact?: boolean }) {
  const list = upcomingLeagues();
  return (
    <View style={{ marginTop: compact ? 0 : 26 }}>
      {!compact && (
        <Text style={{ fontFamily: font.serifBold, fontSize: 20, color: theme.text, marginBottom: 10 }}>
          Upcoming leagues 🏁
        </Text>
      )}
      <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: 12, paddingRight: 8 }}>
        {list.map((l) => (
          <Pressable key={l.key} onPress={onOpen} style={({ pressed }) => ({
            width: 168, padding: 14, borderRadius: 20, transform: [{ scale: pressed ? 0.97 : 1 }],
            backgroundColor: theme.surface,
            borderWidth: 1, borderColor: l.live ? theme.cardBorder : theme.line,
          })}>
            <View style={{ flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' }}>
              <Emoji e={l.e} size={24} />
              <View style={{ paddingHorizontal: 8, paddingVertical: 2, borderRadius: 999,
                borderWidth: 1, borderColor: l.live ? theme.accent : theme.line }}>
                <Text style={{ fontFamily: font.semibold, fontSize: 10, color: l.live ? theme.accent : theme.muted }}>
                  {l.live ? 'LIVE' : 'SOON'}
                </Text>
              </View>
            </View>
            <Text numberOfLines={1} style={{ fontFamily: font.semibold, fontSize: 14.5, marginTop: 10,
              color: theme.text }}>{l.name}</Text>
            <Text style={{ fontFamily: font.regular, fontSize: 12, marginTop: 2,
              color: theme.muted }}>
              {l.live ? `Ends in ${untilText(l.at)}` : `Starts in ${untilText(l.at)}`}
            </Text>
          </Pressable>
        ))}
      </ScrollView>
    </View>
  );
}
