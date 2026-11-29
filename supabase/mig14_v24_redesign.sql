-- ============================================================================
-- Migration 14 (app v2.4): redesign support
--   * 4 daily SNICKS = 3 timed + 1 Mystery (unlocks after the 3 are verified)
--   * Weekly (2) and Monthly (1) SNICKS, same Start -> Done -> Partner confirm
--   * Couple avatar (cartoon preset or own photo) + city (for Local leaderboard)
--   * League list with scope: global | local (same city)
--   * "To verify" list for the Home screen
--   * Community: photo posts (caption optional), photos visible to other couples
-- Run once in Supabase -> SQL Editor (whole file). Safe to re-run.
-- ============================================================================
begin;

-- ------------------------------------------------------------ schema -------
alter table public.snick_catalog add column if not exists cadence text not null default 'DAY';
do $$ begin
  alter table public.snick_catalog add constraint snick_catalog_cadence_chk
    check (cadence in ('DAY','WEEK','MONTH'));
exception when duplicate_object then null; end $$;

alter table public.daily_snicks add column if not exists period text not null default 'DAY';
do $$ begin
  alter table public.daily_snicks add constraint daily_snicks_period_chk
    check (period in ('DAY','WEEK','MONTH'));
exception when duplicate_object then null; end $$;

alter table public.couples add column if not exists avatar text;
alter table public.couples add column if not exists city text;

-- weekly / monthly content (insert-once by title)
insert into public.snick_catalog (title, prompt, category, difficulty, verification, rarity, cadence)
select v.* from (values
  ('Date night, planned by one','Is hafte ek partner poori date plan kare — surprise rakho. Ek photo bhejo.','Romantic',3,'photo','RARE','WEEK'),
  ('Gratitude list','Ek dusre ke liye 5 cheezein likho jinke liye aap thankful ho.','Romantic',2,'text','NORMAL','WEEK'),
  ('Try something new','Saath me kuch aisa karo jo pehle kabhi nahi kiya — chhota hi sahi.','Challenge',3,'photo','NORMAL','WEEK'),
  ('Future talk','15 minute baat karo: agle 1 saal me saath kya chahte ho.','Communication',3,'partner','NORMAL','WEEK'),
  ('Phone-free evening','Ek poori shaam bina phone ke saath bitao.','Challenge',3,'partner','NORMAL','WEEK'),
  ('Cook their favourite','Unka favourite khana banao ya surprise me mangwao.','Teamwork',2,'photo','NORMAL','WEEK'),
  ('Our month in photos','Is mahine ki 5 best photos chuno aur ek collage banao.','Memory',3,'photo','RARE','MONTH'),
  ('Relationship check-in','Baith ke baat karo: is mahine kya accha gaya, kya aur better ho sakta hai.','Understanding',3,'partner','NORMAL','MONTH'),
  ('Mini adventure','Apne shehar me ek nayi jagah saath me explore karo.','Challenge',3,'photo','RARE','MONTH'),
  ('Letter to future us','Ek letter likho jo 1 saal baad saath padhoge.','Romantic',3,'text','LEGENDARY','MONTH'),
  ('Learn a skill together','Saath me ek chhoti skill seekho — dance step, recipe ya game.','Teamwork',3,'partner','NORMAL','MONTH')
) as v(title, prompt, category, difficulty, verification, rarity, cadence)
where not exists (select 1 from public.snick_catalog c where c.title = v.title);

-- weekly x2 XP, monthly x4 XP
create or replace function public.snick_xp_for(p_difficulty int, p_rarity text, p_period text)
returns int language sql immutable as $$
  select public.snick_xp(p_difficulty, p_rarity)
       * case p_period when 'WEEK' then 2 when 'MONTH' then 4 else 1 end
$$;

