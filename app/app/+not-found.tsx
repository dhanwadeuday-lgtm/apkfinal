import React from 'react';
import { Redirect } from 'expo-router';

// Any unknown link (old notification, stale deep link) goes back to start
// instead of showing the router's "unmatched route / sitemap" page.
export default function NotFound() {
  return <Redirect href="/" />;
}
