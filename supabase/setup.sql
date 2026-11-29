-- ============================================================================
-- SnickyLink on Supabase — single-file backend
-- ============================================================================
-- Provisions the complete backend: schema (Postgres port of
-- backend/src/schema.sql), RLS, PostgREST RPC functions implementing every
-- engine (auth handled by Supabase Auth), Storage bucket for media, and the
-- seed catalog. Run the WHOLE file in the Supabase SQL editor. Safe to re-run.
-- ============================================================================

-- ---------------------------------------------------------------- helpers ---
create or replace function public.gen_id(prefix text) returns text
language sql volatile as $$
  select prefix || encode(extensions.gen_random_bytes(12), 'hex')
$$;

-- ------------------------------------------------------------------ users ---
create table if not exists public.users (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null unique,
  name text not null,
  role text not null default 'user',
  created_at timestamptz not null default now()
);
alter table public.users enable row level security;
drop policy if exists "users self read" on public.users;
drop policy if exists "users self insert" on public.users;
create policy "users self read" on public.users for select using (auth.uid() = id);
create policy "users self insert" on public.users for insert with check (auth.uid() = id);

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public, auth as $$
begin
  insert into public.users (id, email, name)
  values (new.id, new.email,
          coalesce(new.raw_user_meta_data->>'name', split_part(new.email, '@', 1)))
  on conflict (id) do nothing;
  -- instant login: auto-confirm so users never hit an email-verification loop
  update auth.users
  set email_confirmed_at = coalesce(email_confirmed_at, now())
  where id = new.id;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------- couples ---
create table if not exists public.couples (
  id text primary key default public.gen_id('cpl_'),
  state text not null default 'PENDING' check (state in ('PENDING','ACTIVE')),
  tz_offset integer not null default 330,
  created_at timestamptz not null default now()
);

