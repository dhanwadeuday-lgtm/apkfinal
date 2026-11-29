export default {
  expo: {
    name: 'SnickyLink',
    slug: 'snickylink',
    version: '2.5.1',
    orientation: 'portrait',
    scheme: 'snickylink',
    userInterfaceStyle: 'automatic',
    splash: { backgroundColor: '#1E0E13', resizeMode: 'contain' },
    android: {
      package: 'com.snickylink.app',
      adaptiveIcon: { backgroundColor: '#1E0E13' },
      permissions: ['CAMERA', 'READ_MEDIA_IMAGES'],
    },
    ios: { bundleIdentifier: 'com.snickylink.app', supportsTablet: false },
    plugins: [
      'expo-router',
      'expo-font',
      ['expo-build-properties', { android: { usesCleartextTraffic: false } }],
    ],
    extra: { eas: { projectId: null } },
  },
};