-- ------------------------------------------------ daily: 3 timed + mystery --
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
  where sc.rarity = 'NORMAL' and sc.cadence = 'DAY'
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
  roll int;
  v_rarity text;
  v_mystery public.snick_catalog;
  n_timed int;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  perform pg_advisory_xact_lock(hashtext('snick_day'), hashtext(v_cid));

  select * into c from public.couples where id = v_cid;
  v_date := public.couple_local_date(c.tz_offset);

  -- an existing day (older 4+1 days included) is left untouched
  if exists (select 1 from public.daily_snicks
             where couple_id = v_cid and local_date = v_date and period = 'DAY') then
    return jsonb_build_object('date', v_date);
  end if;

  drop table if exists tmp_picks;
  create temp table tmp_picks on commit drop as
    select *, row_number() over () as rn from public.snick_pick_for_day(v_cid);

  roll := floor(random() * 100)::int;
  v_rarity := case when roll < 12 then 'LEGENDARY' when roll < 35 then 'RARE' else 'NORMAL' end;
  select * into v_mystery from public.snick_catalog
    where rarity = v_rarity and cadence = 'DAY' and id not in (select id from tmp_picks)
    order by random() limit 1;
  if v_mystery is null then
    select * into v_mystery from public.snick_catalog
    where cadence = 'DAY' and id not in (select id from tmp_picks)
    order by (rarity = 'NORMAL') desc, random() limit 1;
  end if;

  -- 3 timed slots at couple-local 09:00, 14:00, 20:00 (2-hour windows).
  insert into public.daily_snicks
    (couple_id, catalog_id, local_date, slot_index, is_mystery, window_start, window_end, period)
  select v_cid, p.id, v_date, p.rn - 1, false, p.v_start, p.v_start + interval '2 hours', 'DAY'
  from (
    select tp.id, tp.rn,
      case tp.rn
        when 1 then greatest(public.couple_local_instant(v_date, 9, c.tz_offset), now())
        when 2 then public.couple_local_instant(v_date, 14, c.tz_offset)
        else public.couple_local_instant(v_date, 20, c.tz_offset)
      end as v_start
    from tmp_picks tp
  ) p;
  get diagnostics n_timed = row_count;

  -- 4th SNICK: Mystery, unlocks once the 3 timed ones are verified
  if v_mystery is not null then
    insert into public.daily_snicks
      (couple_id, catalog_id, local_date, slot_index, is_mystery, period)
    values (v_cid, v_mystery.id, v_date, 3, true, 'DAY');
  end if;

  insert into public.couple_stats (couple_id, snicks_offered) values (v_cid, n_timed)
  on conflict (couple_id) do update set snicks_offered = couple_stats.snicks_offered + n_timed;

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
  where couple_id = v_cid and is_mystery and window_start is null and period = 'DAY'
  order by local_date desc limit 1;
  if m is null then return; end if;

  select bool_and(state = 'VERIFIED') into alldone
  from public.daily_snicks
  where couple_id = v_cid and local_date = m.local_date
    and not is_mystery and period = 'DAY';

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

-- ------------------------------------------------ shared list builder ------
create or replace function public.snick_list_for(p_cid text, p_period text, p_date date)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare result jsonb;
begin
  select coalesce(jsonb_agg(x order by x.slot), '[]') into result
  from (
    select ds.slot_index as slot, ds.id, ds.is_mystery as "isMystery", ds.period,
      st.s as state,
      extract(epoch from ds.window_start) * 1000 as "windowStart",
      extract(epoch from ds.window_end) * 1000 as "windowEnd",
      (ds.is_mystery and ds.window_start is null) as locked,
      case when ds.is_mystery and st.s = 'LOCKED' then 'Mystery Snick' else sc.title end as title,
      case when ds.is_mystery and ds.window_start is null
        then 'Pehle 3 SNICKS poore karo, phir ye khulega.'
        when ds.is_mystery and st.s = 'LOCKED' then 'Window khulte hi pata chalega.'
        else sc.prompt end as prompt,
      case when ds.is_mystery and st.s = 'LOCKED' then null else sc.category end as category,
      sc.difficulty,
      case when ds.is_mystery and st.s = 'LOCKED' then null else sc.verification end as verification,
      case when ds.is_mystery and st.s = 'LOCKED' then null else sc.rarity end as rarity,
      public.snick_xp_for(sc.difficulty, sc.rarity, ds.period) as xp,
      sub.id as "submissionId",
      coalesce(sub.status = 'AWAITING_PARTNER' and sub.user_id <> auth.uid(), false) as "awaitingMe",
      coalesce(sub.status = 'AWAITING_PARTNER' and sub.user_id = auth.uid(), false) as "submittedByMe"
    from public.daily_snicks ds
    join public.snick_catalog sc on sc.id = ds.catalog_id
    cross join lateral (select public.snick_state(ds.state, ds.is_mystery,
                          ds.window_start, ds.window_end) as s) st
    left join lateral (
      select su.id, su.user_id, su.status from public.snick_submissions su
      where su.daily_snick_id = ds.id order by su.created_at desc limit 1) sub on true
    where ds.couple_id = p_cid and ds.period = p_period and ds.local_date = p_date
  ) x;
  return result;
