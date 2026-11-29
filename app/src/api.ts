// ============================================================================
// SnickyLink client — talks to Supabase directly (PostgREST + Auth + Storage).
//
// The exported function names match the old Express client one-for-one, so no
// screen imports anything new. Sessions are Supabase Auth JWTs; every data
// call is a PostgREST RPC (see supabase/setup.sql) or a couple-scoped table
// read. Media goes to the private 'media' bucket, one folder per couple, and
// reads are minted as short-lived signed URLs via media_resolve().
// ============================================================================

import AsyncStorage from '@react-native-async-storage/async-storage';

const K_SESSION = 'snickylink.supabase.v1';

// ------------------------------------------------------------------ config --
export const SUPABASE_URL = 'https://fwaslanxcoyplpmpfcdn.supabase.co';
const SUPABASE_ANON_KEY =
  'sb_publishable_h3R7KLIseiONpWwQ6RTrkQ_r3rLD-_H';

// Kept for the Server settings screen; the app no longer needs a LAN backend.
export const DEFAULT_SERVER = SUPABASE_URL;

let accessToken: string | null = null;
let refreshTok: string | null = null;
let userCache: any = null;

const decodeJwt = (t: string): any => {
  try {
    const part = t.split('.')[1];
    const b = part.replace(/-/g, '+').replace(/_/g, '/');
    return JSON.parse(global.atob(b));
  } catch {
    return {};
  }
};
const jwtExp = (t: string): number => {
  const p = decodeJwt(t);
  return typeof p.exp === 'number' ? p.exp : 0;
};

async function persist() {
  await AsyncStorage.setItem(
    K_SESSION,
    JSON.stringify({ accessToken, refreshToken: refreshTok, user: userCache })
  );
}

export async function loadSession() {
  const raw = await AsyncStorage.getItem(K_SESSION);
  if (!raw) return null;
  try {
    const parsed = JSON.parse(raw);
    accessToken = parsed.accessToken || null;
    refreshTok = parsed.refreshToken || null;
    userCache = parsed.user || null;
    if (accessToken && jwtExp(accessToken) * 1000 < Date.now() + 60_000) {
      if (refreshTok) {
        const ok = await tryRefresh();
        if (!ok) return null;
      } else {
        return null;
      }
    }
    return { accessToken, refreshToken: refreshTok, user: userCache };
  } catch {
    return null;
  }
}

async function tryRefresh(): Promise<boolean> {
  if (!refreshTok) return false;
  try {
    const res = await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=refresh_token`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        apikey: SUPABASE_ANON_KEY,
        Authorization: `Bearer ${SUPABASE_ANON_KEY}`,
      },
      body: JSON.stringify({ refresh_token: refreshTok }),
    });
    if (!res.ok) return false;
    const data = await res.json();
    accessToken = data.access_token;
    refreshTok = data.refresh_token ?? refreshTok;
    userCache = data.user ?? userCache;
    await persist();
    return true;
  } catch {
    return false;
  }
}

export const getServer = () => SUPABASE_URL;
export async function setServer(_url: string) {
  // Supabase project is baked in; kept for screen compatibility.
}

export async function saveSession(s: {
  accessToken: string;
  refreshToken?: string;
  user: any;
}) {
  accessToken = s.accessToken;
  refreshTok = s.refreshToken ?? null;
  userCache = s.user ?? null;
  await persist();
}

export async function clearSession() {
  accessToken = null;
  refreshTok = null;
  userCache = null;
  await AsyncStorage.removeItem(K_SESSION);
}

// ------------------------------------------------------------------ plumbing -
async function authFetch(path: string, opts: any = {}): Promise<Response> {
  if (!accessToken && !(await tryRefresh())) {
    throw new Error('Not signed in');
  }
  if (jwtExp(accessToken!) * 1000 < Date.now() + 60_000) {
    await tryRefresh();
  }
  const headers: any = {
    apikey: SUPABASE_ANON_KEY,
    Authorization: `Bearer ${accessToken}`,
    ...(opts.headers || {}),
  };
  return fetch(`${SUPABASE_URL}${path}`, { ...opts, headers });
}

async function rpc(fn: string, args: any = {}): Promise<any> {
  const res = await authFetch(`/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Prefer: 'params=single-object' },
    body: JSON.stringify(args),
  });
  return parseJson(res);
}