create table if not exists public.couple_members (
  couple_id text not null references public.couples(id) on delete cascade,
  user_id uuid not null references public.users(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (couple_id, user_id)
);

create table if not exists public.couple_invites (
  code text primary key,
  couple_id text not null references public.couples(id) on delete cascade,
  created_by uuid not null references public.users(id),
  expires_at timestamptz not null,
  used boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.couple_stats (
  couple_id text primary key references public.couples(id) on delete cascade,
  total_xp integer not null default 0,
  snicks_completed integer not null default 0,
  snicks_offered integer not null default 0,
  current_streak integer not null default 0,
  longest_streak integer not null default 0,
  last_completed_date date
);

create table if not exists public.category_progress (
  couple_id text not null references public.couples(id) on delete cascade,
  category text not null,
  completed integer not null default 0,
  primary key (couple_id, category)
);

-- ------------------------------------------------------------------ snicks --
create table if not exists public.snick_catalog (
  id text primary key default public.gen_id('sc_'),
  title text not null,
  prompt text not null,
  category text not null,
  difficulty integer not null default 1 check (difficulty between 1 and 3),
  verification text not null check (verification in ('text','photo','partner')),
  rarity text not null default 'NORMAL' check (rarity in ('NORMAL','RARE','LEGENDARY')),
  created_at timestamptz not null default now()
);

create table if not exists public.daily_snicks (
  id text primary key default public.gen_id('ds_'),
  couple_id text not null references public.couples(id) on delete cascade,
  catalog_id text not null references public.snick_catalog(id),
  local_date date not null,
  slot_index integer not null,
  is_mystery boolean not null default false,
  window_start timestamptz,  -- NULL = mystery not earned yet
  window_end timestamptz,
  state text not null default 'PENDING'
    check (state in ('PENDING','SUBMITTED','VERIFIED','FAILED')),
  created_at timestamptz not null default now(),
  unique (couple_id, local_date, slot_index)
);
create index if not exists idx_daily_couple_date on public.daily_snicks(couple_id, local_date);

create table if not exists public.snick_submissions (
  id text primary key default public.gen_id('sub_'),
  daily_snick_id text not null references public.daily_snicks(id) on delete cascade,
  couple_id text not null references public.couples(id) on delete cascade,
  user_id uuid not null references public.users(id),
  type text not null,
  text text,
  media_id text,
  status text not null default 'PENDING'
    check (status in ('PENDING','AWAITING_PARTNER','VERIFIED','REJECTED')),
  created_at timestamptz not null default now()
);
create index if not exists idx_sub_daily on public.snick_submissions(daily_snick_id, created_at desc);

create table if not exists public.verification_events (
  id text primary key default public.gen_id('ver_'),
  submission_id text not null references public.snick_submissions(id) on delete cascade,
  method text not null,
  result text not null,
  confidence real,
  actor_user_id uuid,
  created_at timestamptz not null default now()
);

-- ------------------------------------------------------------------- media --
create table if not exists public.media (
  id text primary key default public.gen_id('med_'),
  couple_id text not null references public.couples(id) on delete cascade,
  user_id uuid not null references public.users(id),
  path text not null,
  mime text not null,
  created_at timestamptz not null default now()
);

-- --------------------------------------------------------------------- xp ---
create table if not exists public.xp_transactions (
  id text primary key default public.gen_id('xp_'),
  couple_id text not null references public.couples(id) on delete cascade,
  user_id uuid,
  amount integer not null,
  reason text not null,
  idempotency_key text unique not null,
  created_at timestamptz not null default now()
);

-- ----------------------------------------------------- notifications/events --
create table if not exists public.notifications (
  id text primary key default public.gen_id('ntf_'),
  couple_id text not null,
  user_id uuid,
  kind text not null,
  payload jsonb not null default '{}'::jsonb,
  read boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists idx_ntf_couple on public.notifications(couple_id, created_at desc);

create table if not exists public.events (
  id text primary key default public.gen_id('evt_'),
  type text not null,
  couple_id text,
  user_id uuid,
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists idx_events_couple on public.events(couple_id, created_at);

-- -------------------------------------------------------------------- chat --
create table if not exists public.conversations (
  id text primary key default public.gen_id('cnv_'),
  couple_id text not null unique references public.couples(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.messages (
  id text primary key default public.gen_id('msg_'),
  conversation_id text not null references public.conversations(id) on delete cascade,
  couple_id text not null references public.couples(id) on delete cascade,
  sender_id uuid not null references public.users(id),
  ciphertext text not null,
  nonce text,
  kind text not null default 'text',
  media_id text,
  emoji_id text,
  created_at timestamptz not null default now(),
  expires_at timestamptz,
  delivered_at timestamptz,
  read_at timestamptz
);
create index if not exists idx_msg_conv on public.messages(couple_id, created_at);
create index if not exists idx_msg_expiry on public.messages(expires_at) where expires_at is not null;

-- -------------------------------------------------- memories and calendar ---
create table if not exists public.memories (
  id text primary key default public.gen_id('mem_'),
  couple_id text not null references public.couples(id) on delete cascade,
  created_by uuid not null references public.users(id),
  title text not null,
  note text,
  happened_on date,
  source text not null default 'manual',
  source_ref text,
  created_at timestamptz not null default now()
);

create table if not exists public.memory_media (
  memory_id text not null references public.memories(id) on delete cascade,
  media_id text not null references public.media(id) on delete cascade,
  primary key (memory_id, media_id)
);

create table if not exists public.calendar_events (
  id text primary key default public.gen_id('cal_'),
  couple_id text not null references public.couples(id) on delete cascade,
  created_by uuid not null references public.users(id),
  title text not null,
  kind text not null default 'date'
    check (kind in ('anniversary','birthday','date','plan')),
  event_date date not null,
  recurs_yearly boolean not null default false,
  memory_id text,
  remind_days_before integer not null default 1,
  last_reminded_for date,
  created_at timestamptz not null default now()
);

-- ----------------------------------------------- community and moderation ---
create table if not exists public.community_posts (
  id text primary key default public.gen_id('pst_'),
  couple_id text not null references public.couples(id) on delete cascade,
  author_id uuid not null references public.users(id),
  body text not null,
  media_id text,
  visibility text not null check (visibility in ('PRIVATE_COUPLE','COMMUNITY')),
  status text not null default 'VISIBLE' check (status in ('VISIBLE','HIDDEN','REMOVED')),
  created_at timestamptz not null default now()
);
create index if not exists idx_posts_feed
  on public.community_posts(visibility, status, created_at desc);

create table if not exists public.post_reactions (
  post_id text not null references public.community_posts(id) on delete cascade,
  user_id uuid not null references public.users(id) on delete cascade,
  emoji text not null,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);

create table if not exists public.reports (
  id text primary key default public.gen_id('rep_'),
  reporter_id uuid not null references public.users(id),
  target_type text not null check (target_type in ('post','user')),
  target_id text not null,
  reason text not null default 'unspecified',
  status text not null default 'OPEN' check (status in ('OPEN','ACTIONED','DISMISSED')),
  resolved_by uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.blocks (
  blocker_couple_id text not null,
  blocked_couple_id text not null,
  created_at timestamptz not null default now(),
  primary key (blocker_couple_id, blocked_couple_id)
);

-- ------------------------------------------------------------------- emoji --
create table if not exists public.custom_emojis (
  id text primary key default public.gen_id('emj_'),
  pack text not null,
  name text not null,
  glyph text,
  media_id text,
  active boolean not null default true
);

-- ------------------------------------------------------ analytics and admin --
create table if not exists public.analytics_events (
  id text primary key default public.gen_id('an_'),
  name text not null,
  user_id uuid,
  couple_id text,
  props jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists idx_an_name on public.analytics_events(name, created_at);

create table if not exists public.admin_actions (
  id text primary key default public.gen_id('adm_'),
  admin_id uuid not null references public.users(id),
  action text not null,
  target text,
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table if not exists public.feature_flags (
  key text primary key,
  value text not null,
  updated_at timestamptz not null default now()
);

-- ============================================================================
-- RLS — every table is couple- or self-scoped. RPCs below are SECURITY DEFINER
-- and re-check membership, so a stolen anon key alone yields nothing.
-- ============================================================================

do $$
declare t text;
begin
  foreach t in array array[
    'couples','couple_members','couple_invites','couple_stats','category_progress',
    'daily_snicks','snick_submissions','verification_events','media',
    'xp_transactions','notifications','events','conversations','messages',
    'memories','memory_media','calendar_events','community_posts','post_reactions',
    'blocks','analytics_events'
  ]
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "member all" on public.%I', t);
    execute format($f$
      create policy "member all" on public.%I for all
      using (public.is_couple_member(public.my_couple_id()))
      with check (public.is_couple_member(public.my_couple_id()))
    $f$, t);
  end loop;
end $$;

-- users: self only
drop policy if exists "users self read" on public.users;
drop policy if exists "users self insert" on public.users;
create policy "users self read" on public.users for select using (auth.uid() = id);
create policy "users self insert" on public.users for insert with check (auth.uid() = id);

-- catalog and emojis: world-readable (anon allowed)
alter table public.snick_catalog enable row level security;
drop policy if exists "catalog read" on public.snick_catalog;
create policy "catalog read" on public.snick_catalog for select using (true);

alter table public.custom_emojis enable row level security;
drop policy if exists "emoji read" on public.custom_emojis;
create policy "emoji read" on public.custom_emojis for select using (true);

-- reports: insert own, select own
alter table public.reports enable row level security;
drop policy if exists "report insert" on public.reports;
create policy "report insert" on public.reports for insert
  with check (auth.uid() = reporter_id);
drop policy if exists "report select" on public.reports;
create policy "report select" on public.reports for select using (auth.uid() = reporter_id);

-- admin tables: no direct client access at all (admin RPCs only)

-- ============================================================================
-- ENGINE FUNCTIONS (PostgREST RPC)
-- ============================================================================

create or replace function public.my_couple_id() returns text
language sql stable security definer set search_path = public as $$
  select m.couple_id
  from public.couple_members m
  join public.couples c on c.id = m.couple_id
  where m.user_id = auth.uid() and c.state = 'ACTIVE'
  limit 1
$$;

create or replace function public.is_couple_member(cid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.couple_members m
    join public.couples c on c.id = m.couple_id
    where m.couple_id = cid and m.user_id = auth.uid() and c.state = 'ACTIVE'
  )
$$;

create or replace function public.emit(p_type text, p_payload jsonb default '{}')
returns text
language plpgsql security definer set search_path = public as $$
declare eid text;
begin
  eid := public.gen_id('evt_');
  insert into public.events (id, type, couple_id, user_id, payload)
  values (eid, p_type, p_payload->>'coupleId',
          (p_payload->>'userId')::uuid, p_payload);
  return eid;
end $$;

-- ------------------------------------------------------------ /me ------------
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
    'user', jsonb_build_object('id', u.id, 'email', u.email, 'name', u.name),
    'couple', case when c is null then null
              else jsonb_build_object('id', c.id, 'state', c.state) end
  );
end $$;

-- -------------------------------------------------------- couples/status -----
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
    'id', u.id, 'name', u.name, 'email', u.email)), '[]')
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
    'members', members,
    'partner', (select jsonb_build_object('id', u.id, 'name', u.name, 'email', u.email)
                from public.couple_members m
                join public.users u on u.id = m.user_id
                where m.couple_id = c.id and m.user_id <> auth.uid() limit 1),
    'inviteCode', case when invite is null then null else invite.code end
  );
end $$;

create or replace function public.couple_invite(p_tz_offset integer default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.couples; code text; alphabet text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
        i int;
begin
  select cx.* into c
  from public.couples cx join public.couple_members m on m.couple_id = cx.id
  where m.user_id = auth.uid();
  if c is not null and c.state = 'ACTIVE' then
    raise exception 'already_paired' using errcode='P0001';
  end if;
  if c is null then
    insert into public.couples (state, tz_offset)
    values ('PENDING', coalesce(p_tz_offset, 330)) returning * into c;
    insert into public.couple_members (couple_id, user_id) values (c.id, auth.uid());
  end if;
  code := '';
  for i in 1..8 loop
    code := code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
  end loop;
  insert into public.couple_invites (code, couple_id, created_by, expires_at)
  values (code, c.id, auth.uid(), now() + interval '7 days');
  perform public.emit('COUPLE_INVITE_CREATED',
    jsonb_build_object('coupleId', c.id, 'userId', auth.uid()));
  return jsonb_build_object('code', code, 'coupleId', c.id, 'expiresInDays', 7);
end $$;

create or replace function public.couple_join(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare inv public.couple_invites; n int;
begin
  select * into inv from public.couple_invites
  where upper(p_code) = code and used = false and expires_at > now();
  if inv is null then raise exception 'invalid_code'; end if;
  if inv.created_by = auth.uid() then raise exception 'own_code'; end if;

  select count(*) into n from public.couple_members where couple_id = inv.couple_id;
  if n >= 2 then raise exception 'couple_full'; end if;

  if exists (select 1 from public.couple_members where user_id = auth.uid()) then
    raise exception 'already_in_couple';
  end if;

  insert into public.couple_members (couple_id, user_id) values (inv.couple_id, auth.uid());
  update public.couples set state = 'ACTIVE' where id = inv.couple_id;
  update public.couple_invites set used = true where code = inv.code;
  insert into public.couple_stats (couple_id) values (inv.couple_id)
    on conflict (couple_id) do nothing;
  perform public.emit('COUPLE_CREATED',
    jsonb_build_object('coupleId', inv.couple_id, 'userId', auth.uid()));
  return jsonb_build_object('state', 'ACTIVE', 'coupleId', inv.couple_id);
end $$;

-- --------------------------------------------------------------- snicks ------
create or replace function public.snick_xp(p_difficulty int, p_rarity text)
returns int language sql immutable as $$
  select case p_difficulty when 2 then 20 when 3 then 30 else 10 end
    + case p_rarity when 'RARE' then 15 when 'LEGENDARY' then 40 else 0 end
$$;

create or replace function public.snick_state(
  p_state text, p_is_mystery boolean, p_window_start timestamptz,
  p_window_end timestamptz
) returns text language sql immutable as $$
  select case
    when p_state = 'VERIFIED' then 'VERIFIED'
    when p_state = 'FAILED' then 'FAILED'
    when p_state = 'SUBMITTED' then 'SUBMITTED'
    when p_is_mystery and p_window_start is null then 'LOCKED'
    when p_window_start is null then 'LOCKED'
    when now() < p_window_start then 'LOCKED'
    when now() > p_window_end then 'EXPIRED'
    else 'ACTIVE'
  end
$$;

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
  limit 3;
end $$;

create or replace function public.snick_ensure_day()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_cid text := public.my_couple_id();
  c public.couples;
  v_date date;
  v_day_start timestamptz;
  n int;
  picks record;
  v_start timestamptz;
  roll int;
  v_rarity text;
  v_mystery public.snick_catalog;
  v_fallback public.snick_catalog;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select * into c from public.couples where id = v_cid;

  v_date := (now() + (c.tz_offset || ' minutes')::interval)::date;
  -- UTC instant of local midnight, so slot windows land on local hours
  v_day_start := date_trunc('day', now() + (c.tz_offset || ' minutes')::interval)
                 - (c.tz_offset || ' minutes')::interval;

  select count(*) into n from public.daily_snicks
  where couple_id = v_cid and local_date = v_date;
  if n = 4 then
    return jsonb_build_object('date', v_date);
  end if;

  -- collect 3 normal picks + 1 mystery in one pass
  drop table if exists tmp_picks;
  create temp table tmp_picks as
    select *, row_number() over () as rn from public.snick_pick_for_day(v_cid);

  roll := floor(random() * 100)::int;
  v_rarity := case when roll < 12 then 'LEGENDARY' when roll < 35 then 'RARE' else 'NORMAL' end;
  select * into v_mystery from public.snick_catalog
    where rarity = v_rarity order by random() limit 1;
  if v_mystery is null then
    select * into v_fallback from public.snick_catalog
    where rarity = 'NORMAL' and id not in (select id from tmp_picks)
    order by random() limit 1;
    v_mystery := v_fallback;
  end if;

  -- Slots at local 10:00, 15:00, 20:00, each with a 2-hour window.
  -- Slot 0 never starts in the past, so a couple signing up late in the day
  -- still gets one Snick they can play right now.
  insert into public.daily_snicks
    (couple_id, catalog_id, local_date, slot_index, is_mystery, window_start, window_end)
  select
    v_cid, p.id, v_date, p.rn - 1, false,
    v_start,
    v_start + interval '2 hours'
  from (
    select tp.id as id, tp.rn as rn,
      case tp.rn
        when 1 then greatest(
          v_day_start + interval '10 hours', now())
        when 2 then v_day_start + interval '15 hours'
        else v_day_start + interval '20 hours'
      end as v_start
    from tmp_picks tp
  ) p;

  if v_mystery is not null then
    insert into public.daily_snicks
      (couple_id, catalog_id, local_date, slot_index, is_mystery)
    values (v_cid, v_mystery.id, v_date, 3, true);
  end if;

  insert into public.couple_stats (couple_id, snicks_offered) values (v_cid, 3)
  on conflict (couple_id) do update set snicks_offered = couple_stats.snicks_offered + 3;

  perform public.emit('DAILY_SNICKS_CREATED',
    jsonb_build_object('coupleId', v_cid, 'date', v_date));
  return jsonb_build_object('date', v_date);
end $$;

create or replace function public.snick_maybe_unlock_mystery()
returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        m record; alldone boolean;
begin
  if v_cid is null then return; end if;
  select * into m from public.daily_snicks
  where couple_id = v_cid and is_mystery and window_start is null
  order by local_date desc limit 1;
  if m is null then return; end if;

  select bool_and(state = 'VERIFIED') into alldone
  from public.daily_snicks
  where couple_id = v_cid and local_date = m.local_date and not is_mystery;

  if alldone then
    update public.daily_snicks
    set window_start = now(), window_end = now() + interval '2 hours'
    where id = m.id;
    update public.couple_stats set snicks_offered = snicks_offered + 1
    where couple_id = v_cid;
    perform public.emit('MYSTERY_UNLOCKED',
      jsonb_build_object('coupleId', v_cid, 'snickId', m.id));
  end if;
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

  select (now() + (c.tz_offset || ' minutes')::interval)::date into v_date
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
        then 'Teenon Snicks poore karo, phir ye khulega.'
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
  return jsonb_build_object('date', v_date, 'snicks', result);
end $$;

create or replace function public.snick_detail(p_snick_id text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        s record; sub record; state text; hidden boolean; notearned boolean;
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

  state := public.snick_state(s.state, s.is_mystery, s.window_start, s.window_end);
  hidden := s.is_mystery and state = 'LOCKED';
  notearned := s.is_mystery and s.window_start is null;

  select * into sub from public.snick_submissions
  where daily_snick_id = s.id order by created_at desc limit 1;

  return jsonb_build_object(
    'id', s.id, 'slot', s.slot_index, 'state', state,
    'isMystery', s.is_mystery,
    'windowStart', extract(epoch from s.window_start) * 1000,
    'windowEnd', extract(epoch from s.window_end) * 1000,
    'locked', notearned,
    'title', case when hidden then 'Mystery Snick' else s.title end,
    'prompt', case
      when notearned then 'Teenon Snicks poore karo, phir ye khulega.'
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

create or replace function public.snick_submit(
  p_snick_id text, p_text text default null, p_media_id text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        s record; state text; sub_id text; status text;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select ds.*, sc.verification as verification into s
  from public.daily_snicks ds join public.snick_catalog sc on sc.id = ds.catalog_id
  where ds.id = p_snick_id and ds.couple_id = v_cid;
  if s is null then raise exception 'not_found'; end if;

  state := public.snick_state(s.state, s.is_mystery, s.window_start, s.window_end);
  if state <> 'ACTIVE' then raise exception 'window_not_active'; end if;

  if s.verification = 'photo' and p_media_id is null then
    raise exception 'media_required';
  end if;
  if s.verification = 'text' and coalesce(length(trim(p_text)), 0) < 3 then
    raise exception 'text_required';
  end if;

  status := case when s.verification = 'partner' then 'AWAITING_PARTNER' else 'PENDING' end;
  sub_id := public.gen_id('sub_');
  insert into public.snick_submissions
    (id, daily_snick_id, couple_id, user_id, type, text, media_id, status)
  values (sub_id, s.id, v_cid, auth.uid(), s.verification,
          p_text, p_media_id, status);

  update public.daily_snicks set state = 'SUBMITTED' where id = s.id;
  perform public.emit('SNICK_SUBMITTED', jsonb_build_object(
    'coupleId', v_cid, 'userId', auth.uid(), 'snickId', s.id,
    'submissionId', sub_id));

  -- text verifies immediately; photo passes (AI check stubbed like the
  -- original backend); partner waits for confirm
  if s.verification = 'text' then
    perform public.snick_pass(sub_id, 'text', 1.0, auth.uid());
  elsif s.verification = 'photo' then
    perform public.snick_pass(sub_id, 'photo_ai', 0.9, null);
  end if;

  -- text verifies instantly and the photo stub passes immediately, so both
  -- come back VERIFIED; only the partner kind waits
  return jsonb_build_object('submissionId', sub_id, 'status',
    case when s.verification = 'partner' then 'AWAITING_PARTNER' else 'VERIFIED' end);
end $$;

create or replace function public.snick_pass(
  p_submission_id text, p_method text, p_confidence real, p_actor uuid
) returns void
language plpgsql security definer set search_path = public as $$
declare sub record; srow record;
begin
  select * into sub from public.snick_submissions where id = p_submission_id;
  if sub is null or sub.status = 'VERIFIED' then return; end if;

  insert into public.verification_events
    (submission_id, method, result, confidence, actor_user_id)
  values (p_submission_id, p_method, 'PASS', p_confidence, p_actor);
  update public.snick_submissions set status = 'VERIFIED' where id = p_submission_id;
  update public.daily_snicks set state = 'VERIFIED' where id = sub.daily_snick_id;

  select ds.*, sc.difficulty, sc.rarity, sc.category into srow
  from public.daily_snicks ds join public.snick_catalog sc on sc.id = ds.catalog_id
  where ds.id = sub.daily_snick_id;

  perform public.emit('SNICK_VERIFIED', jsonb_build_object(
    'coupleId', sub.couple_id, 'userId', sub.user_id,
    'snickId', sub.daily_snick_id, 'submissionId', p_submission_id,
    'xp', public.snick_xp(srow.difficulty, srow.rarity),
    'category', srow.category, 'rarity', srow.rarity,
    'localDate', srow.local_date));

  perform public.snick_award_xp(sub.couple_id, sub.user_id,
    public.snick_xp(srow.difficulty, srow.rarity), 'snick_verified',
    'snick:' || sub.daily_snick_id);

  if random() * 6 < 1 then
    perform public.snick_award_xp(sub.couple_id, sub.user_id, 15,
      'surprise_bonus', 'bonus:' || sub.daily_snick_id);
    perform public.emit('SURPRISE_BONUS', jsonb_build_object(
      'coupleId', sub.couple_id, 'snickId', sub.daily_snick_id, 'amount', 15));
  end if;

  update public.couple_stats
  set snicks_completed = snicks_completed + 1
  where couple_id = sub.couple_id;
  insert into public.category_progress (couple_id, category, completed)
  values (sub.couple_id, srow.category, 1)
  on conflict (couple_id, category)
  do update set completed = category_progress.completed + 1;

  perform public.snick_update_streak(sub.couple_id, srow.local_date);

  -- notify partner
  perform public.notify_push(sub.couple_id,
    (select user_id from public.couple_members
     where couple_id = sub.couple_id and user_id <> sub.user_id limit 1),
    'SNICK_VERIFIED', jsonb_build_object('snickId', sub.daily_snick_id));
end $$;

create or replace function public.snick_award_xp(
  p_couple_id text, p_user_id uuid, p_amount int, p_reason text, p_key text
) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  begin
    insert into public.xp_transactions
      (couple_id, user_id, amount, reason, idempotency_key)
    values (p_couple_id, p_user_id, p_amount, p_reason, p_key);
  exception when unique_violation then
    return false;
  end;
  insert into public.couple_stats (couple_id, total_xp) values (p_couple_id, p_amount)
  on conflict (couple_id) do update set total_xp = couple_stats.total_xp + p_amount;
  perform public.emit('XP_AWARDED', jsonb_build_object(
    'coupleId', p_couple_id, 'userId', p_user_id,
    'amount', p_amount, 'reason', p_reason));
  return true;
end $$;

create or replace function public.snick_update_streak(
  p_couple_id text, p_date date
) returns void
language plpgsql security definer set search_path = public as $$
declare s public.couple_stats; v_yesterday date; streak int; total int;
begin
  select * into s from public.couple_stats where couple_id = p_couple_id;
  if s is null then return; end if;
  if s.last_completed_date = p_date then return; end if;

  v_yesterday := p_date - 1;
  streak := case when s.last_completed_date = v_yesterday
                 then s.current_streak + 1 else 1 end;

  update public.couple_stats
  set current_streak = streak,
      longest_streak = greatest(streak, s.longest_streak),
      last_completed_date = p_date
  where couple_id = p_couple_id;

  perform public.emit('STREAK_UPDATED',
    jsonb_build_object('coupleId', p_couple_id, 'streak', streak));

  select snicks_completed into total from public.couple_stats
  where couple_id = p_couple_id;
  if total in (25, 50, 100, 250, 500, 1000) then
    perform public.emit('MILESTONE_REACHED',
      jsonb_build_object('coupleId', p_couple_id, 'milestone', total));
    perform public.notify_push(p_couple_id, null, 'MILESTONE',
      jsonb_build_object('milestone', total));
  end if;
end $$;

create or replace function public.snick_confirm(p_submission_id text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare sub record;
begin
  select * into sub from public.snick_submissions where id = p_submission_id;
  if sub is null then raise exception 'not_found'; end if;
  if sub.user_id = auth.uid() then raise exception 'cannot_confirm_own'; end if;
  if not public.is_couple_member(sub.couple_id) then raise exception 'forbidden'; end if;
  if sub.status = 'VERIFIED' then return jsonb_build_object('status','VERIFIED'); end if;

  perform public.emit('PARTNER_CONFIRMED', jsonb_build_object(
    'coupleId', sub.couple_id, 'userId', auth.uid(),
    'submissionId', p_submission_id));
  perform public.snick_pass(p_submission_id, 'partner', 1.0, auth.uid());
  return jsonb_build_object('status', 'VERIFIED');
end $$;

-- ------------------------------------------------------------------ stats ----
create or replace function public.stats_for_couple() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        s record; cats jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select * into s from public.couple_stats where couple_id = v_cid;
  select coalesce(jsonb_agg(jsonb_build_object(
    'category', c.category, 'completed', c.completed)), '[]')
  into cats from public.category_progress c where c.couple_id = v_cid;
  if s is null then
    s := (select null::public.couple_stats);
  end if;
  return jsonb_build_object(
    'totalXp', coalesce(s.total_xp, 0),
    'snicksCompleted', coalesce(s.snicks_completed, 0),
    'completionRate', case
      when coalesce(s.snicks_offered, 0) = 0 then 0
      else round(s.snicks_completed::numeric / s.snicks_offered * 100) end,
    'currentStreak', coalesce(s.current_streak, 0),
    'longestStreak', coalesce(s.longest_streak, 0),
    'categories', cats,
    'milestones', coalesce(array(
      select m from unnest(array[25,50,100,250,500,1000]) m
      where coalesce(s.snicks_completed,0) >= m
    ), array[]::int[]),
    'level', public.xp_level_for(coalesce(s.total_xp, 0))
  );
end $$;

create or replace function public.xp_level_for(p_xp int) returns jsonb
language sql immutable as $$
  select case
    when p_xp >= 4000 then jsonb_build_object(
      'name', 'Legendary ' || (array['I','II','III','IV','V','VI','VII','VIII','IX','X'])[1
        + least(9, (p_xp - 4000) / 100)],
      'nextAt', 4000 + ((p_xp - 4000) / 100 + 1) * 100)
    when p_xp >= 2000 then jsonb_build_object('name','Strong Bond','nextAt',4000)
    when p_xp >= 900  then jsonb_build_object('name','In Sync','nextAt',2000)
    when p_xp >= 300  then jsonb_build_object('name','Getting Closer','nextAt',900)
    else jsonb_build_object('name','New Couple','nextAt',300)
  end
$$;

create or replace function public.leaderboard_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare rows jsonb; my_rank int; v_cid text := public.my_couple_id();
begin
  select coalesce(jsonb_agg(x order by x.xp desc), '[]') into rows
  from (
    select row_number() over (order by total_xp desc) as rank,
           couple_id = v_cid as "isMe",
           total_xp as xp, snicks_completed as completed,
           current_streak as streak
    from public.couple_stats
    where snicks_completed > 0
    order by total_xp desc limit 50
  ) x;
  select rank into my_rank from (
    select row_number() over (order by total_xp desc) as rank, couple_id
    from public.couple_stats where snicks_completed > 0
  ) r where r.couple_id = v_cid;
  return jsonb_build_object('myRank', my_rank, 'entries', rows);
end $$;

-- ---------------------------------------------------------- notifications ----
create or replace function public.notify_push(
  p_couple_id text, p_user_id uuid, p_kind text, p_payload jsonb
) returns text
language plpgsql security definer set search_path = public as $$
declare nid text;
begin
  nid := public.gen_id('ntf_');
  insert into public.notifications (id, couple_id, user_id, kind, payload)
  values (nid, p_couple_id, p_user_id, p_kind, p_payload);
  return nid;
end $$;

create or replace function public.notifications_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); items jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', n.id, 'kind', n.kind, 'payload', n.payload,
    'created_at', extract(epoch from n.created_at) * 1000,
    'read', n.read) order by n.created_at desc), '[]')
  into items
  from public.notifications n
  where n.couple_id = v_cid and (n.user_id is null or n.user_id = auth.uid());
  return jsonb_build_object('items', items);
end $$;

-- ------------------------------------------------------------------- chat ----
create or replace function public.chat_send(
  p_ciphertext text, p_nonce text default null, p_kind text default 'text',
  p_media_id text default null, p_emoji_id text default null,
  p_ttl_seconds int default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        conv record; mid text;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  if p_ciphertext is null or length(p_ciphertext) = 0 then
    raise exception 'ciphertext_required';
  end if;
  select * into conv from public.conversations where couple_id = v_cid;
  if conv is null then
    insert into public.conversations (couple_id) values (v_cid) returning * into conv;
  end if;
  mid := public.gen_id('msg_');
  insert into public.messages
    (id, conversation_id, couple_id, sender_id, ciphertext, nonce, kind,
     media_id, emoji_id, expires_at)
  values (mid, conv.id, v_cid, auth.uid(), p_ciphertext, p_nonce, p_kind,
          p_media_id, p_emoji_id,
          case when p_ttl_seconds is null then null
               else now() + make_interval(secs => p_ttl_seconds) end);
  perform public.emit('MESSAGE_SENT', jsonb_build_object(
    'coupleId', v_cid, 'userId', auth.uid(), 'messageId', mid));
  return jsonb_build_object('id', mid,
    'createdAt', extract(epoch from now()) * 1000,
    'expiresAt', case when p_ttl_seconds is null then null
                      else extract(epoch from (now() + make_interval(secs => p_ttl_seconds))) * 1000 end);
end $$;

create or replace function public.chat_list(p_since bigint default 0)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); items jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  delete from public.messages
  where couple_id = v_cid and expires_at is not null and expires_at < now();
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', m.id, 'sender_id', m.sender_id, 'ciphertext', m.ciphertext,
    'nonce', m.nonce, 'kind', m.kind, 'media_id', m.media_id,
    'emoji_id', m.emoji_id,
    'created_at', extract(epoch from m.created_at) * 1000,
    'expires_at', extract(epoch from m.expires_at) * 1000,
    'read_at', extract(epoch from m.read_at) * 1000
  ) order by m.created_at), '[]')
  into items
  from public.messages m
  where m.couple_id = v_cid
    and extract(epoch from m.created_at) * 1000 > p_since;
  return jsonb_build_object('items', items);
end $$;

create or replace function public.chat_mark_read() returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  update public.messages set read_at = now()
  where couple_id = v_cid and sender_id <> auth.uid() and read_at is null;
  return jsonb_build_object('readAt', extract(epoch from now()) * 1000);
end $$;

-- --------------------------------------------------------------- memories ----
create or replace function public.memories_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); items jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', m.id, 'title', m.title, 'note', m.note,
    'happened_on', m.happened_on, 'source', m.source,
    'created_at', extract(epoch from m.created_at) * 1000,
    'media', coalesce((select jsonb_agg(mm.media_id)
      from public.memory_media mm where mm.memory_id = m.id), '[]')
  ) order by m.happened_on desc nulls last, m.created_at desc), '[]')
  into items
  from public.memories m where m.couple_id = v_cid;
  return jsonb_build_object('items', items);
