-- ============================================================================
-- Migration 12a: Flutter gateway — DDL + session/user/couple helpers
-- Mirrors the FastAPI REST contract so the Flutter app works unchanged.
-- ============================================================================

-- events: monotonic seq for /events/since polling
alter table public.events add column if not exists seq bigint;
create sequence if not exists public.events_seq_seq owned by public.events.seq;
update public.events set seq = nextval('public.events_seq_seq') where seq is null;
alter table public.events alter column seq set default nextval('public.events_seq_seq');
alter table public.events alter column seq set not null;
create index if not exists idx_events_seq on public.events(seq);

-- messages: sender public key travels with the envelope
alter table public.messages add column if not exists sender_public_key text;

-- users: display prefs + push token live in settings jsonb
alter table public.users add column if not exists settings jsonb not null default '{}'::jsonb;

-- ---------------------------------------------------------------- user map --
create or replace function public.fl_user_map() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare u record; c record; p record; s jsonb;
begin
  select * into u from public.users where id = auth.uid();
  if u is null then raise exception 'no_profile'; end if;
  s := u.settings;
  select cx.*, m2.joined_at into c
  from public.couples cx
  join public.couple_members m on m.couple_id = cx.id
  join public.couple_members m2 on m2.couple_id = cx.id and m2.user_id = m.user_id
  where m.user_id = auth.uid()
  limit 1;
  select ux.id, ux.email, ux.name, ux.settings into p
  from public.couple_members m
  join public.users ux on ux.id = m.user_id
  where m.couple_id = c.id and m.user_id <> auth.uid()
  limit 1;
  return jsonb_build_object(
    'id', u.id,
    'email', u.email,
    'display_name', u.name,
    'avatar_emoji', coalesce(s->>'avatar_emoji', '🫶'),
    'couple_id', c.id,
    'partner_name', p.name,
    'partner_emoji', coalesce(p.settings->>'avatar_emoji', '💖'),
    'partner_id', p.id,
    'couple_state', c.state,
    'days_together', case when c.id is null then 0
      else greatest(0, extract(day from now() - c.created_at)::int) end,
    'settings', s,
    'created_at', extract(epoch from u.created_at) * 1000
  );
end $$;

-- --------------------------------------------------------- progression map --
create or replace function public.fl_progression() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        s record; lvl jsonb; cats jsonb; diamonds int; weekly int; monthly int;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select * into s from public.couple_stats where couple_id = v_cid;
  select public.xp_level_for(coalesce(s.total_xp, 0)) into lvl;
  diamonds := coalesce(s.snicks_completed, 0) * 2;
  select coalesce(sum(amount), 0) into weekly from public.xp_transactions
    where couple_id = v_cid and created_at > now() - interval '7 days';
  select coalesce(sum(amount), 0) into monthly from public.xp_transactions
    where couple_id = v_cid and created_at > now() - interval '30 days';
  select coalesce(jsonb_agg(jsonb_build_object(
    'category', c.category, 'completed', c.completed, 'pillar',
    case c.category
      when 'Growth' then 'GROWTH' when 'Romantic' then 'CONNECTION'
      when 'Understanding' then 'CONNECTION' when 'Communication' then 'CONNECTION'
      when 'Teamwork' then 'IMPACT' when 'Challenge' then 'WELLNESS'
      when 'Memory' then 'CONNECTION' when 'Fun' then 'WELLNESS'
      else 'GROWTH' end)), '[]')
  into cats from public.category_progress c where c.couple_id = v_cid;
  return jsonb_build_object(
    'xp', coalesce(s.total_xp, 0),
    'diamonds', diamonds,
    'level', jsonb_build_object(
      'name', lvl->>'name',
      'current', lvl->>'name',
      'next_level_xp', lvl->>'nextAt'),
    'streak', jsonb_build_object(
      'current', coalesce(s.current_streak, 0),
      'longest', coalesce(s.longest_streak, 0)),
    'snicks_completed', coalesce(s.snicks_completed, 0),
    'completion_rate', case when coalesce(s.snicks_offered,0) = 0 then 0
      else round(s.snicks_completed::numeric / s.snicks_offered * 100) end,
    'progress', jsonb_build_object('categories', cats),
    'weekly_xp', weekly, 'monthly_xp', monthly
  );
end $$;

-- ------------------------------------------------------------- diamonds map --
create or replace function public.fl_diamonds() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        s record; weekly int; monthly int;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select * into s from public.couple_stats where couple_id = v_cid;
  select coalesce(sum(amount), 0) into weekly from public.xp_transactions
    where couple_id = v_cid and created_at > now() - interval '7 days';
  select coalesce(sum(amount), 0) into monthly from public.xp_transactions
    where couple_id = v_cid and created_at > now() - interval '30 days';
  return jsonb_build_object(
    'total', coalesce(s.total_xp, 0),
    'diamonds', coalesce(s.snicks_completed, 0) * 2,
    'weekly', weekly / 10, 'monthly', monthly / 10,
    'xp', coalesce(s.total_xp, 0));
end $$;

-- ---------------------------------------------------------------- story ------
create or replace function public.fl_story() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); items jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select coalesce(jsonb_agg(x order by x.at desc), '[]') into items
  from (
    select 'memory' as kind, m.title as title, coalesce(m.note, '') as subtitle,
      extract(epoch from m.created_at) * 1000 as at
    from public.memories m where m.couple_id = v_cid
    union all
    select 'snick', sc.title,
      'Verified together — +' || (public.snick_xp(sc.difficulty, sc.rarity)) || ' XP',
      extract(epoch from ds.window_start) * 1000
    from public.daily_snicks ds
    join public.snick_catalog sc on sc.id = ds.catalog_id
    where ds.couple_id = v_cid and ds.state = 'VERIFIED' and ds.window_start is not null
    union all
    select 'couple', 'Bond started', 'You linked your SnickyLink',
      extract(epoch from c.created_at) * 1000
    from public.couples c where c.id = v_cid
  ) x;
  return jsonb_build_object('timeline', items);
end $$;

create or replace function public.fl_story_card() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        c record; s record; lvl jsonb; top text; names text; n_mem int;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select * into c from public.couples where id = v_cid;
  select * into s from public.couple_stats where couple_id = v_cid;
  select public.xp_level_for(coalesce(s.total_xp, 0)) into lvl;
  select category into top from public.category_progress
    where couple_id = v_cid order by completed desc limit 1;
  select string_agg(u.name, ' & ') into names
    from public.couple_members m join public.users u on u.id = m.user_id
    where m.couple_id = v_cid;
  select count(*) into n_mem from public.memories where couple_id = v_cid;
  return jsonb_build_object(
    'couple_nickname', coalesce(names, 'SnickyLink'),
    'days_together', greatest(0, extract(day from now() - c.created_at)::int),
    'snicks_completed', coalesce(s.snicks_completed, 0),
    'xp', coalesce(s.total_xp, 0),
    'level_name', lvl->>'name',
    'streak', coalesce(s.current_streak, 0),
    'top_category', top, 'memory_count', n_mem);
end $$;
