import React from 'react';
import { View, Text } from 'react-native';
import { useRouter } from 'expo-router';
import { Screen, Button, Wordmark, LinkText } from '../../src/ui';
import { LogoOrbit } from '../../src/logoHero';
import { Pop } from '../../src/fun';
import { theme, font } from '../../src/theme';

export default function Welcome() {
  const router = useRouter();
  return (
    <Screen style={{ justifyContent: 'center' }}>
      <View style={{ alignItems: 'center', flex: 1, justifyContent: 'center' }}>
        <LogoOrbit size={170} />
        <Pop delay={250}>
          <Wordmark size={30} />
        </Pop>
        <Pop delay={420}>
          <Text style={{ fontFamily: font.serif, fontSize: 18, color: theme.muted, marginTop: 14, textAlign: 'center' }}>
            Little challenges. Big connection. 🤍
          </Text>
        </Pop>
      </View>
      <Pop delay={560}>
        <Button title="Get Started ✨" onPress={() => router.push('/(auth)/signup')} />
        <Button title="I Already Have an Account" variant="outline" onPress={() => router.push('/(auth)/login')} />
        <LinkText title="Server settings" style={{ fontSize: 12, marginTop: 18 }}
          onPress={() => router.push('/(auth)/server-settings')} />
      </Pop>
    </Screen>
  );
}