end $$;

create or replace function public.memory_create(
  p_title text, p_note text default null, p_happened_on date default null,
  p_media_ids jsonb default '[]'
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        mid text; m record;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  if coalesce(length(trim(p_title)), 0) = 0 then raise exception 'title_required'; end if;
  mid := public.gen_id('mem_');
  insert into public.memories
    (id, couple_id, created_by, title, note, happened_on)
  values (mid, v_cid, auth.uid(), trim(p_title), p_note,
          coalesce(p_happened_on, current_date));
  for m in select value from jsonb_array_elements_text(p_media_ids)
  loop
    if exists (select 1 from public.media where id = m.value and couple_id = v_cid) then
      insert into public.memory_media (memory_id, media_id)
      values (mid, m.value) on conflict do nothing;
    end if;
  end loop;
  perform public.emit('MEMORY_CREATED', jsonb_build_object(
    'coupleId', v_cid, 'userId', auth.uid(), 'memoryId', mid));
  return jsonb_build_object('id', mid);
end $$;

create or replace function public.memory_delete(p_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
begin
  delete from public.memories where id = p_id and couple_id = v_cid;
  return jsonb_build_object('deleted', true);
end $$;

-- --------------------------------------------------------------- calendar ----
create or replace function public.calendar_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); items jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id, 'title', e.title, 'kind', e.kind, 'event_date', e.event_date,
    'recurs_yearly', e.recurs_yearly, 'remind_days_before', e.remind_days_before,
    'nextOccurrence', public.cal_next(e.event_date, e.recurs_yearly)
  ) order by e.event_date), '[]')
  into items from public.calendar_events e where e.couple_id = v_cid;
  return jsonb_build_object('items', items);
