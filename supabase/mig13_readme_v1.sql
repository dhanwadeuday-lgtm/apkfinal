-- ============================================================================
-- mig13 — SnickyLink app v2.1 (README-aligned build)            PostgreSQL
-- ============================================================================
-- Run in Supabase → SQL Editor (Postgres). Runs as ONE transaction: it either
-- applies completely or not at all. Safe to re-run.
--
-- * Sign-up profile: username (unique, case-insensitive), gender,
--   relationship status, server-enforced consent (terms + 18+)
-- * Partner never sees the other partner's email
-- * Couple nickname + league visibility (private by default)
-- * 5 SNICKS a day: 4 timed slots (09/12/16/20 couple-local, 2h) + Mystery
-- * Snick flow: Start (in window) -> mark done -> PARTNER confirms -> XP
-- * Journey timeline, weekly streak dots, opt-in Leagues, Admin user tools
-- * All couple-local dates are computed from UTC + the couple's offset, so
--   they don't depend on the database session timezone.
-- ============================================================================

begin;

-- ------------------------------------------------------- time helpers -------
-- Couple-local wall clock = UTC wall clock + offset (minutes). Independent of
-- the session TimeZone setting.
create or replace function public.couple_local_now(p_tz int) returns timestamp
language sql stable as $$
  select (now() at time zone 'UTC') + make_interval(mins => coalesce(p_tz, 330))
$$;

create or replace function public.couple_local_date(p_tz int) returns date
language sql stable as $$
  select public.couple_local_now(p_tz)::date
$$;

-- Real instant for "<local date> at <hour>:00" in the couple's offset.
create or replace function public.couple_local_instant(p_date date, p_hours int, p_tz int)
returns timestamptz language sql immutable as $$
  select ((p_date + make_interval(hours => p_hours))::timestamp
          - make_interval(mins => coalesce(p_tz, 330))) at time zone 'UTC'
$$;

-- ------------------------------------------------------------ users ---------
alter table public.users add column if not exists username text;
alter table public.users add column if not exists gender text;
alter table public.users add column if not exists relationship_status text;
alter table public.users add column if not exists terms_version text;
alter table public.users add column if not exists age_confirmed boolean not null default false;
alter table public.users add column if not exists consent_accepted_at timestamptz;

