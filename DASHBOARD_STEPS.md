# SnickyLink — backend status

## ⚠️ Required for app v2.4 — run `supabase/mig14_v24_redesign.sql`

Run it AFTER mig13 (already done). Dashboard → **SQL Editor** → New query →
paste the whole file → Run. Safe to re-run.

What it changes:
- **4 daily SNICKS** = 3 timed (09:00 / 14:00 / 20:00, 2-hour windows) + a
  Mystery that unlocks after those 3 are verified. Days already created stay as they were.
- **Weekly (2) and Monthly (1) SNICKS** — new catalog items; same Start → Done →
  partner Confirm flow; weekly = 2× XP, monthly = 4× XP; they don't affect the daily streak.
- Couple **avatar** (cartoon preset or own photo) and **city** (Local leaderboard).
- Leaderboard: `league_list(window, scope)` — weekly / monthly / all-time, global / local.
- Home "To verify": new `snicks_to_verify()`.
- Community: photo posts (caption optional); photos on public posts can be seen by other couples.

Until it runs, the v2.4 app shows errors on Snicks (Weekly/Monthly), Home and the leaderboard.

## Required for app v1.0.0 — run `supabase/mig13_readme_v1.sql`

The v1.0.0 APK (README-aligned build) needs this migration. Until it runs,
sign-up still works but username check, Leagues, Journey and streak dots fail.

Dashboard → SQL Editor → New query → paste the whole file → Run.

What it changes: username / gender / relationship status / consent on
`users`; partner no longer sees the other's email; couple nickname + opt-in
league visibility; **5 Snicks a day** (09/12/16/20 + Mystery); new RPCs
`username_available`, `profile_update`, `couple_update`, `activity_week`,
`journey_list`, `league_list`. Safe to re-run.

## ✅ Already done (no dashboard steps needed)

The Supabase project **SnickyLink** (`fwaslanxcoyplpmpfcdn`, Mumbai) is fully
provisioned and smoke-tested live:

- 22 tables + row-level security (couple-scoped)
- ~50 RPC engine functions (auth profile, couples/pairing, daily snicks with
  slot windows + mystery, XP/streaks/levels, chat with TTL, memories,
  calendar, community + auto-moderation, reports/blocks, search, emojis,
  media, admin suite)
- Private `media` storage bucket with couple-scoped policies
- Seeded catalog (20 snicks) + custom emoji pack
- **Instant signup**: the profile trigger auto-confirms new users, so no
  email-verification loop

End-to-end verified over the real API: signup → login → pair via invite code
→ daily snick generation → submit → instant text verification → XP + streak
→ chat send/receive with self-destruct → memories → calendar → community
post + feed → search → notifications → leaderboard.

## The app

- APK: `SnickyLink-release.apk` (project root). Already pointed at the live
  project with the publishable key baked in.
- Server settings screen shows the URL if you ever need to change it.

## Optional

- **Make yourself admin** (unlocks admin RPCs):
  Dashboard → SQL editor →
  `update public.users set role = 'admin' where email = 'your@email.com';`
- **Custom SMTP** (optional): signup works without it; add it only if you
  later want real verification emails, password-reset mail, etc.
- **APK download link**: Storage → `media` bucket → upload
  `SnickyLink-release.apk` (folder `apps/`). Note the bucket policies are
  couple-scoped, so either flip the bucket to public for sharing or share
  the file directly.