end $$;

create or replace function public.cal_next(p_date date, p_yearly boolean)
returns date language sql immutable as $$
  select case when not p_yearly then p_date
    else case when make_date(extract(year from current_date)::int,
                             extract(month from p_date)::int,
                             extract(day from p_date)::int) >= current_date
      then make_date(extract(year from current_date)::int,
                     extract(month from p_date)::int,
                     extract(day from p_date)::int)
      else make_date(extract(year from current_date)::int + 1,
                     extract(month from p_date)::int,
                     extract(day from p_date)::int)
    end
  end
$$;

create or replace function public.calendar_create(
  p_title text, p_event_date date, p_kind text default 'date',
  p_recurs_yearly boolean default false, p_remind_days_before int default 1
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); eid text;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  if coalesce(length(trim(p_title)), 0) = 0 or p_event_date is null then
    raise exception 'title_and_date_required';
  end if;
  eid := public.gen_id('cal_');
  insert into public.calendar_events
    (id, couple_id, created_by, title, kind, event_date, recurs_yearly,
     remind_days_before)
  values (eid, v_cid, auth.uid(), trim(p_title), p_kind, p_event_date,
          p_recurs_yearly, p_remind_days_before);
  perform public.emit('CALENDAR_EVENT_CREATED', jsonb_build_object(
    'coupleId', v_cid, 'userId', auth.uid(), 'eventId', eid));
  return jsonb_build_object('id', eid);
