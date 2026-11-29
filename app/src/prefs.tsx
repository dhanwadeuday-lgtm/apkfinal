import React, { createContext, useContext, useEffect, useState } from 'react';
import { useColorScheme } from 'react-native';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { applyPalette, dark, light } from './theme';

export type ThemePref = 'system' | 'light' | 'dark';

const K_THEME = 'snickylink.theme';
const K_INTRO = 'snickylink.introSeen';

type Ctx = {
  loaded: boolean;
  themePref: ThemePref;
  scheme: 'light' | 'dark';
  setThemePref: (p: ThemePref) => void;
  introSeen: boolean;
  setIntroSeen: (v: boolean) => void;
};

const PrefsCtx = createContext<Ctx>(null as any);
export const usePrefs = () => useContext(PrefsCtx);

export function PrefsProvider({ children }: { children: React.ReactNode }) {
  const system = useColorScheme();
  const [loaded, setLoaded] = useState(false);
  const [themePref, setPref] = useState<ThemePref>('system');
  const [introSeen, setIntro] = useState(false);

  useEffect(() => {
    (async () => {
      try {
        const [t, i] = await Promise.all([
          AsyncStorage.getItem(K_THEME),
          AsyncStorage.getItem(K_INTRO),
        ]);
        if (t === 'light' || t === 'dark' || t === 'system') setPref(t);
        setIntro(i === '1');
      } catch {}
      setLoaded(true);
    })();
  }, []);

  const scheme: 'light' | 'dark' =
    themePref === 'system' ? (system === 'light' ? 'light' : 'dark') : themePref;

  // Swap the shared palette synchronously so this render already uses it.
  applyPalette(scheme === 'light' ? light : dark);

  return (
    <PrefsCtx.Provider
      value={{
        loaded,
        themePref,
        scheme,
        setThemePref: (p) => {
          setPref(p);
          AsyncStorage.setItem(K_THEME, p).catch(() => {});
        },
        introSeen,
        setIntroSeen: (v) => {
          setIntro(v);
          AsyncStorage.setItem(K_INTRO, v ? '1' : '0').catch(() => {});
        },
      }}
    >
      {children}
    </PrefsCtx.Provider>
  );
}