end $$;

create or replace function public.daily_snicks_list()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); v_date date; result jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  perform public.snick_ensure_day();
  perform public.snick_maybe_unlock_mystery();
  select public.couple_local_date(c.tz_offset) into v_date
  from public.couples c where c.id = v_cid;
  result := public.snick_list_for(v_cid, 'DAY', v_date);
  return jsonb_build_object('date', v_date, 'period', 'DAY', 'snicks', result,
    'total', jsonb_array_length(result));
end $$;

-- ------------------------------------------------ weekly / monthly ---------
create or replace function public.period_snicks_ensure(p_period text)
returns date
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); c public.couples;
        v_today date; v_start date; v_end date; n int; base int;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  if p_period not in ('WEEK','MONTH') then raise exception 'bad_period'; end if;
  select * into c from public.couples where id = v_cid;
  v_today := public.couple_local_date(c.tz_offset);
  if p_period = 'WEEK' then
    v_start := v_today - (extract(isodow from v_today)::int - 1);
    v_end := v_start + 7; n := 2; base := 10;
  else
    v_start := date_trunc('month', v_today)::date;
    v_end := (v_start + interval '1 month')::date; n := 1; base := 20;
  end if;

  perform pg_advisory_xact_lock(hashtext('snick_period'), hashtext(v_cid || p_period));
  if exists (select 1 from public.daily_snicks
             where couple_id = v_cid and period = p_period and local_date = v_start) then
    return v_start;
  end if;

  insert into public.daily_snicks
    (couple_id, catalog_id, local_date, slot_index, is_mystery, window_start, window_end, period)
  select v_cid, p.id, v_start, base + p.rn - 1, false,
         public.couple_local_instant(v_start, 0, c.tz_offset),
         public.couple_local_instant(v_end, 0, c.tz_offset), p_period
  from (
    select sc.id, row_number() over () as rn
    from (
      select sc.id from public.snick_catalog sc
      where sc.cadence = p_period
      order by (sc.id in (select ds.catalog_id from public.daily_snicks ds
                          where ds.couple_id = v_cid and ds.period = p_period
                            and ds.local_date > v_start - 90)),
               random()
      limit n
    ) sc
  ) p;

  insert into public.couple_stats (couple_id, snicks_offered) values (v_cid, n)
  on conflict (couple_id) do update set snicks_offered = couple_stats.snicks_offered + n;
  return v_start;
end $$;

create or replace function public.period_snicks_list(p_period text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); v_start date; result jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  v_start := public.period_snicks_ensure(upper(p_period));
  result := public.snick_list_for(v_cid, upper(p_period), v_start);
  return jsonb_build_object('date', v_start, 'period', upper(p_period),
    'snicks', result, 'total', jsonb_array_length(result));
end $$;

-- ------------------------------------------------ detail / confirm / pass --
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
  where couple_id = v_cid and local_date = s.local_date and period = s.period;

  state := public.snick_state(s.state, s.is_mystery, s.window_start, s.window_end);
  hidden := s.is_mystery and state = 'LOCKED';
  notearned := s.is_mystery and s.window_start is null;

  select * into sub from public.snick_submissions
  where daily_snick_id = s.id order by created_at desc limit 1;

  return jsonb_build_object(
    'id', s.id, 'slot', s.slot_index, 'total', v_total, 'state', state,
    'period', s.period,
    'isMystery', s.is_mystery,
    'windowStart', extract(epoch from s.window_start) * 1000,
    'windowEnd', extract(epoch from s.window_end) * 1000,
    'startedAt', extract(epoch from s.started_at) * 1000,
    'startedByMe', s.started_by = auth.uid(),
    'locked', notearned,
    'title', case when hidden then 'Mystery Snick' else s.title end,
    'prompt', case
      when notearned then 'Pehle 3 SNICKS poore karo, phir ye khulega.'
      when hidden then 'Window khulte hi pata chalega.'
      else s.prompt end,
    'category', case when hidden then null else s.category end,
    'verification', case when hidden then null else s.verification end,
    'rarity', case when hidden then null else s.rarity end,
    'xp', public.snick_xp_for(s.difficulty, s.rarity, s.period),
    'submission', case when sub is null then null else jsonb_build_object(
      'id', sub.id, 'user_id', sub.user_id, 'type', sub.type,
      'text', sub.text, 'media_id', sub.media_id, 'status', sub.status,
      'created_at', extract(epoch from sub.created_at) * 1000,
      'isMine', sub.user_id = auth.uid(),
      'canConfirm', sub.user_id <> auth.uid() and sub.status = 'AWAITING_PARTNER'
    ) end
  );