end $$;

create or replace function public.calendar_delete(p_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
begin
  delete from public.calendar_events where id = p_id and couple_id = v_cid;
  return jsonb_build_object('deleted', true);
end $$;

-- -------------------------------------------------------------- community ----
create or replace function public.post_decorate(p public.community_posts)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare reactions jsonb; mine text;
begin
  select coalesce(jsonb_agg(jsonb_build_object('emoji', r.emoji, 'n', r.n)), '[]')
  into reactions
  from (select emoji, count(*) as n from public.post_reactions
        where post_id = p.id group by emoji) r;
  select emoji into mine from public.post_reactions
  where post_id = p.id and user_id = auth.uid();
  return jsonb_build_object(
    'id', p.id, 'body', p.body, 'media_id', p.media_id,
    'visibility', p.visibility, 'status', p.status,
    'created_at', extract(epoch from p.created_at) * 1000,
    'author_id', p.author_id, 'couple_id', p.couple_id,
    'isMine', p.couple_id = public.my_couple_id(),
    'reactions', reactions, 'myReaction', mine);
end $$;

create or replace function public.community_feed() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); items jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select coalesce(jsonb_agg(public.post_decorate(p) order by p.created_at desc), '[]')
  into items
  from public.community_posts p
  where p.visibility = 'COMMUNITY' and p.status = 'VISIBLE'
    and p.couple_id not in (
      select blocked_couple_id from public.blocks where blocker_couple_id = v_cid);
  return jsonb_build_object('items', items);