async function parseJson(res: Response): Promise<any> {
  const text = await res.text();
  let json: any = {};
  if (text) {
    try {
      json = JSON.parse(text);
    } catch {
      json = { raw: text };
    }
  }
  if (!res.ok) {
    // PostgREST RPC errors surface as {"message": "..."} or {"error": "..."}
    const msg = json.message || json.error || json.msg || `http_${res.status}`;
    throw new Error(String(msg));
  }
  return json;
}

// Bump when the Terms / Privacy text in src/legal.ts changes: every signed-in
// user is asked to accept the new version once.
export const TERMS_VERSION = '2026-11-v2.5';

// RPC callable before sign-in (e.g. username availability).
async function anonRpc(fn: string, args: any = {}): Promise<any> {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Prefer: 'params=single-object',
      apikey: SUPABASE_ANON_KEY,
      Authorization: `Bearer ${SUPABASE_ANON_KEY}`,
    },
    body: JSON.stringify(args),
  });
  return parseJson(res);
}

// -------------------------------------------------------------- auth calls --
async function authCall(path: string, body: any): Promise<any> {
  const res = await fetch(`${SUPABASE_URL}/auth/v1/${path}`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      apikey: SUPABASE_ANON_KEY,
      Authorization: `Bearer ${SUPABASE_ANON_KEY}`,
    },
    body: JSON.stringify(body),
  });
  const data = await parseJson(res);
  await saveSession({
    accessToken: data.access_token,
    refreshToken: data.refresh_token,
    user: data.user,
  });
  return {
    accessToken: data.access_token,
    refreshToken: data.refresh_token,
    user: data.user,
  };
}