end $$;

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

  select d.local_date, d.period, d.window_end, c.tz_offset into ds
  from public.daily_snicks d join public.couples c on c.id = d.couple_id
  where d.id = sub.daily_snick_id;
  if ds.period = 'DAY' then
    if public.couple_local_date(ds.tz_offset) <> ds.local_date then
      raise exception 'confirm_expired';
    end if;
  elsif now() > ds.window_end + interval '1 day' then
    raise exception 'confirm_expired';
  end if;

  perform public.emit('PARTNER_CONFIRMED', jsonb_build_object(
    'coupleId', sub.couple_id, 'userId', auth.uid(), 'submissionId', p_submission_id));
  perform public.snick_pass(p_submission_id, 'partner', 1.0, auth.uid());
  perform public.notify_push(sub.couple_id, sub.user_id, 'SNICK_CONFIRMED',
    jsonb_build_object('snickId', sub.daily_snick_id));
  return jsonb_build_object('status', 'VERIFIED');
end $$;

-- Same as before, plus: weekly/monthly XP multiplier, streak only for daily.
create or replace function public.snick_pass(
  p_submission_id text, p_method text, p_confidence real, p_actor uuid
) returns void
language plpgsql security definer set search_path = public as $$
declare sub record; srow record; v_xp int;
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
  v_xp := public.snick_xp_for(srow.difficulty, srow.rarity, srow.period);

  perform public.emit('SNICK_VERIFIED', jsonb_build_object(
    'coupleId', sub.couple_id, 'userId', sub.user_id,
    'snickId', sub.daily_snick_id, 'submissionId', p_submission_id,
    'xp', v_xp, 'category', srow.category, 'rarity', srow.rarity,
    'period', srow.period, 'localDate', srow.local_date));

  perform public.snick_award_xp(sub.couple_id, sub.user_id, v_xp, 'snick_verified',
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

  if srow.period = 'DAY' then
    perform public.snick_update_streak(sub.couple_id, srow.local_date);
  end if;

  perform public.notify_push(sub.couple_id,
    (select user_id from public.couple_members
     where couple_id = sub.couple_id and user_id <> sub.user_id limit 1),
    'SNICK_VERIFIED', jsonb_build_object('snickId', sub.daily_snick_id));
end $$;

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
                 and ds.period = 'DAY' and ds.state = 'VERIFIED') order by g)
             from generate_series(0, 6) g));
end $$;

-- Home: what my partner marked done and is waiting for MY confirmation.
create or replace function public.snicks_to_verify() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); tz int; items jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select tz_offset into tz from public.couples where id = v_cid;
  select coalesce(jsonb_agg(jsonb_build_object(
      'snickId', ds.id, 'submissionId', su.id, 'title', sc.title,
      'category', sc.category, 'period', ds.period, 'type', su.type,
      'text', su.text, 'hasPhoto', su.media_id is not null,
      'xp', public.snick_xp_for(sc.difficulty, sc.rarity, ds.period),
      'createdAt', extract(epoch from su.created_at) * 1000)
      order by su.created_at desc), '[]')
  into items
  from public.snick_submissions su
  join public.daily_snicks ds on ds.id = su.daily_snick_id
  join public.snick_catalog sc on sc.id = ds.catalog_id
  where su.couple_id = v_cid and su.status = 'AWAITING_PARTNER'
    and su.user_id <> auth.uid()
    and ((ds.period = 'DAY' and ds.local_date = public.couple_local_date(tz))
      or (ds.period <> 'DAY' and now() <= ds.window_end + interval '1 day'));
  return jsonb_build_object('items', items);
end $$;

-- ------------------------------------------------ couple avatar + city -----
create or replace function public.avatar_public(p_avatar text) returns text
language sql immutable as $$
  select case when p_avatar like 'preset:%' then p_avatar else null end
$$;