do $$ begin
  alter table public.users add constraint users_gender_chk
    check (gender is null or gender in ('female','male','non_binary','prefer_not_to_say'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.users add constraint users_relstatus_chk
    check (relationship_status is null or relationship_status in
      ('dating','in_a_relationship','long_distance','engaged','married'));
exception when duplicate_object then null; end $$;

create unique index if not exists users_username_lower_uq
  on public.users (lower(username)) where username is not null;

-- Username rules: 3-20 chars, lowercase letters/digits/_/., starts with a letter.
create or replace function public.username_problem(p_u text) returns text
language plpgsql stable security definer set search_path = public as $$
declare u text := lower(trim(coalesce(p_u, '')));
begin
  if u !~ '^[a-z][a-z0-9_.]{2,19}$' then return 'invalid'; end if;
  if u in ('admin','administrator','root','support','help','snickylink','snicky',
           'moderator','mod','system','null','undefined','official','staff')
     or u ~ '(fuck|shit|bitch|chutiya|madarchod|bhenchod|randi|gandu)' then
    return 'reserved';
  end if;
  if exists (select 1 from public.users where lower(username) = u) then
    return 'taken';
  end if;
  return null;
end $$;

-- Deliberately public (anon): live availability check on the sign-up form.
-- Only says available / invalid / reserved / taken — no user data.
create or replace function public.username_available(p_u text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare prob text := public.username_problem(p_u);
begin
  return jsonb_build_object('available', prob is null, 'reason', prob);
end $$;

-- Signup trigger. App sign-ups (metadata has "username") MUST carry consent:
-- terms_version + age_confirmed=true, enforced here, not just in the app.
-- Users created from the dashboard (no username) are exempt.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public, auth as $$
declare
  md jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  v_username text := nullif(lower(trim(md->>'username')), '');
  v_gender text := nullif(md->>'gender', '');
  v_status text := nullif(md->>'relationship_status', '');
  v_terms text := nullif(trim(md->>'terms_version'), '');
  v_adult boolean := lower(coalesce(md->>'age_confirmed', '')) in ('true', 't', '1', 'yes');
  prob text;
  cname text;
begin
  if v_username is not null then
    prob := public.username_problem(v_username);
    if prob is not null then raise exception 'username_%', prob; end if;
    if v_terms is null or not v_adult then raise exception 'consent_required'; end if;
  end if;

  begin
    insert into public.users
      (id, email, name, username, gender, relationship_status,
       terms_version, age_confirmed, consent_accepted_at)
    values (new.id, lower(new.email),
            coalesce(v_username, md->>'name', split_part(new.email, '@', 1)),
            v_username, v_gender, v_status, v_terms, v_adult,
            case when v_terms is not null then now() end)
    on conflict (id) do nothing;
  exception when unique_violation then
    get stacked diagnostics cname = constraint_name;
    if cname = 'users_username_lower_uq' then
      raise exception 'username_taken';   -- lost a simultaneous-signup race
    end if;
    raise;
  end;

  -- POLICY: auto-confirm email for this password-only build (no SMTP yet).
  -- Remove this when email OTP / verification is switched on.
  update auth.users
  set email_confirmed_at = coalesce(email_confirmed_at, now())
  where id = new.id;
  return new;
end $$;

-- make sure the trigger is attached
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ------------------------------------------------------------ couples -------
alter table public.couples add column if not exists nickname text;
alter table public.couples add column if not exists league_visibility text not null default 'private';
do $$ begin
  alter table public.couples add constraint couples_league_vis_chk
    check (league_visibility in ('public','private'));
exception when duplicate_object then null; end $$;

create or replace function public.me() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare u public.users; c public.couples;
begin
  if auth.uid() is null then
    return jsonb_build_object('error', 'missing_token');
  end if;
  select * into u from public.users where id = auth.uid();
  select cx.* into c
  from public.couples cx
  join public.couple_members m on m.couple_id = cx.id
  where m.user_id = auth.uid();
  return jsonb_build_object(
    'user', jsonb_build_object(
      'id', u.id, 'email', u.email, 'name', coalesce(u.username, u.name),
      'username', u.username, 'gender', u.gender,
      'relationshipStatus', u.relationship_status, 'role', u.role),
    'couple', case when c is null then null
              else jsonb_build_object('id', c.id, 'state', c.state,
                     'nickname', c.nickname,
                     'leagueVisibility', c.league_visibility) end
  );
end $$;

-- Partner gets username only — never the email.
create or replace function public.couple_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c public.couples;
        members jsonb;
        invite record;
begin
  select cx.* into c
  from public.couples cx
  join public.couple_members m on m.couple_id = cx.id
  where m.user_id = auth.uid();
  if c is null then return jsonb_build_object('state','NONE'); end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', u.id, 'name', coalesce(u.username, u.name))), '[]')
  into members
  from public.couple_members m
  join public.users u on u.id = m.user_id
  where m.couple_id = c.id;

  select * into invite from public.couple_invites
  where couple_id = c.id and used = false and expires_at > now()
  order by created_at desc limit 1;

  return jsonb_build_object(
    'state', c.state,
    'coupleId', c.id,
    'nickname', c.nickname,
    'leagueVisibility', c.league_visibility,
    'members', members,
    'partner', (select jsonb_build_object('id', u.id, 'name', coalesce(u.username, u.name))
                from public.couple_members m
                join public.users u on u.id = m.user_id
                where m.couple_id = c.id and m.user_id <> auth.uid() limit 1),
    'inviteCode', case when invite is null then null else invite.code end
  );
end $$;

create or replace function public.profile_update(
  p_gender text default null, p_relationship_status text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'missing_token'; end if;
  update public.users
  set gender = coalesce(p_gender, gender),
      relationship_status = coalesce(p_relationship_status, relationship_status)
  where id = auth.uid();
  return public.me();
end $$;

create or replace function public.couple_update(
  p_nickname text default null, p_league_visibility text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); nn text := nullif(trim(p_nickname), '');
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  if nn is not null and (length(nn) < 2 or length(nn) > 24) then
    raise exception 'nickname_length';
  end if;
  update public.couples
  set nickname = coalesce(nn, nickname),
      league_visibility = coalesce(p_league_visibility, league_visibility)
  where id = v_cid;
  return public.couple_status();
end $$;

-- ------------------------------------------------- snick state + table ------
-- The live DB had a second snick_state overload ("is not unique" error).
-- Drop only overloads that are NOT the canonical 4-arg version; the canonical
-- one is replaced in place below (keeps dependents and privileges intact).
do $$ declare r record; begin
  for r in select p.oid::regprocedure as sig from pg_proc p
           where p.proname = 'snick_state'
             and p.pronamespace = 'public'::regnamespace
             and oidvectortypes(p.proargtypes)
                 <> 'text, boolean, timestamp with time zone, timestamp with time zone' loop
    execute 'drop function ' || r.sig;
    raise notice 'dropped stray overload %', r.sig;
  end loop;
end $$;

create or replace function public.snick_state(
  p_state text, p_is_mystery boolean, p_window_start timestamptz, p_window_end timestamptz
) returns text language sql stable as $$
  select case
    when p_state = 'VERIFIED' then 'VERIFIED'
    when p_state = 'FAILED' then 'FAILED'
    when p_state = 'SUBMITTED' then 'SUBMITTED'          -- waiting for partner
    when p_state = 'STARTED' and now() > p_window_end then 'EXPIRED'
    when p_state = 'STARTED' then 'IN_PROGRESS'
    when p_window_start is null then 'LOCKED'
    when now() < p_window_start then 'LOCKED'
    when now() > p_window_end then 'EXPIRED'
    else 'ACTIVE'
  end
$$;

alter table public.daily_snicks drop constraint if exists daily_snicks_state_check;
alter table public.daily_snicks add constraint daily_snicks_state_check
  check (state in ('PENDING','STARTED','SUBMITTED','VERIFIED','FAILED'));
alter table public.daily_snicks add column if not exists started_at timestamptz;
alter table public.daily_snicks add column if not exists started_by uuid;

-- One row per couple/day/slot. If old duplicate rows already exist the index
-- can't be built; we report it instead of failing (the advisory lock in
-- snick_ensure_day prevents new duplicates either way).
do $$ begin
  create unique index if not exists daily_snicks_day_slot_uq
    on public.daily_snicks (couple_id, local_date, slot_index);
exception when unique_violation then
  raise notice 'daily_snicks has duplicate (couple, day, slot) rows — unique index not created';
end $$;

-- ------------------------------------------------- 5 SNICKS a day ----------
create or replace function public.snick_pick_for_day(p_couple_id text)
returns setof public.snick_catalog
language plpgsql security definer set search_path = public as $$
begin
  return query
  with recent as (
    select catalog_id, max(window_start) as last_seen
    from public.daily_snicks where couple_id = p_couple_id
    group by catalog_id
  ),
  catn as (
    select sc.category, count(*) as n
    from public.daily_snicks ds
    join public.snick_catalog sc on sc.id = ds.catalog_id
    where ds.couple_id = p_couple_id
      and ds.window_start > now() - interval '14 days'
    group by sc.category
  )
  select sc.* from public.snick_catalog sc
  left join recent r on r.catalog_id = sc.id
  left join catn c on c.category = sc.category
  where sc.rarity = 'NORMAL'
  order by
    (case
      when r.last_seen is null then 99
      when extract(epoch from (now() - r.last_seen)) / 86400 < 3 then 0.05
      when extract(epoch from (now() - r.last_seen)) / 86400 < 10 then 0.4
      else 1 end)
    * (1.0 / (1 + coalesce(c.n, 0) * 0.25))
    * (1 + random() * 0.6)
  desc
  limit 4;
end $$;

create or replace function public.snick_ensure_day()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_cid text := public.my_couple_id();
  c public.couples;
  v_date date;
  roll int;
  v_rarity text;
  v_mystery public.snick_catalog;
  n_timed int;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;

  -- serialize day creation per couple (two phones opening at once)
  perform pg_advisory_xact_lock(hashtext('snick_day'), hashtext(v_cid));

  select * into c from public.couples where id = v_cid;
  v_date := public.couple_local_date(c.tz_offset);

  -- a day that already exists (old 3+1 days included) is left untouched
  if exists (select 1 from public.daily_snicks
             where couple_id = v_cid and local_date = v_date) then
    return jsonb_build_object('date', v_date);
  end if;

  drop table if exists tmp_picks;
  create temp table tmp_picks on commit drop as
    select *, row_number() over () as rn from public.snick_pick_for_day(v_cid);

  -- Mystery: never one of today's timed picks, whatever the rarity roll
  roll := floor(random() * 100)::int;
  v_rarity := case when roll < 12 then 'LEGENDARY' when roll < 35 then 'RARE' else 'NORMAL' end;
  select * into v_mystery from public.snick_catalog
    where rarity = v_rarity and id not in (select id from tmp_picks)
    order by random() limit 1;
  if v_mystery is null then
    select * into v_mystery from public.snick_catalog
    where id not in (select id from tmp_picks)
    order by (rarity = 'NORMAL') desc, random() limit 1;
  end if;

  -- 4 timed slots at couple-local 09:00, 12:00, 16:00, 20:00 (2-hour windows).
  -- Slot 0 never starts in the past, so a late sign-up still gets one now.
  insert into public.daily_snicks
    (couple_id, catalog_id, local_date, slot_index, is_mystery, window_start, window_end)
  select v_cid, p.id, v_date, p.rn - 1, false, p.v_start, p.v_start + interval '2 hours'
  from (
    select tp.id, tp.rn,
      case tp.rn
        when 1 then greatest(public.couple_local_instant(v_date, 9, c.tz_offset), now())
        when 2 then public.couple_local_instant(v_date, 12, c.tz_offset)
        when 3 then public.couple_local_instant(v_date, 16, c.tz_offset)
        else public.couple_local_instant(v_date, 20, c.tz_offset)
      end as v_start
    from tmp_picks tp
  ) p;
  get diagnostics n_timed = row_count;

  -- 5th Snick: Mystery, unlocks once the timed ones are verified
  if v_mystery is not null then
    insert into public.daily_snicks
      (couple_id, catalog_id, local_date, slot_index, is_mystery)
    values (v_cid, v_mystery.id, v_date, 4, true);
  end if;

  insert into public.couple_stats (couple_id, snicks_offered) values (v_cid, n_timed)
  on conflict (couple_id) do update set snicks_offered = couple_stats.snicks_offered + n_timed;

  perform public.emit('DAILY_SNICKS_CREATED',
    jsonb_build_object('coupleId', v_cid, 'date', v_date));
  return jsonb_build_object('date', v_date);
end $$;

create or replace function public.daily_snicks_list()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        v_date date; result jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  perform public.snick_ensure_day();
  perform public.snick_maybe_unlock_mystery();

  select public.couple_local_date(c.tz_offset) into v_date
  from public.couples c where c.id = v_cid;

  select coalesce(jsonb_agg(x order by x.slot), '[]') into result
  from (
    select ds.slot_index as slot, ds.id, ds.is_mystery as "isMystery",
      public.snick_state(ds.state, ds.is_mystery, ds.window_start, ds.window_end) as state,
      extract(epoch from ds.window_start) * 1000 as "windowStart",
      extract(epoch from ds.window_end) * 1000 as "windowEnd",
      (ds.is_mystery and ds.window_start is null) as locked,
      case when ds.is_mystery and public.snick_state(ds.state, ds.is_mystery,
             ds.window_start, ds.window_end) = 'LOCKED'
        then 'Mystery Snick' else sc.title end as title,
      case when ds.is_mystery and ds.window_start is null
        then 'Baaki saare Snicks poore karo, phir ye khulega.'
        when ds.is_mystery and public.snick_state(ds.state, ds.is_mystery,
               ds.window_start, ds.window_end) = 'LOCKED'
        then 'Window khulte hi pata chalega.'
        else sc.prompt end as prompt,
      case when ds.is_mystery and public.snick_state(ds.state, ds.is_mystery,
             ds.window_start, ds.window_end) = 'LOCKED'
        then null else sc.category end as category,
      sc.difficulty,
      case when ds.is_mystery and public.snick_state(ds.state, ds.is_mystery,
             ds.window_start, ds.window_end) = 'LOCKED'
        then null else sc.verification end as verification,
      case when ds.is_mystery and public.snick_state(ds.state, ds.is_mystery,
             ds.window_start, ds.window_end) = 'LOCKED'
        then null else sc.rarity end as rarity,
      public.snick_xp(sc.difficulty, sc.rarity) as xp
    from public.daily_snicks ds
    join public.snick_catalog sc on sc.id = ds.catalog_id
    where ds.couple_id = v_cid and ds.local_date = v_date
  ) x;
  return jsonb_build_object('date', v_date, 'snicks', result,
    'total', jsonb_array_length(result));
end $$;

-- ------------------------------------------------- Snick flow ---------------
-- Start (inside the 2-hour window) -> do it -> mark done -> PARTNER confirms
-- -> only then VERIFIED + XP. Whoever marks done, the other partner confirms.

create or replace function public.snick_start(p_snick_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); s record; st text; changed int;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select * into s from public.daily_snicks
  where id = p_snick_id and couple_id = v_cid
  for update;
  if s is null then raise exception 'not_found'; end if;

  st := public.snick_state(s.state, s.is_mystery, s.window_start, s.window_end);
  if st in ('IN_PROGRESS', 'SUBMITTED', 'VERIFIED') then
    return jsonb_build_object('state', st);          -- already started: no-op
  end if;
  if st <> 'ACTIVE' then raise exception 'window_not_active'; end if;

  update public.daily_snicks
  set state = 'STARTED', started_at = now(), started_by = auth.uid()
  where id = s.id and state = 'PENDING';
  get diagnostics changed = row_count;

  if changed = 1 then  -- only the tap that actually started it notifies
    perform public.emit('SNICK_STARTED', jsonb_build_object(
      'coupleId', v_cid, 'userId', auth.uid(), 'snickId', s.id));
    perform public.notify_push(v_cid,
      (select user_id from public.couple_members
       where couple_id = v_cid and user_id <> auth.uid() limit 1),
      'SNICK_STARTED', jsonb_build_object('snickId', s.id));
  end if;
  return jsonb_build_object('state', 'IN_PROGRESS');
end $$;

-- Mark done: always goes to the partner for confirmation.
create or replace function public.snick_submit(
  p_snick_id text, p_text text default null, p_media_id text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        s record; st text; sub_id text;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select ds.*, sc.verification as verification into s
  from public.daily_snicks ds join public.snick_catalog sc on sc.id = ds.catalog_id
  where ds.id = p_snick_id and ds.couple_id = v_cid
  for update of ds;
  if s is null then raise exception 'not_found'; end if;

  st := public.snick_state(s.state, s.is_mystery, s.window_start, s.window_end);
  if st = 'ACTIVE' then raise exception 'not_started'; end if;
  if st in ('SUBMITTED', 'VERIFIED') then raise exception 'already_submitted'; end if;
  if st <> 'IN_PROGRESS' then raise exception 'window_not_active'; end if;

  if s.verification = 'photo' and p_media_id is null then raise exception 'media_required'; end if;
  if p_media_id is not null and not exists (
       select 1 from public.media m
       where m.id = p_media_id and m.couple_id = v_cid and m.user_id = auth.uid()) then
    raise exception 'invalid_media';   -- must be your own upload in this couple
  end if;
  if s.verification = 'text' and coalesce(length(trim(p_text)), 0) < 3 then
    raise exception 'text_required';
  end if;

  sub_id := public.gen_id('sub_');
  insert into public.snick_submissions
    (id, daily_snick_id, couple_id, user_id, type, text, media_id, status)
  values (sub_id, s.id, v_cid, auth.uid(), s.verification, p_text, p_media_id, 'AWAITING_PARTNER');
  update public.daily_snicks set state = 'SUBMITTED' where id = s.id;

  perform public.emit('SNICK_SUBMITTED', jsonb_build_object(
    'coupleId', v_cid, 'userId', auth.uid(), 'snickId', s.id, 'submissionId', sub_id));
  perform public.notify_push(v_cid,
    (select user_id from public.couple_members
     where couple_id = v_cid and user_id <> auth.uid() limit 1),
    'SNICK_AWAITING_CONFIRM', jsonb_build_object('snickId', s.id, 'submissionId', sub_id));
  return jsonb_build_object('submissionId', sub_id, 'status', 'AWAITING_PARTNER');
end $$;

-- Partner confirms (same couple-local day). Only the OTHER partner can.
create or replace function public.snick_confirm(p_submission_id text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare sub record; ds record;
begin
  select * into sub from public.snick_submissions where id = p_submission_id for update;
  if sub is null then raise exception 'not_found'; end if;
  if not public.is_couple_member(sub.couple_id) then raise exception 'forbidden'; end if;
  if sub.user_id = auth.uid() then raise exception 'cannot_confirm_own'; end if;
  if sub.status = 'VERIFIED' then return jsonb_build_object('status','VERIFIED'); end if;
  if sub.status <> 'AWAITING_PARTNER' then raise exception 'not_awaiting_confirmation'; end if;

  select d.local_date, c.tz_offset into ds
  from public.daily_snicks d join public.couples c on c.id = d.couple_id
  where d.id = sub.daily_snick_id;
  if public.couple_local_date(ds.tz_offset) <> ds.local_date then
    raise exception 'confirm_expired';
  end if;

  perform public.emit('PARTNER_CONFIRMED', jsonb_build_object(
    'coupleId', sub.couple_id, 'userId', auth.uid(), 'submissionId', p_submission_id));
  perform public.snick_pass(p_submission_id, 'partner', 1.0, auth.uid());
  perform public.notify_push(sub.couple_id, sub.user_id, 'SNICK_CONFIRMED',
    jsonb_build_object('snickId', sub.daily_snick_id));
  return jsonb_build_object('status', 'VERIFIED');
end $$;

create or replace function public.snick_detail(p_snick_id text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        s record; sub record; state text; hidden boolean; notearned boolean;
        v_total int;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  perform public.snick_maybe_unlock_mystery();

  select ds.*, sc.title, sc.prompt, sc.category, sc.difficulty,
         sc.verification, sc.rarity
  into s
  from public.daily_snicks ds
  join public.snick_catalog sc on sc.id = ds.catalog_id
  where ds.id = p_snick_id and ds.couple_id = v_cid;
  if s is null then raise exception 'not_found'; end if;

  select count(*) into v_total from public.daily_snicks
  where couple_id = v_cid and local_date = s.local_date;

  state := public.snick_state(s.state, s.is_mystery, s.window_start, s.window_end);
  hidden := s.is_mystery and state = 'LOCKED';
  notearned := s.is_mystery and s.window_start is null;

  select * into sub from public.snick_submissions
  where daily_snick_id = s.id order by created_at desc limit 1;

  return jsonb_build_object(
    'id', s.id, 'slot', s.slot_index, 'total', v_total, 'state', state,
    'isMystery', s.is_mystery,
    'windowStart', extract(epoch from s.window_start) * 1000,
    'windowEnd', extract(epoch from s.window_end) * 1000,
    'startedAt', extract(epoch from s.started_at) * 1000,
    'startedByMe', s.started_by = auth.uid(),
    'locked', notearned,
    'title', case when hidden then 'Mystery Snick' else s.title end,
    'prompt', case
      when notearned then 'Baaki saare Snicks poore karo, phir ye khulega.'
      when hidden then 'Window khulte hi pata chalega.'
      else s.prompt end,
    'category', case when hidden then null else s.category end,
    'verification', case when hidden then null else s.verification end,
    'rarity', case when hidden then null else s.rarity end,
    'xp', public.snick_xp(s.difficulty, s.rarity),
    'submission', case when sub is null then null else jsonb_build_object(
      'id', sub.id, 'user_id', sub.user_id, 'type', sub.type,
      'text', sub.text, 'media_id', sub.media_id, 'status', sub.status,
      'created_at', extract(epoch from sub.created_at) * 1000,
      'isMine', sub.user_id = auth.uid(),
      'canConfirm', sub.user_id <> auth.uid() and sub.status = 'AWAITING_PARTNER'
    ) end
  );
end $$;

-- ------------------------------------------------- streak week dots --------
-- 7 booleans, Monday..Sunday of the couple's current local week.
create or replace function public.activity_week() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); c public.couples; v_today date; v_mon date;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select * into c from public.couples where id = v_cid;
  v_today := public.couple_local_date(c.tz_offset);
  v_mon := v_today - (extract(isodow from v_today)::int - 1);
  return jsonb_build_object(
    'today', extract(isodow from v_today)::int - 1,
    'days', (select jsonb_agg(exists (
               select 1 from public.daily_snicks ds
               where ds.couple_id = v_cid and ds.local_date = v_mon + g
                 and ds.state = 'VERIFIED') order by g)
             from generate_series(0, 6) g));
end $$;

-- ------------------------------------------------- Our Journey -------------
create or replace function public.journey_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); tz int; result jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select tz_offset into tz from public.couples where id = v_cid;

  with
  daily as (
    select ds.local_date as d, count(*) as n
    from public.daily_snicks ds
    where ds.couple_id = v_cid and ds.state = 'VERIFIED'
    group by ds.local_date
  ),
  dayxp as (
    select ((x.created_at at time zone 'UTC') + make_interval(mins => tz))::date as d,
           sum(x.amount) as xp
    from public.xp_transactions x
    where x.couple_id = v_cid and x.reason = 'snick_verified'
    group by 1
  ),
  items as (
    -- local noon of that day, as a real instant (so the phone labels it right)
    select public.couple_local_instant(d.d, 12, tz) as at, 'snicks' as kind,
      'Completed ' || d.n || case when d.n = 1 then ' SNICK' else ' SNICKS' end as title,
      coalesce(dx.xp, 0)::int as xp
    from daily d left join dayxp dx on dx.d = d.d
    union all
    select e.created_at, 'paired', 'You got connected', 0
    from public.events e where e.couple_id = v_cid and e.type = 'COUPLE_CREATED'
    union all
    select min(e.created_at), 'first', 'First SNICK Together', 0
    from public.events e where e.couple_id = v_cid and e.type = 'SNICK_VERIFIED'
    having count(*) > 0
    union all
    select e.created_at, 'streak',
      'Hit ' || (e.payload->>'streak') || ' Day Streak!', 0
    from public.events e
    where e.couple_id = v_cid and e.type = 'STREAK_UPDATED'
      and (e.payload->>'streak') in ('3','7','14','30','50','100','200','365')
    union all
    select e.created_at, 'milestone',
      (e.payload->>'milestone') || ' SNICKS together', 0
    from public.events e where e.couple_id = v_cid and e.type = 'MILESTONE_REACHED'
    union all
    select e.created_at, 'bonus', 'Surprise Bonus',
      coalesce(nullif(e.payload->>'amount', '')::int, 0)
    from public.events e where e.couple_id = v_cid and e.type = 'SURPRISE_BONUS'
    union all
    select e.created_at, 'mystery', 'Mystery SNICK unlocked', 0
    from public.events e where e.couple_id = v_cid and e.type = 'MYSTERY_UNLOCKED'
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'at', extract(epoch from at) * 1000, 'kind', kind, 'title', title, 'xp', xp)
      order by at desc), '[]')
  into result
  from (select * from items order by at desc limit 120) t;

  return jsonb_build_object('items', result);
end $$;

-- ------------------------------------------------- Leagues ------------------
-- Only couples that opted in (public) are listed, by nickname. Your own
-- couple is always shown to you, even when private.
create or replace function public.league_list(p_window text default 'weekly')
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); rows jsonb; me jsonb;
begin
  with scored as (
    select c.id, c.nickname, c.league_visibility,
      case when p_window = 'weekly' then
        coalesce((select sum(x.amount) from public.xp_transactions x
                  where x.couple_id = c.id
                    and x.created_at > now() - interval '7 days'), 0)
      else coalesce(s.total_xp, 0) end::int as xp,
      coalesce(s.current_streak, 0) as streak,
      coalesce(s.snicks_completed, 0) as completed
    from public.couples c
    left join public.couple_stats s on s.couple_id = c.id
    where c.state = 'ACTIVE'
      and (c.league_visibility = 'public' or c.id = v_cid)
  ),
  ranked as (
    select *, row_number() over (order by xp desc, completed desc, id) as rank
    from scored where xp > 0 or id = v_cid
  )
  select
    (select coalesce(jsonb_agg(jsonb_build_object(
        'rank', rank, 'name', coalesce(nickname, 'Couple #' || right(id, 4)),
        'xp', xp, 'streak', streak, 'isMe', id = v_cid) order by rank), '[]')
     from ranked where rank <= 50),
    (select jsonb_build_object('rank', rank, 'xp', xp,
        'name', coalesce(nickname, 'Your couple'),
        'visibility', league_visibility)
     from ranked where id = v_cid)
  into rows, me;
  return jsonb_build_object('window', p_window, 'entries', rows, 'me', me);
end $$;

-- ------------------------------------------------- Admin ------------------
-- Admins sign in with the normal app login; the Admin panel appears in
-- Profile when public.users.role = 'admin'. Promote an account with:
--   update public.users set role = 'admin' where email = 'you@example.com';

create or replace function public.admin_users_list(p_q text default null)
returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare q text := nullif(lower(trim(p_q)), '');
begin
  perform public.assert_admin();
  return jsonb_build_object('items', coalesce((
    select jsonb_agg(x order by x.created desc) from (
      select u.id, u.email, coalesce(u.username, u.name) as username, u.role,
        extract(epoch from u.created_at) * 1000 as created,
        (au.banned_until is not null and au.banned_until > now()) as banned,
        (select c.state from public.couple_members m
           join public.couples c on c.id = m.couple_id
          where m.user_id = u.id limit 1) as "coupleState"
      from public.users u
      join auth.users au on au.id = u.id
      where q is null or lower(u.email) like '%' || q || '%'
         or lower(coalesce(u.username, u.name)) like '%' || q || '%'
      order by u.created_at desc
      limit 100
    ) x), '[]'::jsonb));
end $$;

-- Ban = block sign-in (auth banned_until) + revoke sessions. Reversible.
create or replace function public.admin_user_ban(p_user_id uuid, p_ban boolean)
returns jsonb
language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.assert_admin();
  if p_user_id = auth.uid() then raise exception 'cannot_ban_self'; end if;
  update auth.users
  set banned_until = case when p_ban then now() + interval '100 years' else null end
  where id = p_user_id;
  if p_ban then
    delete from auth.refresh_tokens where user_id = p_user_id::text;
  end if;
  insert into public.admin_actions (admin_id, action, target)
  values (auth.uid(), case when p_ban then 'user_ban' else 'user_unban' end, p_user_id::text);
  return jsonb_build_object('ok', true, 'banned', p_ban);
end $$;

-- ------------------------------------------------- privileges --------------
-- Postgres grants EXECUTE to PUBLIC by default, and setup.sql granted every
-- function to anon. Make it explicit for everything this file touches.

-- internal helpers: not callable from the API at all
revoke execute on function
  public.couple_local_now(int),
  public.couple_local_date(int),
  public.couple_local_instant(date, int, int),
  public.username_problem(text),
  public.handle_new_user(),
  public.snick_pick_for_day(text),
  public.snick_ensure_day(),
  public.snick_state(text, boolean, timestamptz, timestamptz)
from public, anon, authenticated;

-- signed-in users only
revoke execute on function
  public.me(), public.couple_status(),
  public.profile_update(text, text), public.couple_update(text, text),
  public.daily_snicks_list(), public.snick_detail(text), public.snick_start(text),
  public.snick_submit(text, text, text), public.snick_confirm(text),
  public.activity_week(), public.journey_list(), public.league_list(text),
  public.admin_users_list(text), public.admin_user_ban(uuid, boolean)
from public, anon;
grant execute on function
  public.me(), public.couple_status(),
  public.profile_update(text, text), public.couple_update(text, text),
  public.daily_snicks_list(), public.snick_detail(text), public.snick_start(text),
  public.snick_submit(text, text, text), public.snick_confirm(text),
  public.activity_week(), public.journey_list(), public.league_list(text),
  public.admin_users_list(text), public.admin_user_ban(uuid, boolean)
to authenticated;

-- deliberately public: sign-up username check
grant execute on function public.username_available(text) to anon, authenticated;

notify pgrst, 'reload schema';

commit;