// ----------------------------------------------------------------- the api --
export const api = {
  health: async () => {
    const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/emojis_list`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        apikey: SUPABASE_ANON_KEY,
        Authorization: `Bearer ${SUPABASE_ANON_KEY}`,
      },
      body: '{}',
    });
    if (!res.ok) throw new Error('Supabase tak nahi pahuncha.');
    return { ok: true };
  },

  // Password auth (OTP flow is not exposed anymore).
  // Sign-up (README §4.1). Profile fields travel as user metadata; the
  // handle_new_user trigger validates and stores them server-side.
  register: async (body: {
    username: string; email: string; password: string;
    gender: string; relationshipStatus: string;
  }) => {
    const email = body.email.trim().toLowerCase();
    const res = await fetch(`${SUPABASE_URL}/auth/v1/signup`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        apikey: SUPABASE_ANON_KEY,
        Authorization: `Bearer ${SUPABASE_ANON_KEY}`,
      },
      body: JSON.stringify({
        email,
        password: body.password,
        data: {
          name: body.username.trim().toLowerCase(),
          username: body.username.trim().toLowerCase(),
          gender: body.gender,
          relationship_status: body.relationshipStatus,
          terms_version: TERMS_VERSION,
          age_confirmed: true,
        },
      }),
    });
    const data = await parseJson(res);
    if (data.access_token) {
      const s = { accessToken: data.access_token, refreshToken: data.refresh_token, user: data.user };
      await saveSession(s);
      return s;
    }
    // Project returned no session (email confirmation on) -> sign in directly.
    return authCall('token?grant_type=password', { email, password: body.password });
  },
  login: (body: { email: string; password: string }) =>
    authCall('token?grant_type=password', {
      email: body.email.trim().toLowerCase(),
      password: body.password,
    }),
  usernameAvailable: (u: string) => anonRpc('username_available', { p_u: u }),
  otpStart: async (_email: string) => {
    throw new Error('OTP sign-in is disabled in this build.');
  },
  otpVerify: async (_body: any) => {
    throw new Error('OTP sign-in is disabled in this build.');
  },
  logout: async () => {
    try {
      await fetch(`${SUPABASE_URL}/auth/v1/logout`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          apikey: SUPABASE_ANON_KEY,
          Authorization: `Bearer ${accessToken ?? SUPABASE_ANON_KEY}`,
        },
      });
    } catch {}
    await clearSession();
    return { ok: true };
  },

  me: () => rpc('me'),
  coupleStatus: () => rpc('couple_status'),
  invite: () => rpc('couple_invite', { p_tz_offset: -new Date().getTimezoneOffset() }),
  join: (code: string) => rpc('couple_join', { p_code: code }),

  dailySnicks: () => rpc('daily_snicks_list'),
  periodSnicks: (period: 'WEEK' | 'MONTH') => rpc('period_snicks_list', { p_period: period }),
  toVerify: () => rpc('snicks_to_verify'),
  snick: (id: string) => rpc('snick_detail', { p_snick_id: id }),
  submit: (id: string, body: any) =>
    rpc('snick_submit', {
      p_snick_id: id,
      p_text: body?.text ?? null,
      p_media_id: body?.mediaId ?? null,
    }),
  start: (id: string) => rpc('snick_start', { p_snick_id: id }),
  confirm: (id: string) => rpc('snick_confirm', { p_submission_id: id }),

  stats: () => rpc('stats_for_couple'),
  notifications: () => rpc('notifications_list'),
  leaderboard: () => rpc('leaderboard_list'),
  leagues: (window: 'weekly' | 'monthly' | 'alltime', scope: 'global' | 'local' = 'global') =>
    rpc('league_list', { p_window: window, p_scope: scope }),
  journey: () => rpc('journey_list'),
  pillarProgress: () => rpc('pillar_progress'),
  setLifeStages: (stages: string[]) => rpc('couple_set_life_stages', { p_stages: stages }),
  acceptTerms: () => rpc('terms_accept', { p_version: TERMS_VERSION }),
  // Analytics Engine: fire-and-forget product events (never blocks the UI).
  track: (name: string, props: Record<string, any> = {}) => {
    rpc('track', { p_name: name, p_props: props }).catch(() => {});
  },
  admin: {
    overview: () => rpc('admin_overview'),
    users: (q?: string) => rpc('admin_users_list', { p_q: q || null }),
    ban: (userId: string, ban: boolean) => rpc('admin_user_ban', { p_user_id: userId, p_ban: ban }),
    catalog: () => rpc('admin_catalog_list'),
    catalogAdd: (b: any) =>
      rpc('admin_catalog_add', {
        p_title: b.title, p_prompt: b.prompt, p_category: b.category,
        p_difficulty: b.difficulty, p_verification: b.verification, p_rarity: b.rarity,
      }),
    catalogDelete: (id: string) => rpc('admin_catalog_delete', { p_id: id }),
    reports: () => rpc('admin_reports_list'),
    resolve: (id: string, action: 'remove' | 'restore' | 'dismiss') =>
      rpc('admin_report_resolve', { p_report_id: id, p_action: action }),
    flags: () => rpc('admin_flags_list'),
    setFlag: (key: string, value: string) => rpc('admin_flag_set', { p_key: key, p_value: value }),
    actions: () => rpc('admin_actions_list'),
    funnel: () => rpc('admin_analytics_funnel', { p_days: 30 }),
  },
  activityWeek: () => rpc('activity_week'),
  updateProfile: (b: { gender?: string; relationshipStatus?: string }) =>
    rpc('profile_update', {
      p_gender: b.gender ?? null,
      p_relationship_status: b.relationshipStatus ?? null,
    }),
  updateCouple: (b: {
    nickname?: string; leagueVisibility?: 'public' | 'private'; avatar?: string; city?: string;
  }) =>
    rpc('couple_update', {
      p_nickname: b.nickname ?? null,
      p_league_visibility: b.leagueVisibility ?? null,
      p_avatar: b.avatar ?? null,
      p_city: b.city ?? null,
    }),

  messages: (since = 0) => rpc('chat_list', { p_since: since }),
  sendMessage: (body: any) =>
    rpc('chat_send', {
      p_ciphertext: body?.ciphertext,
      p_nonce: body?.nonce ?? null,
      p_kind: body?.kind ?? 'text',
      p_media_id: body?.mediaId ?? null,
      p_emoji_id: body?.emojiId ?? null,
      p_ttl_seconds: body?.ttlSeconds ?? null,
    }),
  markRead: () => rpc('chat_mark_read'),

  memories: () => rpc('memories_list'),
  createMemory: (body: any) =>
    rpc('memory_create', {
      p_title: body?.title,
      p_note: body?.note ?? null,
      p_happened_on: body?.happenedOn ?? null,
      p_media_ids: body?.mediaIds ?? [],
    }),
  deleteMemory: (id: string) => rpc('memory_delete', { p_id: id }),

  calendar: () => rpc('calendar_list'),
  createEvent: (body: any) =>
    rpc('calendar_create', {
      p_title: body?.title,
      p_event_date: body?.eventDate,
      p_kind: body?.kind ?? 'date',
      p_recurs_yearly: !!body?.recursYearly,
      p_remind_days_before: body?.remindDaysBefore ?? 1,
    }),
  deleteEvent: (id: string) => rpc('calendar_delete', { p_id: id }),

  feed: () => rpc('community_feed'),
  ourWall: () => rpc('community_ours'),
  createPost: (body: any) =>
    rpc('community_post_create', {
      p_body: body?.body,
      p_visibility: body?.visibility ?? 'PRIVATE_COUPLE',
      p_media_id: body?.mediaId ?? null,
    }),
  reactToPost: (id: string, emoji: string | null) =>
    rpc('community_post_react', { p_post_id: id, p_emoji: emoji }),
  deletePost: (id: string) => rpc('community_post_delete', { p_post_id: id }),
  report: (body: any) =>
    rpc('report_create', {
      p_target_type: body?.targetType,
      p_target_id: body?.targetId,
      p_reason: body?.reason ?? 'unspecified',
    }),

  block: (coupleId: string) => rpc('block_create', { p_couple_id: coupleId }),
  unblock: (coupleId: string) => rpc('block_delete', { p_couple_id: coupleId }),
  search: (q: string, scope = 'all') => rpc('search_all', { p_q: q, p_scope: scope }),
  emojis: () => rpc('emojis_list'),

  // Media: upload into media/<coupleId>/..., register the row, read back as a
  // short-lived signed URL. Only couple members can do any of this.
  uploadPhoto: async (uri: string) => {
    const coupleId = (await rpc('me'))?.couple?.id;
    if (!coupleId) throw new Error('no_active_couple');
    const fname =
      Math.random().toString(16).slice(2) + Date.now().toString(16) + '.jpg';
    const path = `${coupleId}/${fname}`;
    const bin = await uriToBytes(uri);
    const up = await fetch(`${SUPABASE_URL}/storage/v1/object/media/${path}`, {
      method: 'POST',
      headers: {
        apikey: SUPABASE_ANON_KEY,
        Authorization: `Bearer ${accessToken}`,
        'Content-Type': 'image/jpeg',
        'x-upsert': 'false',
      },
      body: bin,
    });
    if (!up.ok) {
      const t = await up.text();
      throw new Error('upload_failed: ' + t.slice(0, 120));
    }
    const mediaId = await rpc('media_register', { p_path: path, p_mime: 'image/jpeg' });
    return { mediaId };
  },

  // Screens use this to turn a media id into a fetchable URL (signed, 1h).
  mediaSource: async (mediaId: string): Promise<string> => {
    if (!mediaId) return '';
    const r = await rpc('media_resolve', { p_media_id: mediaId });
    if (!r?.path) return '';
    const sres = await fetch(
      `${SUPABASE_URL}/storage/v1/object/sign/media/${r.path}`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          apikey: SUPABASE_ANON_KEY,
          Authorization: `Bearer ${accessToken}`,
        },
        body: JSON.stringify({ expiresIn: 3600 }),
      }
    );
    if (!sres.ok) return '';
    const data = await sres.json();
    return `${SUPABASE_URL}/storage/v1/${data.signedURL}`;
  },

  // Legacy sync shim kept so old call sites still typecheck; prefer mediaSource.
  mediaUrl: (mediaId: string) => `${SUPABASE_URL}/storage/v1/object/media/${mediaId}`,
};

async function uriToBytes(uri: string): Promise<Uint8Array> {
  const res = await fetch(uri);
  const buf = await res.arrayBuffer();
  return new Uint8Array(buf);
}
