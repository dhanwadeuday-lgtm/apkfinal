import React, { useState } from 'react';
import { Screen, H1, P, Button, Err } from '../../src/ui';
import { api, getServer } from '../../src/api';
import { theme } from '../../src/theme';
import { Text } from 'react-native';

export default function ServerSettings() {
  const [status, setStatus] = useState('');
  const [err, setErr] = useState('');
  const [loading, setLoading] = useState(false);

  return (
    <Screen>
      <H1>Backend</H1>
      <P>
        SnickyLink cloud pe chal raha hai — koi LAN IP ya apna server chahiye hi nahi.
      </P>
      <Text style={{ color: theme.text, marginTop: 12, fontSize: 14 }}>{getServer()}</Text>
      <Button
        title="Test connection"
        loading={loading}
        onPress={async () => {
          setErr(''); setStatus(''); setLoading(true);
          try {
            await api.health();
            setStatus('Connected.');
          } catch (e: any) { setErr(e.message); } finally { setLoading(false); }
        }}
      />
      {!!status && <Text style={{ color: theme.good, marginTop: 12 }}>{status}</Text>}
      <Err>{err}</Err>
    </Screen>
  );
}
