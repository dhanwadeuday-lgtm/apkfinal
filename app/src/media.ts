import { useEffect, useState } from 'react';
import { api } from './api';

// Media ids are opaque; storage objects live in a private bucket and need a
// short-lived signed URL per render. One cache so re-renders don't re-sign.
const cache = new Map<string, string>();
const pending = new Map<string, Promise<string>>();

export function useMediaSource(mediaId?: string | null): string {
  const [src, setSrc] = useState(() => (mediaId ? cache.get(mediaId) ?? '' : ''));

  useEffect(() => {
    let alive = true;
    if (!mediaId) {
      setSrc('');
      return;
    }
    const hit = cache.get(mediaId);
    if (hit) {
      setSrc(hit);
      return;
    }
    let p = pending.get(mediaId);
    if (!p) {
      p = api.mediaSource(mediaId)
        .then((url) => {
          if (url) cache.set(mediaId, url);
          return url;
        })
        .catch(() => '');
      pending.set(mediaId, p!);
    }
    p!.then((url) => {
      if (alive) setSrc(url);
    }).finally(() => {
      pending.delete(mediaId);
    });
    return () => {
      alive = false;
    };
  }, [mediaId]);

  return src;
}