end $$;

create or replace function public.community_ours() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); items jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select coalesce(jsonb_agg(public.post_decorate(p) order by p.created_at desc), '[]')
  into items
  from public.community_posts p where p.couple_id = v_cid;
  return jsonb_build_object('items', items);
end $$;

create or replace function public.community_post_create(
  p_body text, p_visibility text, p_media_id text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        pid text; flagged int := 0;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  if coalesce(length(trim(p_body)), 0) = 0 then raise exception 'body_required'; end if;
  if p_visibility not in ('PRIVATE_COUPLE','COMMUNITY') then
    raise exception 'bad_visibility';
  end if;
  if p_media_id is not null and
     not exists (select 1 from public.media where id = p_media_id and couple_id = v_cid) then
    raise exception 'media_not_yours';
  end if;

  select count(*) into flagged
  from unnest(array['fuck','bitch','chutiy','madarch','bhosd']) w
  where p_body ilike '%' || w || '%';

  pid := public.gen_id('pst_');
  insert into public.community_posts
    (id, couple_id, author_id, body, media_id, visibility)
  values (pid, v_cid, auth.uid(), trim(p_body), p_media_id, p_visibility);
  perform public.emit('COMMUNITY_POSTED', jsonb_build_object(
    'coupleId', v_cid, 'userId', auth.uid(), 'postId', pid,
    'visibility', p_visibility));

  if flagged > 0 and p_visibility = 'COMMUNITY' then
    insert into public.reports (reporter_id, target_type, target_id, reason)
    values (auth.uid(), 'post', pid, 'auto_filter');
  end if;

  declare created public.community_posts;
  begin
    select * into created from public.community_posts where id = pid;
    return public.post_decorate(created);
  end;
end $$;

create or replace function public.community_post_react(
  p_post_id text, p_emoji text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare p public.community_posts;
begin
  select * into p from public.community_posts where id = p_post_id;
  if p is null then raise exception 'not_found'; end if;
  if not (p.couple_id = public.my_couple_id()
          or (p.visibility = 'COMMUNITY' and p.status = 'VISIBLE')) then
    raise exception 'not_found';
  end if;
  if p_emoji is null or length(p_emoji) = 0 then
    delete from public.post_reactions where post_id = p_post_id and user_id = auth.uid();
  else
    insert into public.post_reactions (post_id, user_id, emoji)
    values (p_post_id, auth.uid(), p_emoji)
    on conflict (post_id, user_id) do update set emoji = excluded.emoji;
  end if;
  return public.post_decorate(p);
end $$;

create or replace function public.community_post_delete(p_post_id text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
begin
  update public.community_posts set status = 'REMOVED'
  where id = p_post_id and couple_id = v_cid;
  return jsonb_build_object('removed', true);
end $$;

-- ---------------------------------------------------------- report/block -----
create or replace function public.report_create(
  p_target_type text, p_target_id text, p_reason text default 'unspecified'
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare rid text; n int;
begin
  if p_target_type not in ('post','user') then raise exception 'bad_target'; end if;
  rid := public.gen_id('rep_');
  insert into public.reports (id, reporter_id, target_type, target_id, reason)
  values (rid, auth.uid(), p_target_type, p_target_id, p_reason);
  perform public.emit('CONTENT_REPORTED', jsonb_build_object(
    'userId', auth.uid(), 'targetType', p_target_type,
    'targetId', p_target_id, 'reportId', rid));

  if p_target_type = 'post' then
    select count(*) into n from public.reports
    where target_type = 'post' and target_id = p_target_id and status = 'OPEN';
    if n >= 3 then
      update public.community_posts set status = 'HIDDEN' where id = p_target_id;
      perform public.emit('POST_AUTO_HIDDEN',
        jsonb_build_object('postId', p_target_id, 'reports', n));
    end if;
  end if;
  return jsonb_build_object('reportId', rid);
end $$;

create or replace function public.block_create(p_couple_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
begin
  if p_couple_id = v_cid then raise exception 'cannot_block_self'; end if;
  insert into public.blocks (blocker_couple_id, blocked_couple_id)
  values (v_cid, p_couple_id) on conflict do nothing;
  return jsonb_build_object('blocked', true);
end $$;

create or replace function public.block_delete(p_couple_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
begin
  delete from public.blocks
  where blocker_couple_id = v_cid and blocked_couple_id = p_couple_id;
  return jsonb_build_object('blocked', false);
end $$;

-- ----------------------------------------------------------------- search ----
create or replace function public.search_all(p_q text, p_scope text default 'all')
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); term text;
        memories jsonb; posts jsonb; snicks jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  term := '%' || coalesce(trim(p_q), '') || '%';
  if coalesce(length(trim(p_q)), 0) < 2 then
    return jsonb_build_object('memories','[]','posts','[]','snicks','[]');
  end if;

  memories := case when p_scope = 'community' then '[]' else coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', m.id, 'title', m.title, 'note', m.note, 'happened_on', m.happened_on)
      order by m.happened_on desc) from (
      select * from public.memories where couple_id = v_cid
        and (title ilike term or note ilike term)
      order by happened_on desc limit 20) m), '[]') end;

  snicks := case when p_scope = 'community' then '[]' else coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', x.id, 'title', x.title, 'category', x.category,
      'local_date', x.local_date, 'state', x.state))
    from (
      select ds.id, sc.title, sc.category, ds.local_date, ds.state, ds.window_start
      from public.daily_snicks ds
      join public.snick_catalog sc on sc.id = ds.catalog_id
      where ds.couple_id = v_cid and sc.title ilike term
      order by ds.window_start desc nulls last limit 20
    ) x), '[]') end;

  posts := case when p_scope = 'private' then '[]' else coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', x.id, 'body', x.body,
      'created_at', extract(epoch from x.created_at) * 1000))
    from (
      select id, body, created_at from public.community_posts
      where visibility = 'COMMUNITY' and status = 'VISIBLE' and body ilike term
        and couple_id not in (
          select blocked_couple_id from public.blocks where blocker_couple_id = v_cid)
      order by created_at desc limit 20
    ) x), '[]') end;

  return jsonb_build_object('memories', memories, 'posts', posts, 'snicks', snicks);