drop function if exists public.couple_update(text, text);
create or replace function public.couple_update(
  p_nickname text default null, p_league_visibility text default null,
  p_avatar text default null, p_city text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        nn text := nullif(trim(p_nickname), '');
        cc text := trim(p_city);
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  if nn is not null and (length(nn) < 2 or length(nn) > 24) then
    raise exception 'nickname_length';
  end if;
  if p_avatar is not null then
    if p_avatar ~ '^preset:[1-6]$' then null;
    elsif p_avatar ~ '^media:' then
      if not exists (select 1 from public.media
                     where id = substr(p_avatar, 7) and couple_id = v_cid) then
        raise exception 'invalid_media';
      end if;
    else raise exception 'invalid_avatar';
    end if;
  end if;
  if cc is not null and cc <> '' and (length(cc) < 2 or length(cc) > 40) then
    raise exception 'city_length';
  end if;
  update public.couples
  set nickname = coalesce(nn, nickname),
      league_visibility = coalesce(p_league_visibility, league_visibility),
      avatar = coalesce(p_avatar, avatar),
      city = case when cc is null then city when cc = '' then null else initcap(cc) end
  where id = v_cid;
  return public.couple_status();
end $$;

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
                     'leagueVisibility', c.league_visibility,
                     'avatar', c.avatar, 'city', c.city) end
  );
end $$;

create or replace function public.couple_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c public.couples; members jsonb; invite record;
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
    'state', c.state, 'coupleId', c.id, 'nickname', c.nickname,
    'leagueVisibility', c.league_visibility,
    'avatar', c.avatar, 'city', c.city,
    'members', members,
    'partner', (select jsonb_build_object('id', u.id, 'name', coalesce(u.username, u.name))
                from public.couple_members m
                join public.users u on u.id = m.user_id
                where m.couple_id = c.id and m.user_id <> auth.uid() limit 1),
    'inviteCode', case when invite is null then null else invite.code end
  );
end $$;

-- ------------------------------------------------ leagues: global | local --
drop function if exists public.league_list(text);
create or replace function public.league_list(
  p_window text default 'weekly', p_scope text default 'global'
) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); my_city text; rows jsonb; me jsonb;
        tz int; v_today date; v_wstart timestamptz; v_mstart timestamptz;
begin
  select city, tz_offset into my_city, tz from public.couples where id = v_cid;
  tz := coalesce(tz, 330);
  v_today := public.couple_local_date(tz);
  -- leagues run on calendar weeks (Mon 00:00) and months (1st, 00:00), local time
  v_wstart := public.couple_local_instant(v_today - (extract(isodow from v_today)::int - 1), 0, tz);
  v_mstart := public.couple_local_instant(date_trunc('month', v_today)::date, 0, tz);
  if p_scope = 'local' and my_city is null then
    return jsonb_build_object('window', p_window, 'scope', p_scope,
      'needCity', true, 'entries', '[]'::jsonb, 'me', null);
  end if;

  with scored as (
    select c.id, c.nickname, c.league_visibility, c.avatar, c.city,
      case p_window
        when 'weekly' then
          coalesce((select sum(x.amount) from public.xp_transactions x
                    where x.couple_id = c.id and x.created_at >= v_wstart), 0)
        when 'monthly' then
          coalesce((select sum(x.amount) from public.xp_transactions x
                    where x.couple_id = c.id and x.created_at >= v_mstart), 0)
        else coalesce(s.total_xp, 0) end::int as xp,
      coalesce(s.current_streak, 0) as streak,
      coalesce(s.snicks_completed, 0) as completed
    from public.couples c
    left join public.couple_stats s on s.couple_id = c.id
    where c.state = 'ACTIVE'
      and (c.league_visibility = 'public' or c.id = v_cid)
      and (p_scope <> 'local' or lower(c.city) = lower(my_city))
  ),
  ranked as (
    select *, row_number() over (order by xp desc, completed desc, id) as rank
    from scored where xp > 0 or id = v_cid
  )
  select
    (select coalesce(jsonb_agg(jsonb_build_object(
        'rank', rank, 'name', coalesce(nickname, 'Couple #' || right(id, 4)),
        'xp', xp, 'streak', streak, 'isMe', id = v_cid, 'city', city,
        'avatar', case when id = v_cid then avatar else public.avatar_public(avatar) end)
        order by rank), '[]')
     from ranked where rank <= 50),
    (select jsonb_build_object('rank', rank, 'xp', xp,
        'name', coalesce(nickname, 'Your couple'),
        'visibility', league_visibility, 'avatar', avatar, 'city', city)
     from ranked where id = v_cid)
  into rows, me;
  return jsonb_build_object('window', p_window, 'scope', p_scope,
    'city', my_city, 'entries', rows, 'me', me);
end $$;

-- ------------------------------------------------ community ---------------
create or replace function public.post_decorate(p public.community_posts)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare reactions jsonb; mine text; c public.couples;
begin
  select coalesce(jsonb_agg(jsonb_build_object('emoji', r.emoji, 'n', r.n)), '[]')
  into reactions
  from (select emoji, count(*) as n from public.post_reactions
        where post_id = p.id group by emoji) r;
  select emoji into mine from public.post_reactions
  where post_id = p.id and user_id = auth.uid();
  select * into c from public.couples where id = p.couple_id;
  return jsonb_build_object(
    'id', p.id, 'body', p.body, 'media_id', p.media_id,
    'visibility', p.visibility, 'status', p.status,
    'created_at', extract(epoch from p.created_at) * 1000,
    'author_id', p.author_id, 'couple_id', p.couple_id,
    'isMine', p.couple_id = public.my_couple_id(),
    'coupleName', coalesce(c.nickname, 'A SnickyLink couple'),
    'avatar', case when p.couple_id = public.my_couple_id() then c.avatar
                   else public.avatar_public(c.avatar) end,
    'reactions', reactions, 'myReaction', mine);
end $$;

-- caption optional when a photo is attached
create or replace function public.community_post_create(
  p_body text, p_visibility text, p_media_id text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        pid text; flagged int := 0; created public.community_posts;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  if coalesce(length(trim(p_body)), 0) = 0 and p_media_id is null then
    raise exception 'body_required';
  end if;
  if p_visibility not in ('PRIVATE_COUPLE','COMMUNITY') then
    raise exception 'bad_visibility';
  end if;
  if p_media_id is not null and
     not exists (select 1 from public.media where id = p_media_id and couple_id = v_cid) then
    raise exception 'media_not_yours';
  end if;

  select count(*) into flagged
  from unnest(array['fuck','bitch','chutiy','madarch','bhosd']) w
  where coalesce(p_body, '') ilike '%' || w || '%';

  pid := public.gen_id('pst_');
  insert into public.community_posts
    (id, couple_id, author_id, body, media_id, visibility)
  values (pid, v_cid, auth.uid(), coalesce(trim(p_body), ''), p_media_id, p_visibility);
  perform public.emit('COMMUNITY_POSTED', jsonb_build_object(
    'coupleId', v_cid, 'userId', auth.uid(), 'postId', pid,
    'visibility', p_visibility));

  if flagged > 0 and p_visibility = 'COMMUNITY' then
    insert into public.reports (reporter_id, target_type, target_id, reason)
    values (auth.uid(), 'post', pid, 'auto_filter');
  end if;

  select * into created from public.community_posts where id = pid;
  return public.post_decorate(created);
end $$;

-- Photos on public, visible posts may be read by any signed-in couple.
create or replace function public.media_is_public(p_path text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.media m
    join public.community_posts p on p.media_id = m.id
    where m.path = p_path and p.visibility = 'COMMUNITY' and p.status = 'VISIBLE')
$$;

create or replace function public.media_resolve(p_media_id text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m record;
begin
  select * into m from public.media where id = p_media_id;
  if m is null or not (public.is_couple_member(m.couple_id)
                       or public.media_is_public(m.path)) then
    raise exception 'not_found';
  end if;
  return jsonb_build_object('id', m.id, 'path', m.path, 'mime', m.mime);
end $$;

drop policy if exists "media read public posts" on storage.objects;
create policy "media read public posts" on storage.objects for select to authenticated
using (bucket_id = 'media' and public.media_is_public(name));

-- ------------------------------------------------ privileges --------------
revoke execute on function
  public.snick_list_for(text, text, date),
  public.period_snicks_ensure(text),
  public.snick_pick_for_day(text),
  public.snick_ensure_day()
from public, anon, authenticated;

revoke execute on function
  public.period_snicks_list(text), public.snicks_to_verify(),
  public.couple_update(text, text, text, text), public.league_list(text, text),
  public.media_is_public(text), public.snick_xp_for(int, text, text),
  public.avatar_public(text)
from public, anon;
grant execute on function
  public.period_snicks_list(text), public.snicks_to_verify(),
  public.couple_update(text, text, text, text), public.league_list(text, text),
  public.media_is_public(text), public.snick_xp_for(int, text, text),
  public.avatar_public(text)
to authenticated;

notify pgrst, 'reload schema';

commit;