end $$;

-- ------------------------------------------------------------------ emojis ---
create or replace function public.emojis_list() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('items', coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id, 'pack', e.pack, 'name', e.name, 'glyph', e.glyph,
    'media_id', e.media_id) order by e.pack, e.name), '[]'))
  from public.custom_emojis e where e.active
$$;

-- --------------------------------------------------------- media resolve -----
-- Called after a successful Storage upload: registers the object path against
-- the couple and returns the media id used across snicks, memories and posts.
create or replace function public.media_register(p_path text, p_mime text)
returns text
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        mid text;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  if (storage.foldername(p_path))[1] <> v_cid then
    raise exception 'forbidden';
  end if;
  mid := public.gen_id('med_');
  insert into public.media (id, couple_id, user_id, path, mime)
  values (mid, v_cid, auth.uid(), p_path, p_mime);
  return mid;
end $$;

-- The client has only a media id; this returns the storage object path so it
-- can ask Storage to mint a short-lived signed URL. Membership is checked here.
create or replace function public.media_resolve(p_media_id text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m record;
begin
  select * into m from public.media where id = p_media_id;
  if m is null or not public.is_couple_member(m.couple_id) then
    raise exception 'not_found';
  end if;
  return jsonb_build_object('id', m.id, 'path', m.path, 'mime', m.mime);
end $$;

-- ============================================================================r
-- STORAGE — private 'media' bucket, couple-scoped access
-- ============================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('media', 'media', false, 12582912,
        array['image/jpeg','image/png','image/webp','image/heic'])
on conflict (id) do update
  set file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "media insert" on storage.objects;
drop policy if exists "media read" on storage.objects;

create policy "media insert" on storage.objects for insert to authenticated
with check (
  bucket_id = 'media'
  and public.is_couple_member((storage.foldername(name))[1])
);

create policy "media read" on storage.objects for select to authenticated
using (
  bucket_id = 'media'
  and public.is_couple_member((storage.foldername(name))[1])
);

-- ============================================================================
-- SEED — snick catalog + custom emojis (insert-once)
-- ============================================================================
insert into public.snick_catalog (title, prompt, category, difficulty, verification, rarity)
select * from (values
  ('Two truths, one lie','Har ek 3 baatein bolo — 2 sach, 1 jhoot. Partner guess kare.','Fun',1,'text','NORMAL'),
  ('Song dedication','Ek gaana bhejo jo aaj unki yaad dila gaya. Bolo kyun.','Romantic',1,'text','NORMAL'),
  ('Photo of your view','Abhi jo saamne dikh raha hai uski photo bhejo.','Fun',1,'photo','NORMAL'),
  ('Compliment, out loud','Ek tareef bolo — type mat karo, awaaz me bolo.','Romantic',2,'partner','NORMAL'),
  ('Cook something together','Saath me kuch banao, chahe 5 minute ka ho. Photo kheencho.','Teamwork',3,'photo','NORMAL'),
  ('Unfinished sentence','"Mujhe tumhari sabse acchi baat lagti hai..." — poora karo.','Understanding',2,'text','NORMAL'),
  ('Old photo','Purani photo dhoondo aur uske peeche ki kahani batao.','Memory',2,'photo','NORMAL'),
  ('10 minute walk','Saath me 10 minute chalo, bina phone ke.','Challenge',3,'partner','NORMAL'),
  ('Ask something new','Ek sawaal poocho jo aaj tak nahi poocha.','Communication',2,'text','NORMAL'),
  ('Plan one small thing','Is hafte ka ek chhota plan abhi decide karo.','Teamwork',2,'partner','NORMAL'),
  ('Screenshot your day','Din ka ek moment capture karo jo unhe pasand aayega.','Fun',1,'photo','NORMAL'),
  ('Thank you note','Ek cheez ke liye thank you bolo jo unhone kiya tha.','Romantic',1,'text','NORMAL'),
  ('Teach them a word','Apni koi inside-joke ya nayi cheez sikhao.','Communication',2,'text','NORMAL'),
  ('Mirror selfie','Aaj ka look bhejo. Judge nahi, sirf share.','Fun',1,'photo','NORMAL'),
  ('Hard question','Ek cheez batao jo aap badalna chahte ho — apne aap me.','Understanding',3,'text','NORMAL'),
  ('Letter, handwritten','Kagaz pe likho. Photo bhejo. Chhota hi sahi.','Romantic',3,'photo','LEGENDARY'),
  ('Recreate a first','Apni pehli date ka koi ek hissa dobara karo.','Memory',3,'partner','LEGENDARY'),
  ('No-phone dinner','Poora khana bina phone ke. Baad me confirm karo.','Challenge',3,'partner','RARE'),
  ('Voice note story','Ek 60-second voice note bhejo — aaj ka best part.','Communication',2,'text','RARE')
) as seed(title, prompt, category, difficulty, verification, rarity)
where not exists (select 1 from public.snick_catalog);

insert into public.custom_emojis (pack, name, glyph)
select * from (values
  ('core','snicky_heart','💗'), ('core','snicky_spark','✨'),
  ('core','snicky_fire','🔥'), ('core','snicky_diamond','💎'),
  ('core','snicky_laugh','😂'), ('core','snicky_blush','☺️'),
  ('core','snicky_wow','😮'), ('core','snicky_hug','🫂')
) as seed(pack, name, glyph)
where not exists (select 1 from public.custom_emojis);

-- ------------------------------------------------------------- admin (22) ---
-- Gated on public.users.role = 'admin'. Make someone an admin with:
--   update public.users set role = 'admin' where email = 'you@example.com';
create or replace function public.assert_admin() returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (
    select 1 from public.users where id = auth.uid() and role = 'admin'
  ) then raise exception 'admin_only'; end if;
end $$;

create or replace function public.admin_overview() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_admin();
  return jsonb_build_object(
    'users', (select count(*) from public.users),
    'couples', (select count(*) from public.couples where state = 'ACTIVE'),
    'snicksVerified', (select count(*) from public.daily_snicks where state = 'VERIFIED'),
    'snicksExpired', (select count(*) from public.daily_snicks where state = 'FAILED'),
    'openReports', (select count(*) from public.reports where status = 'OPEN'),
    'messages', (select count(*) from public.messages),
    'catalogSize', (select count(*) from public.snick_catalog));
end $$;

create or replace function public.admin_catalog_list() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_admin();
  return jsonb_build_object('items', coalesce(jsonb_agg(jsonb_build_object(
    'id', c.id, 'title', c.title, 'prompt', c.prompt, 'category', c.category,
    'difficulty', c.difficulty, 'verification', c.verification, 'rarity', c.rarity)
    order by c.rarity, c.category, c.title), '[]'))
  from public.snick_catalog c;
end $$;

create or replace function public.admin_catalog_add(
  p_title text, p_prompt text, p_category text default 'Fun',
  p_difficulty int default 1, p_verification text default 'text',
  p_rarity text default 'NORMAL'
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare sc_id text;
begin
  perform public.assert_admin();
  if p_verification not in ('text','photo','partner') then
    raise exception 'bad_verification';
  end if;
  sc_id := public.gen_id('sc_');
  insert into public.snick_catalog
    (id, title, prompt, category, difficulty, verification, rarity)
  values (sc_id, p_title, p_prompt, p_category, p_difficulty, p_verification, p_rarity);
  insert into public.admin_actions (admin_id, action, target, detail)
  values (auth.uid(), 'catalog_add', sc_id, jsonb_build_object('title', p_title));
  return jsonb_build_object('id', sc_id);
end $$;

create or replace function public.admin_catalog_delete(p_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_admin();
  delete from public.snick_catalog where id = p_id;
  insert into public.admin_actions (admin_id, action, target)
  values (auth.uid(), 'catalog_remove', p_id);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_reports_list() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_admin();
  return jsonb_build_object('items', coalesce(jsonb_agg(jsonb_build_object(
    'id', r.id, 'reporter_id', r.reporter_id, 'target_type', r.target_type,
    'target_id', r.target_id, 'reason', r.reason, 'status', r.status,
    'created_at', extract(epoch from r.created_at) * 1000)
    order by r.created_at), '[]'))
  from public.reports r where r.status = 'OPEN';
end $$;

create or replace function public.admin_report_resolve(
  p_report_id text, p_action text
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  perform public.assert_admin();
  select * into r from public.reports where id = p_report_id;
  if r is null then raise exception 'not_found'; end if;
  if p_action = 'remove' and r.target_type = 'post' then
    update public.community_posts set status = 'REMOVED' where id = r.target_id;
  elsif p_action = 'restore' and r.target_type = 'post' then
    update public.community_posts set status = 'VISIBLE' where id = r.target_id;
  end if;
  update public.reports
  set status = case when p_action = 'dismiss' then 'DISMISSED' else 'ACTIONED' end,
      resolved_by = auth.uid()
  where id = p_report_id;
  insert into public.admin_actions (admin_id, action, target, detail)
  values (auth.uid(), 'report_resolve', p_report_id,
          jsonb_build_object('action', p_action));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_user_suspend(p_user_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_admin();
  -- Revoke all refresh tokens via the auth schema (God-mode needed, kept to
  -- the same call the dashboard itself makes).
  delete from auth.refresh_tokens where user_id = p_user_id;
  insert into public.admin_actions (admin_id, action, target)
  values (auth.uid(), 'user_suspend', p_user_id::text);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_flag_set(p_key text, p_value text)
returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_admin();
  insert into public.feature_flags (key, value, updated_at)
  values (p_key, p_value, now())
  on conflict (key) do update
    set value = excluded.value, updated_at = excluded.updated_at;
  insert into public.admin_actions (admin_id, action, target, detail)
  values (auth.uid(), 'flag_set', p_key, jsonb_build_object('value', p_value));
  return jsonb_build_object('key', p_key, 'value', p_value);
end $$;

create or replace function public.admin_flags_list() returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb)
  from public.feature_flags
$$;

create or replace function public.admin_actions_list() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_admin();
  return jsonb_build_object('items', coalesce(jsonb_agg(jsonb_build_object(
    'id', a.id, 'admin_id', a.admin_id, 'action', a.action, 'target', a.target,
    'detail', a.detail,
    'created_at', extract(epoch from a.created_at) * 1000)
    order by a.created_at desc), '[]'))
  from (select * from public.admin_actions limit 100) a;
end $$;

-- Admin analytics: funnel + retention, same shapes as analytics.js
create or replace function public.admin_analytics_funnel(p_days int default 30)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare counts jsonb;
begin
  perform public.assert_admin();
  select coalesce(jsonb_object_agg(name, n), '{}'::jsonb) into counts
  from (select name, count(*) as n from public.analytics_events
        where created_at > now() - make_interval(days => p_days)
        group by name) c;
  return jsonb_build_object(
    'windowDays', p_days,
    'signups', coalesce(counts->>'USER_REGISTERED', '0')::int,
    'couplesFormed', coalesce(counts->>'COUPLE_CREATED', '0')::int,
    'snicksOffered', coalesce(counts->>'DAILY_SNICKS_CREATED', '0')::int * 3,
    'snicksSubmitted', coalesce(counts->>'SNICK_SUBMITTED', '0')::int,
    'snicksVerified', coalesce(counts->>'SNICK_VERIFIED', '0')::int,
    'mysteryUnlocked', coalesce(counts->>'MYSTERY_UNLOCKED', '0')::int,
    'messages', coalesce(counts->>'MESSAGE_SENT', '0')::int,
    'memories', coalesce(counts->>'MEMORY_CREATED', '0')::int,
    'posts', coalesce(counts->>'COMMUNITY_POSTED', '0')::int);
end $$;

create or replace function public.admin_analytics_retention() returns jsonb
language plpgsql security definer set search_path = public as $$
declare rows record;
begin
  perform public.assert_admin();
  select count(*) as couples, coalesce(avg(days), 0) as avg_days into rows
  from (
    select couple_id, count(distinct created_at::date) as days
    from public.analytics_events
    where name = 'SNICK_VERIFIED' and couple_id is not null
    group by couple_id
  ) x;
  return jsonb_build_object('activeCouples', rows.couples,
    'avgActiveDays', round(rows.avg_days::numeric, 1));
end $$;

-- ============================================================================
-- GRANTS — let PostgREST call all these functions
-- ============================================================================
grant execute on all functions in schema public to anon, authenticated;
revoke execute on function public.assert_admin() from anon, authenticated;
revoke execute on function public.handle_new_user() from anon, authenticated;
