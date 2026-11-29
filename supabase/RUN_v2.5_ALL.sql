-- SnickyLink v2.5: run this WHOLE file once in Supabase -> SQL Editor.
-- It is mig14 (v2.4 redesign, never run on the live DB yet) followed by
-- mig15 (v2.5 SNICKS library + engines). Safe to re-run.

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


-- ============================================================================
-- Migration 15 (app v2.5): SNICKS library v2 + engines
--   * Imports SNICKS_UPDATED_V.2.xlsx (495 SNICKS: daily / weekly / monthly /
--     challenge + life-stage packs). Old catalog rows are kept (history) but
--     switched off for new days.
--   * Day = 3 timed SNICKS + 4th Mystery bonus (unlocks after the 3 are done).
--     Mystery: ~35% a Challenge, else a daily one; ~12% become LEGENDARY (x5 XP).
--   * Personalization Engine = "Adaptive Pillar-Weighted Task Algorithm":
--     EMA pillar score per couple (alpha 0.18), weight = 15 + deficit^1.3,
--     max 2 of 3 daily slots per pillar, max 1 question-style SNICK per day
--     with a 4-day gap, no repeats until the pool runs out.
--   * Weekly alternates 3 / 2 SNICKS, Monthly = 1 (in-person).
--   * XP from the sheet (base XP) + streak bonus (+1/day cap 15, +5/week cap 25,
--     +10/month cap 30) + surprise bonus (1 in 6 for "variable reward" SNICKS,
--     1 in 8 otherwise). Window-open teaser for SNICKS that haven't opened yet.
--   * Milestone Diamonds 25/50/100/250/500/1000, level-up detection, endless
--     sub-tiers after Celestial Resonance, pillar progress, life stage,
--     terms acceptance (versioned), analytics track().
-- Needs mig14 first. RUN_v2.5_ALL.sql = mig14 + this file in one go.
-- Safe to re-run.
-- ============================================================================
begin;

do $$ begin
  if to_regprocedure('public.snick_xp_for(integer,text,text)') is null then
    raise exception 'mig14 is missing: run supabase/RUN_v2.5_ALL.sql (it contains mig14 + mig15)';
  end if;
end $$;

-- ------------------------------------------------------------ schema -------
alter table public.snick_catalog add column if not exists code text;
alter table public.snick_catalog add column if not exists pillar text;
alter table public.snick_catalog add column if not exists effort text;
alter table public.snick_catalog add column if not exists life_stage text not null default 'ALL';
alter table public.snick_catalog add column if not exists cue text;
alter table public.snick_catalog add column if not exists hook text;
alter table public.snick_catalog add column if not exists identity text;
alter table public.snick_catalog add column if not exists base_xp integer;
alter table public.snick_catalog add column if not exists variable_reward boolean not null default false;
alter table public.snick_catalog add column if not exists is_question boolean not null default false;
alter table public.snick_catalog add column if not exists active boolean not null default true;
create unique index if not exists snick_catalog_code_uq on public.snick_catalog (code);

alter table public.snick_catalog drop constraint if exists snick_catalog_cadence_chk;
alter table public.snick_catalog add constraint snick_catalog_cadence_chk
  check (cadence in ('DAY','WEEK','MONTH','CHALLENGE'));

alter table public.daily_snicks add column if not exists xp integer;
alter table public.daily_snicks add column if not exists legendary boolean not null default false;
alter table public.daily_snicks add column if not exists scored boolean not null default false;

alter table public.couples add column if not exists life_stages text[] not null default '{}';

create table if not exists public.couple_pillar_scores (
  couple_id text not null references public.couples(id) on delete cascade,
  cadence text not null,
  pillar text not null,
  score real not null default 50,
  updated_at timestamptz not null default now(),
  primary key (couple_id, cadence, pillar)
);
alter table public.couple_pillar_scores enable row level security;

-- old category names -> pillar (for catalog rows from before v2.5)
create or replace function public.pillar_of(p_pillar text, p_category text)
returns text language sql immutable as $$
  select coalesce(nullif(lower(p_pillar), ''), case lower(coalesce(p_category, ''))
    when 'communication' then 'communication'
    when 'understanding' then 'communication'
    when 'teamwork' then 'efforts'
    when 'challenge' then 'trust'
    else 'emotional' end)
$$;

-- ------------------------------------------------------- SNICKS library ----
create temp table tmp_lib (
  code text, cadence text, category text, pillar text, life_stage text,
  effort text, difficulty int, title text, prompt text, cue text, hook text,
  base_xp int, variable_reward boolean, identity text, is_question boolean
) on commit drop;

insert into tmp_lib values
('D001', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, '3-Word Vibe Check', 'Text or voice-note your partner your mood in exactly 3 words.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D002', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Voice Note Roast (Nice)', 'Send a 15-sec voice note playfully roasting your partner — kind, not mean.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D003', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Screenshot This Feeling', 'Screenshot whatever you''re doing right now and send it with a one-line caption.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D004', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Song Stuck In My Head', 'Share the song stuck in your head today and why.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D005', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Text Like It''s 2010', 'Send one cheesy, old-school text — no emojis allowed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D006', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Micro Confession', 'Share one small thing you''ve been too lazy or shy to say out loud.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', false),
('D007', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Today''s Main Character Moment', 'Share the moment today you felt like the main character.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D008', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, '60-Second Vent', 'Send a voice note venting about one small annoying thing — partner just listens, no fixing allowed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D009', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Tiny W Shoutout', 'Celebrate one small win your partner had today, however tiny.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D010', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Reason You''re My Person', 'Send one line on why they''re your person, specific to today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D011', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Screenshot Compliment', 'Screenshot a nice text they sent earlier and react to it.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D012', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Gratitude Story', 'Post one grateful thought as an in-app ''story'' for your partner to see.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, true, 'I actively notice and appreciate my partner', false),
('D013', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Compliment Chain', 'Give one compliment, partner replies with one back.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D014', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Say It Out Loud', 'Say one appreciation out loud on a call instead of texting it.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D015', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'This or That Speedrun', '5 rapid-fire this-or-that questions, answered in under 60 seconds.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D016', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Caption This', 'Send a random photo and have your partner caption it funny.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D017', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Impersonate Me', 'Send a 10-sec voice note impersonating your partner.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D018', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Random Trivia Drop', 'Share one random fact you learned today, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, true, 'I bring lightness and humor into the relationship', false),
('D019', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Emoji Story', 'Tell your whole day using only emojis — partner has to decode it.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D020', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Guess My Order', 'Guess what your partner would order right now at their go-to spot.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D021', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Movie Dialogue Drop', 'Send a voice note performing a random movie/show dialogue.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D022', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Sync Stretch', 'Both do a 2-minute stretch at the same time, even over a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D023', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Hydration Check', 'Remind each other to drink water and confirm once it''s done.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D024', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Sunlight Snap', 'Step outside for 60 seconds and send one line about how it felt.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, true, 'I take care of myself and my partner together', false),
('D025', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Breathwork Break', 'Do a 1-minute synced breathing exercise together over a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D026', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Posture Check', 'Remind each other to fix posture once today, no judgment.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D027', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Snack Rating', 'Eat a snack mindfully and rate it out loud to your partner.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D028', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Phone-Free 15', 'Mute notifications for 15 minutes while talking, report how it felt after.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('D029', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'No-Scroll Meal', 'Eat one meal without scrolling, tell your partner what you noticed.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('D030', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Silent Call', 'Stay on a 3-minute call with no talking — just presence.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, true, 'I''m intentional with my attention, not just reactive', false),
('D031', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Screen Time Reveal', 'Share your screen time number for today, no judgment, just honesty.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('D032', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'One-Line Shayari', 'Write one line of shayari or poetry about your day.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D033', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Doodle Drop', 'Quickly doodle something near you and send a photo.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D034', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Playlist Add', 'Add one song to a shared playlist and explain why in one line.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D035', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Color of the Day', 'Pick a color that matches your mood and explain it in one line.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D036', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Two-Line Story', 'Write two lines continuing a story your partner started yesterday.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, true, 'I express myself authentically with my partner', false),
('D037', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Fear Ka Naam', 'Share one small, non-heavy fear and how your partner can help.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('D038', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Ask Before Assume', 'Ask one clarifying question about something you assumed today instead of guessing.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('D039', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Two Truths One Lie', 'Play a quick round — partner guesses the lie.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('D040', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'What I Almost Said', 'Share one thing you almost said today but didn''t.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('D041', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Text In Their Language', 'Send a message using the slang or mix your partner loves most.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D042', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'One Curious Question', 'Ask one genuinely curious question you''ve never asked before.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', false),
('D043', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Reply Fast Challenge', 'Reply to their next message within 5 minutes, no matter what.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D044', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Voice Over Text', 'Send at least one voice note instead of texting today.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D045', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'One Slang Word Lesson', 'Teach your partner one new slang word and what it means.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D046', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Two-Line Day Summary', 'Summarize your entire day in exactly two lines.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D047', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Ask About Their Playlist', 'Ask what they''re currently listening to and why.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('D048', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Silly Nickname Day', 'Call each other by a made-up silly nickname all day.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', false),
('D049', 'DAY', 'Communication', 'communication', 'ALL', 'Low (under 2 min)', 1, 'Share a Reaction Meme', 'Send a meme that reacts to something that happened today.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('D050', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Silent Thank You', 'Do something nice without telling them — let them notice on their own.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D051', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Rewind Compliment', 'Compliment something they did a week ago that you still think about.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D052', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Appreciate The Boring Stuff', 'Thank them for something mundane, like remembering small things.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D053', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Gratitude GIF', 'Send a GIF that captures how thankful you feel today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D054', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Three Words Only', 'Describe why you appreciate them in exactly 3 words.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, true, 'I actively notice and appreciate my partner', false),
('D055', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Voice Thank You', 'Say thank you out loud in a voice note, for something specific.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D056', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Appreciate a Flaw', 'Share one ''flaw'' of theirs that you secretly love.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D057', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Fresh Gratitude Only', 'Share one thing you''re grateful for that''s different from every day before.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D058', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Notice Something New', 'Point out one thing about your partner you never noticed before.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('D059', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Rank These 5', 'Rank 5 random things (foods, shows, anything) and compare rankings.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D060', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Accent Challenge', 'Say one sentence in a funny accent and send it as a voice note.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, true, 'I bring lightness and humor into the relationship', false),
('D061', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Guess My Snack', 'Describe a snack without naming it — partner has to guess.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D062', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Two Truths, Weird Lie', 'Play Two Truths and a Lie, but make the lie deliberately absurd.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D063', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Caption War', 'Both caption the same photo, then vote on who was funnier.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D064', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Impression Battle', 'Do an impression of a celebrity or character, partner guesses who.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D065', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Random Object Story', 'Make up a silly backstory for a random object near you.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D066', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Would You Rather', 'Ask one weird ''would you rather'' question.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, true, 'I bring lightness and humor into the relationship', false),
('D067', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Low (under 2 min)', 1, 'Speed Draw', 'Draw something in 30 seconds — partner has to guess what it is.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('D068', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Desk Stretch Sync', 'Both stretch at your desks at the same time and confirm after.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D069', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Sunlight Selfie', 'Take a quick selfie in natural sunlight and send it.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D070', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Water Bottle Cheers', '''Cheers'' with your water bottles over a video call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D071', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Posture Reset', 'Both fix your posture right now and send a thumbs up.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D072', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, '5 Deep Breaths', 'Take 5 deep breaths together on a quick call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, true, 'I take care of myself and my partner together', false),
('D073', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Walk & Talk 5 Min', 'Take a 5-minute walk while on a call together.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D074', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Snack Check-In', 'Check whether your partner has eaten something today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D075', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Sleep Goal Share', 'Share your target bedtime for tonight.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D076', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Eye Rest Reminder', 'Remind each other to look away from screens for 20 seconds.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('D077', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'One App Pause', 'Pause one specific app for an hour and report back how it felt.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('D078', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Grayscale Hour', 'Switch your phone to grayscale mode for one hour.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, true, 'I''m intentional with my attention, not just reactive', false),
('D079', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Notification Silence', 'Turn off notifications for 30 minutes during a shared activity.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('D080', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Real Talk Only', 'Have one conversation today with zero emojis or memes, just words.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('D081', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'No-Phone Meal', 'Eat one meal completely phone-free, start to finish.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('D082', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Digital Sunset', 'Put phones away 30 minutes before bed and share how it felt.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('D083', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'One Tab Closed', 'Close one distracting tab or app you''ve had open too long.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('D084', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Airplane Mode Minute', 'Put your phone on airplane mode for 60 seconds together on a call.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, true, 'I''m intentional with my attention, not just reactive', false),
('D085', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Do Not Disturb Test', 'Turn on Do Not Disturb for a set window and see how it feels.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('D086', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Two-Word Title', 'Give today a two-word movie title.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D087', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Draw Their Mood', 'Draw a quick shape or symbol for your partner''s mood today.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D088', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'One Rhyme', 'Send one rhyming couplet about your day.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D089', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Playlist Cover Art', 'Pick or design a cover image for today''s shared playlist.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D090', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Alt Caption', 'Write an alternate caption for a photo you already posted somewhere.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, true, 'I express myself authentically with my partner', false),
('D091', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Font Feelings', 'Pick a font style that matches your mood and describe why.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D092', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'One Word Poem', 'Send just one word that captures your whole day.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D093', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Mini Comic Strip', 'Sketch a 3-panel mini comic about something that happened today.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D094', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Low (under 2 min)', 1, 'Color Palette Day', 'Pick 3 colors that represent your day and explain them.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('D095', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Unfiltered Thought', 'Share one unfiltered thought you had today, no editing.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('D096', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'What I Needed Today', 'Share what you needed today, even if you didn''t get it.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, true, 'I show up honestly, even in small ways', false),
('D097', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Small Insecurity', 'Share one small insecurity — partner responds with reassurance only.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('D098', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Say Sorry Practice', 'Apologize for one small thing, even if it feels minor.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('D099', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Ask For Help', 'Ask your partner for help with one small thing today.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('D100', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'What I Learned About You', 'Share one new thing you learned about your partner recently.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('D101', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Honest Rating', 'Rate how you''re really doing today, 1-10, no sugarcoating.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('D102', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Comfort Request', 'Tell your partner exactly what kind of comfort you need right now.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, true, 'I show up honestly, even in small ways', false),
('D103', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (under 2 min)', 1, 'Slow Down Moment', 'Share one moment today you wish had lasted longer.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('W001', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk Sunday', 'Ask each other 3 questions you''ve never asked before, no small talk allowed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('W002', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Voice Memo Letter', 'Record a 2-minute voice memo about how the week felt, send before Sunday night.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('W003', 'WEEK', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Medium (10-20 min)', 2, '10-Line Gratitude Dump', 'Write 10 quick lines starting with ''I appreciate you for...''', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 20, false, 'I actively notice and appreciate my partner', false),
('W004', 'WEEK', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Handwritten Note', 'Write and send/leave a real handwritten note, no typing allowed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 20, false, 'I actively notice and appreciate my partner', false),
('W005', 'WEEK', 'Playful & Fun', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Watch Party Mode', 'Pick a show/movie and watch it together on a streaming watch-party feature.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 20, true, 'I bring lightness and humor into the relationship', false),
('W006', 'WEEK', 'Playful & Fun', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Theme Day', 'Pick a shared theme (retro/anime/desi core) and dress or vibe accordingly for a call or date.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 20, false, 'I bring lightness and humor into the relationship', false),
('W007', 'WEEK', 'Playful & Fun', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Cold Coffee Quest', 'Try 3 different cold coffee/shake spots over the week, vote on a winner.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 20, false, 'I bring lightness and humor into the relationship', false),
('W008', 'WEEK', 'Wellness Together', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Workout Sync', 'Do a 20-minute workout at the same time, even if apart, and debrief after.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 20, false, 'I take care of myself and my partner together', false),
('W009', 'WEEK', 'Wellness Together', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Digital Detox Hour', 'Plan and complete one full hour with phones away, together.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 20, false, 'I take care of myself and my partner together', false),
('W010', 'WEEK', 'Digital Mindfulness', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Social-Media-Free Evening', 'Spend one evening completely off social media, share what you did instead.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 20, true, 'I''m intentional with my attention, not just reactive', false),
('W011', 'WEEK', 'Creative Expression', 'efforts', 'ALL', 'Medium (10-20 min)', 2, '5-Song Playlist Build', 'Each add 5 songs to a joint playlist that captures your week.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 20, false, 'I express myself authentically with my partner', false),
('W012', 'WEEK', 'Creative Expression', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Photo Dump Review', 'Go through your camera rolls together and pick each other''s top 3 photos.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 20, false, 'I express myself authentically with my partner', false),
('W013', 'WEEK', 'Trust & Vulnerability', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'One Thing I Want to Improve', 'Share one personal thing you''re working on, partner just listens and supports.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 20, false, 'I show up honestly, even in small ways', false),
('W014', 'WEEK', 'Trust & Vulnerability', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Park Bench Deep Talk', 'Ask each other 5 deep questions during a walk or call, no phones.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 20, false, 'I show up honestly, even in small ways', false),
('W015', 'WEEK', 'Trust & Vulnerability', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Micro-Budget Date', 'Plan and go on a date within a small fixed budget, together.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 20, true, 'I show up honestly, even in small ways', false),
('WG001', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk: How you both handled stress this week', 'Set aside 15 minutes this week to talk about how you both handled stress this week, no distractions.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG002', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Check-In: How you both handled stress this week', 'Have a proper check-in conversation about how you both handled stress this week sometime this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG003', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk: A future plan you''re both circling', 'Set aside 15 minutes this week to talk about a future plan you''re both circling, no distractions.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG004', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Check-In: A future plan you''re both circling', 'Have a proper check-in conversation about a future plan you''re both circling sometime this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG005', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk: Something you want more of in the relationship', 'Set aside 15 minutes this week to talk about something you want more of in the relationship, no distractions.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG006', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Check-In: Something you want more of in the relationship', 'Have a proper check-in conversation about something you want more of in the relationship sometime this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, true, 'I''m someone who stays connected without needing a reason', false),
('WG007', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk: How communication felt this week', 'Set aside 15 minutes this week to talk about how communication felt this week, no distractions.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG008', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Check-In: How communication felt this week', 'Have a proper check-in conversation about how communication felt this week sometime this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG009', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk: A shared value worth revisiting', 'Set aside 15 minutes this week to talk about a shared value worth revisiting, no distractions.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG010', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Check-In: A shared value worth revisiting', 'Have a proper check-in conversation about a shared value worth revisiting sometime this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG011', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk: Something unresolved from earlier', 'Set aside 15 minutes this week to talk about something unresolved from earlier, no distractions.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG012', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Check-In: Something unresolved from earlier', 'Have a proper check-in conversation about something unresolved from earlier sometime this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, true, 'I''m someone who stays connected without needing a reason', false),
('WG013', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk: Plans for the coming month', 'Set aside 15 minutes this week to talk about plans for the coming month, no distractions.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG014', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Check-In: Plans for the coming month', 'Have a proper check-in conversation about plans for the coming month sometime this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG015', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk: How you''re both doing individually beyond the relationship', 'Set aside 15 minutes this week to talk about how you''re both doing individually beyond the relationship, no distractions.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG016', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Check-In: How you''re both doing individually beyond the relationship', 'Have a proper check-in conversation about how you''re both doing individually beyond the relationship sometime this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG017', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk: A recurring pattern you''ve noticed', 'Set aside 15 minutes this week to talk about a recurring pattern you''ve noticed, no distractions.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG018', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Check-In: A recurring pattern you''ve noticed', 'Have a proper check-in conversation about a recurring pattern you''ve noticed sometime this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, true, 'I''m someone who stays connected without needing a reason', false),
('WG019', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Deep Talk: Expectations for the week ahead', 'Set aside 15 minutes this week to talk about expectations for the week ahead, no distractions.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG020', 'WEEK', 'Communication', 'communication', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Check-In: Expectations for the week ahead', 'Have a proper check-in conversation about expectations for the week ahead sometime this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 20, false, 'I''m someone who stays connected without needing a reason', false),
('WG021', 'WEEK', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Gratitude Dump: This whole week', 'Write 5 quick lines starting with ''I appreciate you for this whole week''.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 20, false, 'I actively notice and appreciate my partner', false),
('WG022', 'WEEK', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Gratitude Dump: Effort during a hard moment', 'Write 5 quick lines starting with ''I appreciate you for effort during a hard moment''.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 20, false, 'I actively notice and appreciate my partner', false),
('WG023', 'WEEK', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Gratitude Dump: The small everyday things', 'Write 5 quick lines starting with ''I appreciate you for the small everyday things''.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 20, false, 'I actively notice and appreciate my partner', false),
('WG024', 'WEEK', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Gratitude Dump: How they supported you this week', 'Write 5 quick lines starting with ''I appreciate you for how they supported you this week''.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 20, true, 'I actively notice and appreciate my partner', false),
('WG025', 'WEEK', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Gratitude Dump: Growth you noticed in them', 'Write 5 quick lines starting with ''I appreciate you for growth you noticed in them''.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 20, false, 'I actively notice and appreciate my partner', false),
('WG026', 'WEEK', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Gratitude Dump: A way they showed up unexpectedly', 'Write 5 quick lines starting with ''I appreciate you for a way they showed up unexpectedly''.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 20, false, 'I actively notice and appreciate my partner', false),
('WG027', 'WEEK', 'Playful & Fun', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Set Aside An Evening: Watching a new show together', 'Block out one evening this week for watching a new show together, just the two of you.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 20, false, 'I bring lightness and humor into the relationship', false),
('WG028', 'WEEK', 'Playful & Fun', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Set Aside An Evening: Playing a board or video game', 'Block out one evening this week for playing a board or video game, just the two of you.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 20, false, 'I bring lightness and humor into the relationship', false),
('WG029', 'WEEK', 'Playful & Fun', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Set Aside An Evening: Trying a new recipe', 'Block out one evening this week for trying a new recipe, just the two of you.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 20, false, 'I bring lightness and humor into the relationship', false),
('WG030', 'WEEK', 'Playful & Fun', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Set Aside An Evening: A themed dress-up night at home', 'Block out one evening this week for a themed dress-up night at home, just the two of you.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 20, true, 'I bring lightness and humor into the relationship', false),
('WG031', 'WEEK', 'Playful & Fun', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Set Aside An Evening: A local outing you haven''t done before', 'Block out one evening this week for a local outing you haven''t done before, just the two of you.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 20, false, 'I bring lightness and humor into the relationship', false),
('WG032', 'WEEK', 'Playful & Fun', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Set Aside An Evening: A cheap thrifted-outfit night', 'Block out one evening this week for a cheap thrifted-outfit night, just the two of you.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 20, false, 'I bring lightness and humor into the relationship', false),
('WG033', 'WEEK', 'Playful & Fun', 'emotional', 'ALL', 'Medium (10-20 min)', 2, 'Set Aside An Evening: A karaoke or lip-sync session', 'Block out one evening this week for a karaoke or lip-sync session, just the two of you.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 20, false, 'I bring lightness and humor into the relationship', false),
('WG034', 'WEEK', 'Wellness Together', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Wellness: A 20-minute workout', 'Do a 20-minute workout together at least once this week, even briefly.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 20, false, 'I take care of myself and my partner together', false),
('WG035', 'WEEK', 'Wellness Together', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Wellness: A full digital detox hour', 'Do a full digital detox hour together at least once this week, even briefly.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 20, false, 'I take care of myself and my partner together', false),
('WG036', 'WEEK', 'Wellness Together', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Wellness: A nature or park walk', 'Do a nature or park walk together at least once this week, even briefly.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 20, true, 'I take care of myself and my partner together', false),
('WG037', 'WEEK', 'Wellness Together', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Wellness: Cooking a proper home meal together', 'Do cooking a proper home meal together together at least once this week, even briefly.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 20, false, 'I take care of myself and my partner together', false),
('WG038', 'WEEK', 'Wellness Together', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Wellness: An early, no-phone bedtime', 'Do an early, no-phone bedtime together at least once this week, even briefly.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 20, false, 'I take care of myself and my partner together', false),
('WG039', 'WEEK', 'Wellness Together', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Wellness: A stretch-and-talk session', 'Do a stretch-and-talk session together at least once this week, even briefly.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 20, false, 'I take care of myself and my partner together', false),
('WG040', 'WEEK', 'Digital Mindfulness', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Unplugged Evening: Cooking dinner together', 'Spend one evening this week on cooking dinner together with phones away completely.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 20, false, 'I''m intentional with my attention, not just reactive', false),
('WG041', 'WEEK', 'Digital Mindfulness', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Unplugged Evening: A board game night', 'Spend one evening this week on a board game night with phones away completely.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 20, false, 'I''m intentional with my attention, not just reactive', false),
('WG042', 'WEEK', 'Digital Mindfulness', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Unplugged Evening: One long uninterrupted conversation', 'Spend one evening this week on one long uninterrupted conversation with phones away completely.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 20, true, 'I''m intentional with my attention, not just reactive', false),
('WG043', 'WEEK', 'Digital Mindfulness', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Unplugged Evening: A balcony or rooftop sit watching the sky', 'Spend one evening this week on a balcony or rooftop sit watching the sky with phones away completely.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 20, false, 'I''m intentional with my attention, not just reactive', false),
('WG044', 'WEEK', 'Digital Mindfulness', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Unplugged Evening: Journaling side by side', 'Spend one evening this week on journaling side by side with phones away completely.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 20, false, 'I''m intentional with my attention, not just reactive', false),
('WG045', 'WEEK', 'Creative Expression', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Project: A shared playlist you build together', 'Spend 20 minutes this week working on a shared playlist you build together together.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 20, false, 'I express myself authentically with my partner', false),
('WG046', 'WEEK', 'Creative Expression', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Project: A joint photo album from the week', 'Spend 20 minutes this week working on a joint photo album from the week together.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 20, false, 'I express myself authentically with my partner', false),
('WG047', 'WEEK', 'Creative Expression', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Project: A scrapbook or memory page', 'Spend 20 minutes this week working on a scrapbook or memory page together.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 20, false, 'I express myself authentically with my partner', false),
('WG048', 'WEEK', 'Creative Expression', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Project: A small DIY project', 'Spend 20 minutes this week working on a small DIY project together.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 20, true, 'I express myself authentically with my partner', false),
('WG049', 'WEEK', 'Creative Expression', 'efforts', 'ALL', 'Medium (10-20 min)', 2, 'Weekly Project: A couple''s vision board', 'Spend 20 minutes this week working on a couple''s vision board together.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 20, false, 'I express myself authentically with my partner', false),
('WG050', 'WEEK', 'Trust & Vulnerability', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Real Talk: Something you''re proud of individually this week', 'Have one honest, low-pressure conversation this week about something you''re proud of individually this week.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 20, false, 'I show up honestly, even in small ways', false),
('WG051', 'WEEK', 'Trust & Vulnerability', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Real Talk: A fear about the relationship you haven''t voiced', 'Have one honest, low-pressure conversation this week about a fear about the relationship you haven''t voiced.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 20, false, 'I show up honestly, even in small ways', false),
('WG052', 'WEEK', 'Trust & Vulnerability', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Real Talk: A boundary you want to set going forward', 'Have one honest, low-pressure conversation this week about a boundary you want to set going forward.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 20, false, 'I show up honestly, even in small ways', false),
('WG053', 'WEEK', 'Trust & Vulnerability', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Real Talk: A personal goal you want their support with', 'Have one honest, low-pressure conversation this week about a personal goal you want their support with.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 20, false, 'I show up honestly, even in small ways', false),
('WG054', 'WEEK', 'Trust & Vulnerability', 'trust', 'ALL', 'Medium (10-20 min)', 2, 'Real Talk: Something that''s been quietly bothering you', 'Have one honest, low-pressure conversation this week about something that''s been quietly bothering you.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 20, true, 'I show up honestly, even in small ways', false),
('M001', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Medium-High (30-60 min)', 3, 'Couples Reflection Night', 'Reflect on the month''s wins together and set one shared goal for next month.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('M002', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'Medium-High (30-60 min)', 3, 'Games Night Tournament', 'Play a small tournament of any 2-3 games, loser does a fun dare.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('M003', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'Medium-High (30-60 min)', 3, 'No-Phone 6 Hours', 'Spend 6 phone-free hours together doing anything at all.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('M004', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'Medium-High (30-60 min)', 3, 'Couples DIY Project', 'Make something small together — candle, bath bomb, craft, anything hands-on.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, true, 'I express myself authentically with my partner', false),
('M005', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'Medium-High (30-60 min)', 3, 'What Does a Good Relationship Mean?', 'Each share your own definition of a healthy relationship and compare notes.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', true),
('M006', 'MONTH', 'Communication', 'communication', 'ALL', 'Medium-High (30-60 min)', 3, 'One Big Surprise Conversation', 'Plan a full day around a surprise activity, partner only finds out the theme.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 50, false, 'I''m someone who stays connected without needing a reason', false),
('M007', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'Medium-High (30-60 min)', 3, 'Local Explore Day', 'Explore a new-to-both-of-you local spot for a few hours.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('M008', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'Medium-High (30-60 min)', 3, 'A Future Worry, Shared', 'Share one non-heavy worry about the future, with a built-in skip option.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, true, 'I show up honestly, even in small ways', false),
('MG001', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: Trying a new restaurant or cafe together', 'Meet up in person and spend at least an hour on trying a new restaurant or cafe together together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG002', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: A picnic in a park', 'Meet up in person and spend at least an hour on a picnic in a park together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG003', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: Visiting a museum or art gallery', 'Meet up in person and spend at least an hour on visiting a museum or art gallery together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG004', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: Watching a sunset or sunrise together', 'Meet up in person and spend at least an hour on watching a sunset or sunrise together together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG005', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: Exploring a new neighbourhood on foot', 'Meet up in person and spend at least an hour on exploring a new neighbourhood on foot together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, true, 'I bring lightness and humor into the relationship', false),
('MG006', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: Cooking a full meal together at home', 'Meet up in person and spend at least an hour on cooking a full meal together at home together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG007', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: A game night with snacks', 'Meet up in person and spend at least an hour on a game night with snacks together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG008', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: A small day trip out of town', 'Meet up in person and spend at least an hour on a small day trip out of town together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG009', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: A photo walk around the city', 'Meet up in person and spend at least an hour on a photo walk around the city together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG010', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: Volunteering together for a cause', 'Meet up in person and spend at least an hour on volunteering together for a cause together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, true, 'I bring lightness and humor into the relationship', false),
('MG011', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: Browsing a bookstore or local market', 'Meet up in person and spend at least an hour on browsing a bookstore or local market together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG012', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: A candlelight home dinner', 'Meet up in person and spend at least an hour on a candlelight home dinner together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG013', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: Stargazing somewhere quiet', 'Meet up in person and spend at least an hour on stargazing somewhere quiet together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG014', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: Trying a new hobby or class together (pottery, dance, sport)', 'Meet up in person and spend at least an hour on trying a new hobby or class together (pottery, dance, sport) together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG015', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: A long unplanned walk with no destination', 'Meet up in person and spend at least an hour on a long unplanned walk with no destination together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, true, 'I bring lightness and humor into the relationship', false),
('MG016', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: Revisiting the place you first met or first dated', 'Meet up in person and spend at least an hour on revisiting the place you first met or first dated together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG017', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: A street-food crawl', 'Meet up in person and spend at least an hour on a street-food crawl together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG018', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: A rooftop or terrace evening together', 'Meet up in person and spend at least an hour on a rooftop or terrace evening together together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG019', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: A farmers market or flea market visit', 'Meet up in person and spend at least an hour on a farmers market or flea market visit together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, false, 'I bring lightness and humor into the relationship', false),
('MG020', 'MONTH', 'Playful & Fun', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'Physical Date: A local hike or nature trail', 'Meet up in person and spend at least an hour on a local hike or nature trail together — no video calls, no substitutes.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 50, true, 'I bring lightness and humor into the relationship', false),
('MG021', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: Trying a new restaurant or cafe together', 'Plan a real-life meetup this month around trying a new restaurant or cafe together, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG022', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: A picnic in a park', 'Plan a real-life meetup this month around a picnic in a park, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG023', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: Visiting a museum or art gallery', 'Plan a real-life meetup this month around visiting a museum or art gallery, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG024', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: Watching a sunset or sunrise together', 'Plan a real-life meetup this month around watching a sunset or sunrise together, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG025', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: Exploring a new neighbourhood on foot', 'Plan a real-life meetup this month around exploring a new neighbourhood on foot, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, true, 'I take care of myself and my partner together', false),
('MG026', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: Cooking a full meal together at home', 'Plan a real-life meetup this month around cooking a full meal together at home, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG027', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: A game night with snacks', 'Plan a real-life meetup this month around a game night with snacks, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG028', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: A small day trip out of town', 'Plan a real-life meetup this month around a small day trip out of town, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG029', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: A photo walk around the city', 'Plan a real-life meetup this month around a photo walk around the city, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG030', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: Volunteering together for a cause', 'Plan a real-life meetup this month around volunteering together for a cause, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, true, 'I take care of myself and my partner together', false),
('MG031', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: Browsing a bookstore or local market', 'Plan a real-life meetup this month around browsing a bookstore or local market, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG032', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: A candlelight home dinner', 'Plan a real-life meetup this month around a candlelight home dinner, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG033', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: Stargazing somewhere quiet', 'Plan a real-life meetup this month around stargazing somewhere quiet, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG034', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: Trying a new hobby or class together (pottery, dance, sport)', 'Plan a real-life meetup this month around trying a new hobby or class together (pottery, dance, sport), in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG035', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: A long unplanned walk with no destination', 'Plan a real-life meetup this month around a long unplanned walk with no destination, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, true, 'I take care of myself and my partner together', false),
('MG036', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: Revisiting the place you first met or first dated', 'Plan a real-life meetup this month around revisiting the place you first met or first dated, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG037', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: A street-food crawl', 'Plan a real-life meetup this month around a street-food crawl, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG038', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: A rooftop or terrace evening together', 'Plan a real-life meetup this month around a rooftop or terrace evening together, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG039', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: A farmers market or flea market visit', 'Plan a real-life meetup this month around a farmers market or flea market visit, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, false, 'I take care of myself and my partner together', false),
('MG040', 'MONTH', 'Wellness Together', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'Together IRL: A local hike or nature trail', 'Plan a real-life meetup this month around a local hike or nature trail, in person only.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 50, true, 'I take care of myself and my partner together', false),
('MG041', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: Trying a new restaurant or cafe together', 'Meet up and spend an afternoon on trying a new restaurant or cafe together together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG042', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: A picnic in a park', 'Meet up and spend an afternoon on a picnic in a park together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG043', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: Visiting a museum or art gallery', 'Meet up and spend an afternoon on visiting a museum or art gallery together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG044', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: Watching a sunset or sunrise together', 'Meet up and spend an afternoon on watching a sunset or sunrise together together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG045', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: Exploring a new neighbourhood on foot', 'Meet up and spend an afternoon on exploring a new neighbourhood on foot together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, true, 'I express myself authentically with my partner', false),
('MG046', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: Cooking a full meal together at home', 'Meet up and spend an afternoon on cooking a full meal together at home together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG047', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: A game night with snacks', 'Meet up and spend an afternoon on a game night with snacks together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG048', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: A small day trip out of town', 'Meet up and spend an afternoon on a small day trip out of town together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG049', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: A photo walk around the city', 'Meet up and spend an afternoon on a photo walk around the city together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG050', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: Volunteering together for a cause', 'Meet up and spend an afternoon on volunteering together for a cause together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, true, 'I express myself authentically with my partner', false),
('MG051', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: Browsing a bookstore or local market', 'Meet up and spend an afternoon on browsing a bookstore or local market together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG052', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: A candlelight home dinner', 'Meet up and spend an afternoon on a candlelight home dinner together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG053', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: Stargazing somewhere quiet', 'Meet up and spend an afternoon on stargazing somewhere quiet together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG054', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: Trying a new hobby or class together (pottery, dance, sport)', 'Meet up and spend an afternoon on trying a new hobby or class together (pottery, dance, sport) together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG055', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: A long unplanned walk with no destination', 'Meet up and spend an afternoon on a long unplanned walk with no destination together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, true, 'I express myself authentically with my partner', false),
('MG056', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: Revisiting the place you first met or first dated', 'Meet up and spend an afternoon on revisiting the place you first met or first dated together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG057', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: A street-food crawl', 'Meet up and spend an afternoon on a street-food crawl together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG058', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: A rooftop or terrace evening together', 'Meet up and spend an afternoon on a rooftop or terrace evening together together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG059', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: A farmers market or flea market visit', 'Meet up and spend an afternoon on a farmers market or flea market visit together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, false, 'I express myself authentically with my partner', false),
('MG060', 'MONTH', 'Creative Expression', 'efforts', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Project: A local hike or nature trail', 'Meet up and spend an afternoon on a local hike or nature trail together, in the same physical space.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 50, true, 'I express myself authentically with my partner', false),
('MG061', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: Trying a new restaurant or cafe together', 'Meet in person this month and have a real conversation about trying a new restaurant or cafe together, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG062', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: A picnic in a park', 'Meet in person this month and have a real conversation about a picnic in a park, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG063', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: Visiting a museum or art gallery', 'Meet in person this month and have a real conversation about visiting a museum or art gallery, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG064', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: Watching a sunset or sunrise together', 'Meet in person this month and have a real conversation about watching a sunset or sunrise together, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG065', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: Exploring a new neighbourhood on foot', 'Meet in person this month and have a real conversation about exploring a new neighbourhood on foot, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, true, 'I show up honestly, even in small ways', false),
('MG066', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: Cooking a full meal together at home', 'Meet in person this month and have a real conversation about cooking a full meal together at home, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG067', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: A game night with snacks', 'Meet in person this month and have a real conversation about a game night with snacks, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG068', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: A small day trip out of town', 'Meet in person this month and have a real conversation about a small day trip out of town, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG069', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: A photo walk around the city', 'Meet in person this month and have a real conversation about a photo walk around the city, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG070', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: Volunteering together for a cause', 'Meet in person this month and have a real conversation about volunteering together for a cause, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, true, 'I show up honestly, even in small ways', false),
('MG071', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: Browsing a bookstore or local market', 'Meet in person this month and have a real conversation about browsing a bookstore or local market, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG072', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: A candlelight home dinner', 'Meet in person this month and have a real conversation about a candlelight home dinner, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG073', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: Stargazing somewhere quiet', 'Meet in person this month and have a real conversation about stargazing somewhere quiet, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG074', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: Trying a new hobby or class together (pottery, dance, sport)', 'Meet in person this month and have a real conversation about trying a new hobby or class together (pottery, dance, sport), phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG075', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: A long unplanned walk with no destination', 'Meet in person this month and have a real conversation about a long unplanned walk with no destination, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, true, 'I show up honestly, even in small ways', false),
('MG076', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: Revisiting the place you first met or first dated', 'Meet in person this month and have a real conversation about revisiting the place you first met or first dated, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG077', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: A street-food crawl', 'Meet in person this month and have a real conversation about a street-food crawl, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG078', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: A rooftop or terrace evening together', 'Meet in person this month and have a real conversation about a rooftop or terrace evening together, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG079', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: A farmers market or flea market visit', 'Meet in person this month and have a real conversation about a farmers market or flea market visit, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, false, 'I show up honestly, even in small ways', false),
('MG080', 'MONTH', 'Trust & Vulnerability', 'trust', 'ALL', 'High (requires in-person meetup)', 3, 'Face-To-Face: A local hike or nature trail', 'Meet in person this month and have a real conversation about a local hike or nature trail, phones away.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 50, true, 'I show up honestly, even in small ways', false),
('MG081', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: Trying a new restaurant or cafe together', 'Meet up and take turns sharing appreciation about trying a new restaurant or cafe together, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG082', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: A picnic in a park', 'Meet up and take turns sharing appreciation about a picnic in a park, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG083', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: Visiting a museum or art gallery', 'Meet up and take turns sharing appreciation about visiting a museum or art gallery, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG084', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: Watching a sunset or sunrise together', 'Meet up and take turns sharing appreciation about watching a sunset or sunrise together, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG085', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: Exploring a new neighbourhood on foot', 'Meet up and take turns sharing appreciation about exploring a new neighbourhood on foot, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, true, 'I actively notice and appreciate my partner', false),
('MG086', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: Cooking a full meal together at home', 'Meet up and take turns sharing appreciation about cooking a full meal together at home, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG087', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: A game night with snacks', 'Meet up and take turns sharing appreciation about a game night with snacks, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG088', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: A small day trip out of town', 'Meet up and take turns sharing appreciation about a small day trip out of town, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG089', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: A photo walk around the city', 'Meet up and take turns sharing appreciation about a photo walk around the city, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG090', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: Volunteering together for a cause', 'Meet up and take turns sharing appreciation about volunteering together for a cause, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, true, 'I actively notice and appreciate my partner', false),
('MG091', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: Browsing a bookstore or local market', 'Meet up and take turns sharing appreciation about browsing a bookstore or local market, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG092', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: A candlelight home dinner', 'Meet up and take turns sharing appreciation about a candlelight home dinner, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG093', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: Stargazing somewhere quiet', 'Meet up and take turns sharing appreciation about stargazing somewhere quiet, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG094', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: Trying a new hobby or class together (pottery, dance, sport)', 'Meet up and take turns sharing appreciation about trying a new hobby or class together (pottery, dance, sport), face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG095', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: A long unplanned walk with no destination', 'Meet up and take turns sharing appreciation about a long unplanned walk with no destination, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, true, 'I actively notice and appreciate my partner', false),
('MG096', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: Revisiting the place you first met or first dated', 'Meet up and take turns sharing appreciation about revisiting the place you first met or first dated, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG097', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: A street-food crawl', 'Meet up and take turns sharing appreciation about a street-food crawl, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG098', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: A rooftop or terrace evening together', 'Meet up and take turns sharing appreciation about a rooftop or terrace evening together, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG099', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: A farmers market or flea market visit', 'Meet up and take turns sharing appreciation about a farmers market or flea market visit, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, false, 'I actively notice and appreciate my partner', false),
('MG100', 'MONTH', 'Gratitude & Appreciation', 'emotional', 'ALL', 'High (requires in-person meetup)', 3, 'In-Person Appreciation: A local hike or nature trail', 'Meet up and take turns sharing appreciation about a local hike or nature trail, face to face.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 50, true, 'I actively notice and appreciate my partner', false),
('C001', 'CHALLENGE', 'Playful & Fun', 'emotional', 'ALL', 'Low (2-5 min, gamified)', 2, 'Emoji Movie Battle', 'Guess movies from emoji clues, timed round, higher score wins.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 15, false, 'I bring lightness and humor into the relationship', false),
('C002', 'CHALLENGE', 'Playful & Fun', 'emotional', 'ALL', 'Low (2-5 min, gamified)', 2, 'Who Knows More?', 'Answer questions about each other and compare scores live.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 15, false, 'I bring lightness and humor into the relationship', true),
('C003', 'CHALLENGE', 'Playful & Fun', 'emotional', 'ALL', 'Low (2-5 min, gamified)', 2, 'Rapid-Fire Battle', 'Answer as many quickfire questions as possible before the timer ends.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 15, false, 'I bring lightness and humor into the relationship', false),
('C004', 'CHALLENGE', 'Communication', 'communication', 'ALL', 'Low (2-5 min, gamified)', 2, 'Prediction Battle', 'Predict more of your partner''s answers correctly than they predict yours.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 15, false, 'I''m someone who stays connected without needing a reason', false),
('C005', 'CHALLENGE', 'Trust & Vulnerability', 'trust', 'ALL', 'Low (2-5 min, gamified)', 2, 'What Makes You Feel Supported?', 'Both answer privately, then compare what ''support'' means to each of you.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 15, true, 'I show up honestly, even in small ways', true),
('C006', 'CHALLENGE', 'Wellness Together', 'efforts', 'ALL', 'Low (2-5 min, gamified)', 2, '20-Minute Walk Challenge', 'Complete a 20-minute walk together, or on a call if apart.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 15, false, 'I take care of myself and my partner together', false),
('C007', 'CHALLENGE', 'Creative Expression', 'efforts', 'ALL', 'Low (2-5 min, gamified)', 2, 'Create a Couple Nickname', 'Invent a shared nickname together and submit it in-app.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 15, false, 'I express myself authentically with my partner', false),
('C008', 'CHALLENGE', 'Communication', 'communication', 'ALL', 'Low (2-5 min, gamified)', 2, 'Fastest Trivia', 'Compete in a short timed trivia round about pop culture or each other.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 15, false, 'I''m someone who stays connected without needing a reason', false),
('C009', 'CHALLENGE', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Low (2-5 min, gamified)', 2, 'Something I Don''t Say Enough', 'Share one positive thing about your partner you don''t say often enough.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 15, false, 'I actively notice and appreciate my partner', false),
('C010', 'CHALLENGE', 'Playful & Fun', 'emotional', 'ALL', 'Low (2-5 min, gamified)', 2, 'Guess the Song', 'Identify songs from short audio clues, faster guesser wins.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 15, true, 'I bring lightness and humor into the relationship', false),
('LD001', 'DAY', 'Communication', 'communication', 'LD', 'Very Low (under 2 min)', 1, '''I''m Up'' Streak', 'Text ''I''m up'' the moment you wake, whatever the time difference is.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('LD002', 'DAY', 'Wellness Together', 'efforts', 'LD', 'Very Low (under 2 min)', 1, 'Virtual Coffee Sync', 'Both make a hot drink and hop on a 5-min call before starting the day.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('LD003', 'DAY', 'Creative Expression', 'efforts', 'LD', 'Very Low (under 2 min)', 1, 'Same Playlist, Different Cities', 'Play the same song at an agreed time, wherever you both are.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('LD004', 'DAY', 'Playful & Fun', 'emotional', 'LD', 'Very Low (under 2 min)', 1, '3-2-1 Movie Sync', 'Countdown together and press play at the same second on a show.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('LD005', 'DAY', 'Communication', 'communication', 'LD', 'Very Low (under 2 min)', 1, 'City Weather Swap', 'Share one line on what the sky/weather looks like where you are right now.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('LD006', 'DAY', 'Trust & Vulnerability', 'trust', 'LD', 'Very Low (under 2 min)', 1, 'Goodnight Call Ritual', '2-min call before sleep, just to say goodnight, no agenda.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, true, 'I show up honestly, even in small ways', false),
('LD007', 'DAY', 'Wellness Together', 'efforts', 'LD', 'Very Low (under 2 min)', 1, 'Map Pin Walk', 'Drop a pin of somewhere nice near you while on a call — a ''virtual walk'' together.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('LD008', 'DAY', 'Digital Mindfulness', 'trust', 'LD', 'Very Low (under 2 min)', 1, 'Screen Share Study', 'Share screens for 15 min while each of you works quietly — ''together,'' apart.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('LD009', 'DAY', 'Trust & Vulnerability', 'trust', 'LD', 'Very Low (under 2 min)', 1, 'Care Package Countdown', 'One line update on a care package you''re sending or expecting.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('LD010', 'DAY', 'Creative Expression', 'efforts', 'LD', 'Very Low (under 2 min)', 1, 'Voice Note Postcard', 'Record 15 sec of the sound around you right now and send it, no explanation needed.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('LD011', 'DAY', 'Communication', 'communication', 'LD', 'Very Low (under 2 min)', 1, 'Countdown to Next Visit', 'Share how many days are left until your next call/visit, in one line.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('LD012', 'DAY', 'Playful & Fun', 'emotional', 'LD', 'Very Low (under 2 min)', 1, 'Same Show, Different Cities', 'Watch the same episode separately, text reactions without spoiling ahead.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, true, 'I bring lightness and humor into the relationship', false),
('LD013', 'DAY', 'Wellness Together', 'efforts', 'LD', 'Very Low (under 2 min)', 1, 'Sync Bedtime Reminder', 'Remind each other to sleep on time, even across time zones.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('LT001', 'DAY', 'Digital Mindfulness', 'trust', 'LT', 'Very Low (under 2 min)', 1, 'Silent Study Date', 'Sit together, study different subjects, no talking for 20 minutes.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('LT002', 'DAY', 'Wellness Together', 'efforts', 'LT', 'Very Low (under 2 min)', 1, 'Canteen Coffee Break', 'Grab a coffee together between classes for 10 minutes.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('LT003', 'DAY', 'Wellness Together', 'efforts', 'LT', 'Very Low (under 2 min)', 1, 'Walk to Class Together', 'Walk one shared route to class or the library together.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('LT004', 'DAY', 'Communication', 'communication', 'LT', 'Very Low (under 2 min)', 1, 'Notes Swap', 'Exchange one page of notes and explain one concept to each other.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('LT005', 'DAY', 'Wellness Together', 'efforts', 'LT', 'Very Low (under 2 min)', 1, '2-Min Noodles Together', 'Cook instant noodles or a quick snack together and eat it.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('LT006', 'DAY', 'Trust & Vulnerability', 'trust', 'LT', 'Very Low (under 2 min)', 1, 'One Chore Swap', 'Swap one small chore for the day and comment on the experience.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, true, 'I show up honestly, even in small ways', false),
('LT007', 'DAY', 'Creative Expression', 'efforts', 'LT', 'Very Low (under 2 min)', 1, 'Shared Earbud Song', 'Share one earbud each and listen to one song together.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('LT008', 'DAY', 'Digital Mindfulness', 'trust', 'LT', 'Very Low (under 2 min)', 1, 'Library Silence Hour', 'Sit in the library together for an hour, phones away, just studying.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('LT009', 'DAY', 'Communication', 'communication', 'LT', 'Very Low (under 2 min)', 1, 'Laundry Fold & Talk', 'Fold laundry together while catching up on the day.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('LT010', 'DAY', 'Wellness Together', 'efforts', 'LT', 'Very Low (under 2 min)', 1, 'Dorm Tidy Sprint', '5-minute tidy of your shared space, together.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('LT011', 'DAY', 'Communication', 'communication', 'LT', 'Very Low (under 2 min)', 1, 'Class Reaction', 'React to one thing your partner learned in class today.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('LT012', 'DAY', 'Wellness Together', 'efforts', 'LT', 'Very Low (under 2 min)', 1, 'Nap Sync', 'Take a short nap around the same time, even in the same room.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, true, 'I take care of myself and my partner together', false),
('LT013', 'DAY', 'Playful & Fun', 'emotional', 'LT', 'Very Low (under 2 min)', 1, 'Cafeteria Combo Rating', 'Rate today''s cafeteria/mess combo together out of 10.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('NJ001', 'DAY', 'Communication', 'communication', 'NJ', 'Very Low (under 2 min)', 1, '''Made It Home'' Text', 'Text once you''re home safe after work or your commute.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('NJ002', 'DAY', 'Playful & Fun', 'emotional', 'NJ', 'Very Low (under 2 min)', 1, 'Lunch Break Selfie', 'Send a photo of your lunch break spot, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('NJ003', 'DAY', 'Trust & Vulnerability', 'trust', 'NJ', 'Very Low (under 2 min)', 1, '2-Min Work Vent', 'Voice note venting about one annoying work thing — partner just listens, no fixing.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('NJ004', 'DAY', 'Digital Mindfulness', 'trust', 'NJ', 'Very Low (under 2 min)', 1, 'Clock-Out Ritual', 'Send one line the moment you log off, marking the day officially done.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('NJ005', 'DAY', 'Creative Expression', 'efforts', 'NJ', 'Very Low (under 2 min)', 1, 'Commute Song Share', 'Share the song that played during your commute today.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('NJ006', 'DAY', 'Trust & Vulnerability', 'trust', 'NJ', 'Very Low (under 2 min)', 1, 'Brain Dump Voice Note', 'After work, a 30-sec voice note dumping whatever''s on your mind.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, true, 'I show up honestly, even in small ways', false),
('NJ007', 'DAY', 'Communication', 'communication', 'NJ', 'Very Low (under 2 min)', 1, 'Weekend Recharge Plan', 'One line on how you want to spend the coming weekend to recharge.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('NJ008', 'DAY', 'Gratitude & Appreciation', 'emotional', 'NJ', 'Very Low (under 2 min)', 1, 'Small Win Shoutout', 'Share one small work win today, even if it feels too tiny to mention.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('NJ009', 'DAY', 'Wellness Together', 'efforts', 'NJ', 'Very Low (under 2 min)', 1, 'Standing Stretch Reminder', 'Remind each other to stand and stretch once during work hours.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('NJ010', 'DAY', 'Communication', 'communication', 'NJ', 'Very Low (under 2 min)', 1, 'Onboarding Check-In', 'Ask ''how''s settling in going?'' during someone''s first weeks at a new job.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('NJ011', 'DAY', 'Digital Mindfulness', 'trust', 'NJ', 'Very Low (under 2 min)', 1, 'Out-of-Office Boundary', 'Agree on one no-work-talk window in the evening and protect it together.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('NJ012', 'DAY', 'Gratitude & Appreciation', 'emotional', 'NJ', 'Very Low (under 2 min)', 1, 'Milestone Shoutout', 'Celebrate a small personal work milestone with one congratulatory line.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, true, 'I actively notice and appreciate my partner', false),
('NJ013', 'DAY', 'Playful & Fun', 'emotional', 'NJ', 'Very Low (under 2 min)', 1, 'Desk Snack Rating', 'Rate today''s office/desk snack together out of 10.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G001', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: Today''s mood', 'Share today''s mood with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G002', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: Today''s mood', 'Ask your partner about today''s mood and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G003', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: Today''s mood', 'Send a 15-second voice note about today''s mood.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G004', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A random opinion', 'Share a random opinion with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G005', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A random opinion', 'Ask your partner about a random opinion and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G006', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A random opinion', 'Send a 15-second voice note about a random opinion.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G007', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: Something you''re curious about', 'Share something you''re curious about with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', false),
('G008', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: Something you''re curious about', 'Ask your partner about something you''re curious about and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G009', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: Something you''re curious about', 'Send a 15-second voice note about something you''re curious about.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G010', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: Tomorrow''s plan', 'Share tomorrow''s plan with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G011', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: Tomorrow''s plan', 'Ask your partner about tomorrow''s plan and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G012', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: Tomorrow''s plan', 'Send a 15-second voice note about tomorrow''s plan.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G013', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: Something you noticed about them', 'Share something you noticed about them with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G014', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: Something you noticed about them', 'Ask your partner about something you noticed about them and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', true),
('G015', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: Something you noticed about them', 'Send a 15-second voice note about something you noticed about them.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G016', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A memory from this week', 'Share a memory from this week with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G017', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A memory from this week', 'Ask your partner about a memory from this week and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G018', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A memory from this week', 'Send a 15-second voice note about a memory from this week.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G019', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A goal you''re chasing', 'Share a goal you''re chasing with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G020', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A goal you''re chasing', 'Ask your partner about a goal you''re chasing and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G021', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A goal you''re chasing', 'Send a 15-second voice note about a goal you''re chasing.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', false),
('G022', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A quiet fear', 'Share a quiet fear with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G023', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A quiet fear', 'Ask your partner about a quiet fear and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G024', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A quiet fear', 'Send a 15-second voice note about a quiet fear.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G025', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A habit you''re building', 'Share a habit you''re building with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G026', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A habit you''re building', 'Ask your partner about a habit you''re building and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G027', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A habit you''re building', 'Send a 15-second voice note about a habit you''re building.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G028', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A boundary you need', 'Share a boundary you need with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', false),
('G029', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A boundary you need', 'Ask your partner about a boundary you need and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G030', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A boundary you need', 'Send a 15-second voice note about a boundary you need.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G031', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: Something exciting', 'Share something exciting with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G032', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: Something exciting', 'Ask your partner about something exciting and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G033', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: Something exciting', 'Send a 15-second voice note about something exciting.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G034', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: Something confusing from today', 'Share something confusing from today with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G035', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: Something confusing from today', 'Ask your partner about something confusing from today and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', true),
('G036', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: Something confusing from today', 'Send a 15-second voice note about something confusing from today.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G037', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A held-back compliment', 'Share a held-back compliment with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G038', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A held-back compliment', 'Ask your partner about a held-back compliment and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G039', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A held-back compliment', 'Send a 15-second voice note about a held-back compliment.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G040', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A joke you heard', 'Share a joke you heard with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G041', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A joke you heard', 'Ask your partner about a joke you heard and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G042', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A joke you heard', 'Send a 15-second voice note about a joke you heard.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', false),
('G043', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A decision you''re stuck on', 'Share a decision you''re stuck on with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G044', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A decision you''re stuck on', 'Ask your partner about a decision you''re stuck on and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G045', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A decision you''re stuck on', 'Send a 15-second voice note about a decision you''re stuck on.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G046', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: Something you''re proud of', 'Share something you''re proud of with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G047', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: Something you''re proud of', 'Ask your partner about something you''re proud of and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G048', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: Something you''re proud of', 'Send a 15-second voice note about something you''re proud of.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G049', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A question you''ve never asked them', 'Share a question you''ve never asked them with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', false),
('G050', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A question you''ve never asked them', 'Ask your partner about a question you''ve never asked them and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G051', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A question you''ve never asked them', 'Send a 15-second voice note about a question you''ve never asked them.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G052', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: One word for today', 'Share one word for today with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G053', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: One word for today', 'Ask your partner about one word for today and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G054', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: One word for today', 'Send a 15-second voice note about one word for today.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G055', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A lyric matching your mood', 'Share a lyric matching your mood with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G056', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A lyric matching your mood', 'Ask your partner about a lyric matching your mood and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, true, 'I''m someone who stays connected without needing a reason', true),
('G057', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A lyric matching your mood', 'Send a 15-second voice note about a lyric matching your mood.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G058', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Share: A small regret', 'Share a small regret with your partner in one line — no elaboration needed.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G059', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Ask About: A small regret', 'Ask your partner about a small regret and just listen, no jumping to advice.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', true),
('G060', 'DAY', 'Communication', 'communication', 'ALL', 'Very Low (under 2 min)', 1, 'Voice Note: A small regret', 'Send a 15-second voice note about a small regret.', 'Stack right after checking your first notification of the day', 'Feeds the craving for quick, low-pressure self-expression Gen Z already gets from stories/DMs — no deep commitment needed', 5, false, 'I''m someone who stays connected without needing a reason', false),
('G061', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Grateful For: Something small they did today', 'Tell your partner one specific thing about something small they did today you''re grateful for today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G062', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Notice It: Something small they did today', 'Point out something small they did today and tell them you noticed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G063', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Grateful For: A way they made your day easier', 'Tell your partner one specific thing about a way they made your day easier you''re grateful for today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, true, 'I actively notice and appreciate my partner', false),
('G064', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Notice It: A way they made your day easier', 'Point out a way they made your day easier and tell them you noticed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G065', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Grateful For: A quality you admire in them', 'Tell your partner one specific thing about a quality you admire in them you''re grateful for today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G066', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Notice It: A quality you admire in them', 'Point out a quality you admire in them and tell them you noticed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G067', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Grateful For: A moment they made you laugh', 'Tell your partner one specific thing about a moment they made you laugh you''re grateful for today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G068', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Notice It: A moment they made you laugh', 'Point out a moment they made you laugh and tell them you noticed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G069', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Grateful For: How they handled something today', 'Tell your partner one specific thing about how they handled something today you''re grateful for today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G070', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Notice It: How they handled something today', 'Point out how they handled something today and tell them you noticed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, true, 'I actively notice and appreciate my partner', false),
('G071', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Grateful For: A habit of theirs you appreciate', 'Tell your partner one specific thing about a habit of theirs you appreciate you''re grateful for today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G072', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Notice It: A habit of theirs you appreciate', 'Point out a habit of theirs you appreciate and tell them you noticed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G073', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Grateful For: Something they said that stuck with you', 'Tell your partner one specific thing about something they said that stuck with you you''re grateful for today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G074', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Notice It: Something they said that stuck with you', 'Point out something they said that stuck with you and tell them you noticed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G075', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Grateful For: The way they show up for you', 'Tell your partner one specific thing about the way they show up for you you''re grateful for today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G076', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Notice It: The way they show up for you', 'Point out the way they show up for you and tell them you noticed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G077', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Grateful For: A small effort they made', 'Tell your partner one specific thing about a small effort they made you''re grateful for today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, true, 'I actively notice and appreciate my partner', false),
('G078', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Notice It: A small effort they made', 'Point out a small effort they made and tell them you noticed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G079', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Grateful For: Something about them you take for granted', 'Tell your partner one specific thing about something about them you take for granted you''re grateful for today.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G080', 'DAY', 'Gratitude & Appreciation', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Notice It: Something about them you take for granted', 'Point out something about them you take for granted and tell them you noticed.', 'Stack after your last meal of the day', 'Instant positive feedback loop — counters the comparison-anxiety Gen Z gets from social media by giving a real, private win', 5, false, 'I actively notice and appreciate my partner', false),
('G081', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Quick Game: A meme that fits your day', 'Play a 60-second round of a meme that fits your day together.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G082', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Send: A meme that fits your day', 'Send your partner a meme that fits your day, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G083', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Quick Game: A random fact', 'Play a 60-second round of a random fact together.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G084', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Send: A random fact', 'Send your partner a random fact, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, true, 'I bring lightness and humor into the relationship', false),
('G085', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Quick Game: A silly voice note', 'Play a 60-second round of a silly voice note together.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G086', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Send: A silly voice note', 'Send your partner a silly voice note, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G087', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Quick Game: A this-or-that round', 'Play a 60-second round of a this-or-that round together.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G088', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Send: A this-or-that round', 'Send your partner a this-or-that round, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G089', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Quick Game: An impression of a celebrity', 'Play a 60-second round of an impression of a celebrity together.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G090', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Send: An impression of a celebrity', 'Send your partner an impression of a celebrity, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G091', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Quick Game: A made-up nickname idea', 'Play a 60-second round of a made-up nickname idea together.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, true, 'I bring lightness and humor into the relationship', false),
('G092', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Send: A made-up nickname idea', 'Send your partner a made-up nickname idea, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G093', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Quick Game: A joke', 'Play a 60-second round of a joke together.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G094', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Send: A joke', 'Send your partner a joke, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G095', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Quick Game: A weird food combo idea', 'Play a 60-second round of a weird food combo idea together.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G096', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Send: A weird food combo idea', 'Send your partner a weird food combo idea, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G097', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Quick Game: A quiz question about each other', 'Play a 60-second round of a quiz question about each other together.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G098', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Send: A quiz question about each other', 'Send your partner a quiz question about each other, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, true, 'I bring lightness and humor into the relationship', false),
('G099', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Quick Game: A dance move', 'Play a 60-second round of a dance move together.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G100', 'DAY', 'Playful & Fun', 'emotional', 'ALL', 'Very Low (under 2 min)', 1, 'Send: A dance move', 'Send your partner a dance move, no context needed.', 'Stack right after opening any social app out of boredom', 'Matches Gen Z''s meme/banter culture — low effort, high entertainment, shareable energy', 5, false, 'I bring lightness and humor into the relationship', false),
('G101', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, '2-Min: Stretching', 'Do stretching together for 2 minutes, even on a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G102', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Check-In: Stretching', 'Check in with each other about stretching today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G103', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, '2-Min: Deep breathing', 'Do deep breathing together for 2 minutes, even on a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G104', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Check-In: Deep breathing', 'Check in with each other about deep breathing today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G105', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, '2-Min: A short walk', 'Do a short walk together for 2 minutes, even on a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, true, 'I take care of myself and my partner together', false),
('G106', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Check-In: A short walk', 'Check in with each other about a short walk today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G107', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, '2-Min: Hydrating', 'Do hydrating together for 2 minutes, even on a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G108', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Check-In: Hydrating', 'Check in with each other about hydrating today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G109', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, '2-Min: A posture check', 'Do a posture check together for 2 minutes, even on a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G110', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Check-In: A posture check', 'Check in with each other about a posture check today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G111', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, '2-Min: A mindful snack break', 'Do a mindful snack break together for 2 minutes, even on a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G112', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Check-In: A mindful snack break', 'Check in with each other about a mindful snack break today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, true, 'I take care of myself and my partner together', false),
('G113', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, '2-Min: A quiet moment of stillness', 'Do a quiet moment of stillness together for 2 minutes, even on a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G114', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Check-In: A quiet moment of stillness', 'Check in with each other about a quiet moment of stillness today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G115', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, '2-Min: A quick tidy-up', 'Do a quick tidy-up together for 2 minutes, even on a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G116', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Check-In: A quick tidy-up', 'Check in with each other about a quick tidy-up today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G117', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, '2-Min: A stair-climb break', 'Do a stair-climb break together for 2 minutes, even on a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G118', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Check-In: A stair-climb break', 'Check in with each other about a stair-climb break today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G119', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, '2-Min: An eye-rest break from screens', 'Do an eye-rest break from screens together for 2 minutes, even on a call.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, true, 'I take care of myself and my partner together', false),
('G120', 'DAY', 'Wellness Together', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Check-In: An eye-rest break from screens', 'Check in with each other about an eye-rest break from screens today.', 'Stack with an existing routine like brushing teeth or lunch break', 'Rides Gen Z''s real wellness/self-care wave, but makes it social instead of solitary', 5, false, 'I take care of myself and my partner together', false),
('G121', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Unplug For: A phone-free meal', 'Put phones away and do a phone-free meal for a few minutes, together.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G122', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Skip The Scroll: A phone-free meal', 'Skip your usual scroll time and do a phone-free meal instead.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G123', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Unplug For: A silent walk', 'Put phones away and do a silent walk for a few minutes, together.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G124', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Skip The Scroll: A silent walk', 'Skip your usual scroll time and do a silent walk instead.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G125', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Unplug For: A no-scroll coffee break', 'Put phones away and do a no-scroll coffee break for a few minutes, together.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G126', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Skip The Scroll: A no-scroll coffee break', 'Skip your usual scroll time and do a no-scroll coffee break instead.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, true, 'I''m intentional with my attention, not just reactive', false),
('G127', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Unplug For: An undistracted conversation', 'Put phones away and do an undistracted conversation for a few minutes, together.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G128', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Skip The Scroll: An undistracted conversation', 'Skip your usual scroll time and do an undistracted conversation instead.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G129', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Unplug For: A screen-free 10 minutes before bed', 'Put phones away and do a screen-free 10 minutes before bed for a few minutes, together.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G130', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Skip The Scroll: A screen-free 10 minutes before bed', 'Skip your usual scroll time and do a screen-free 10 minutes before bed instead.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G131', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Unplug For: A notification-free hour', 'Put phones away and do a notification-free hour for a few minutes, together.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G132', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Skip The Scroll: A notification-free hour', 'Skip your usual scroll time and do a notification-free hour instead.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G133', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Unplug For: A face-to-face chat instead of texting', 'Put phones away and do a face-to-face chat instead of texting for a few minutes, together.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, true, 'I''m intentional with my attention, not just reactive', false),
('G134', 'DAY', 'Digital Mindfulness', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Skip The Scroll: A face-to-face chat instead of texting', 'Skip your usual scroll time and do a face-to-face chat instead of texting instead.', 'Stack at the exact moment you''d normally reach for your phone out of boredom', 'Speaks to Gen Z''s known ''doomscroll guilt'' — offers a guilt-free break with a built-in reason (partner) not to scroll', 5, false, 'I''m intentional with my attention, not just reactive', false),
('G135', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Make: A one-line poem', 'Create a one-line poem together or for each other — unpolished is fine, no pressure.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G136', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Show Off: A one-line poem', 'Make a one-line poem and immediately show your partner, first draft only.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G137', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Make: A doodle', 'Create a doodle together or for each other — unpolished is fine, no pressure.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G138', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Show Off: A doodle', 'Make a doodle and immediately show your partner, first draft only.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G139', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Make: A playlist addition', 'Create a playlist addition together or for each other — unpolished is fine, no pressure.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G140', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Show Off: A playlist addition', 'Make a playlist addition and immediately show your partner, first draft only.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, true, 'I express myself authentically with my partner', false),
('G141', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Make: A color that matches your mood', 'Create a color that matches your mood together or for each other — unpolished is fine, no pressure.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G142', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Show Off: A color that matches your mood', 'Make a color that matches your mood and immediately show your partner, first draft only.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G143', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Make: A two-line story', 'Create a two-line story together or for each other — unpolished is fine, no pressure.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G144', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Show Off: A two-line story', 'Make a two-line story and immediately show your partner, first draft only.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G145', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Make: A voice-note song cover', 'Create a voice-note song cover together or for each other — unpolished is fine, no pressure.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G146', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Show Off: A voice-note song cover', 'Make a voice-note song cover and immediately show your partner, first draft only.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G147', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Make: A caption for a random photo', 'Create a caption for a random photo together or for each other — unpolished is fine, no pressure.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, true, 'I express myself authentically with my partner', false),
('G148', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Show Off: A caption for a random photo', 'Make a caption for a random photo and immediately show your partner, first draft only.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G149', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Make: A mini poem about your day', 'Create a mini poem about your day together or for each other — unpolished is fine, no pressure.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G150', 'DAY', 'Creative Expression', 'efforts', 'ALL', 'Very Low (under 2 min)', 1, 'Show Off: A mini poem about your day', 'Make a mini poem about your day and immediately show your partner, first draft only.', 'Stack during a commute, break, or waiting time', 'Low-stakes creative outlet with zero ''being good at it'' pressure — fits Gen Z''s anti-perfectionism, post-ironic humor', 5, false, 'I express myself authentically with my partner', false),
('G151', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Open Up: A small fear', 'Share a small fear with your partner — small and safe, not heavy.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G152', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Name It: A small fear', 'Put a name to a small fear out loud instead of holding it in.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G153', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Open Up: Something you assumed but should have asked about', 'Share something you assumed but should have asked about with your partner — small and safe, not heavy.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G154', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Name It: Something you assumed but should have asked about', 'Put a name to something you assumed but should have asked about out loud instead of holding it in.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, true, 'I show up honestly, even in small ways', false),
('G155', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Open Up: A moment you felt unsure today', 'Share a moment you felt unsure today with your partner — small and safe, not heavy.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G156', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Name It: A moment you felt unsure today', 'Put a name to a moment you felt unsure today out loud instead of holding it in.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G157', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Open Up: Something you''re working on about yourself', 'Share something you''re working on about yourself with your partner — small and safe, not heavy.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G158', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Name It: Something you''re working on about yourself', 'Put a name to something you''re working on about yourself out loud instead of holding it in.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G159', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Open Up: A small insecurity', 'Share a small insecurity with your partner — small and safe, not heavy.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G160', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Name It: A small insecurity', 'Put a name to a small insecurity out loud instead of holding it in.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G161', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Open Up: A boundary you''re learning to hold', 'Share a boundary you''re learning to hold with your partner — small and safe, not heavy.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, true, 'I show up honestly, even in small ways', false),
('G162', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Name It: A boundary you''re learning to hold', 'Put a name to a boundary you''re learning to hold out loud instead of holding it in.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G163', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Open Up: Something you wish you''d said sooner', 'Share something you wish you''d said sooner with your partner — small and safe, not heavy.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G164', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Name It: Something you wish you''d said sooner', 'Put a name to something you wish you''d said sooner out loud instead of holding it in.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G165', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Open Up: A hope you have for the relationship', 'Share a hope you have for the relationship with your partner — small and safe, not heavy.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false),
('G166', 'DAY', 'Trust & Vulnerability', 'trust', 'ALL', 'Very Low (under 2 min)', 1, 'Name It: A hope you have for the relationship', 'Put a name to a hope you have for the relationship out loud instead of holding it in.', 'Stack right before you put your phone on charge for the night', 'Builds emotional intimacy in small, safe doses — important since Gen Z often guards vulnerability due to online comparison culture', 5, false, 'I show up honestly, even in small ways', false);

-- update rows already imported (re-run), then insert the new ones
update public.snick_catalog c set
  title = t.title, prompt = t.prompt, category = t.category, pillar = t.pillar,
  cadence = t.cadence, life_stage = t.life_stage, effort = t.effort,
  difficulty = t.difficulty, cue = t.cue, hook = t.hook, base_xp = t.base_xp,
  variable_reward = t.variable_reward, identity = t.identity,
  is_question = t.is_question, verification = 'partner',
  rarity = case when t.cadence = 'CHALLENGE' then 'RARE' else 'NORMAL' end
from tmp_lib t where c.code = t.code;

insert into public.snick_catalog
  (code, title, prompt, category, difficulty, verification, rarity, cadence, pillar,
   effort, life_stage, cue, hook, identity, base_xp, variable_reward, is_question, active)
select t.code, t.title, t.prompt, t.category, t.difficulty, 'partner',
       case when t.cadence = 'CHALLENGE' then 'RARE' else 'NORMAL' end,
       t.cadence, t.pillar, t.effort, t.life_stage, t.cue, t.hook, t.identity,
       t.base_xp, t.variable_reward, t.is_question, true
from tmp_lib t
where not exists (select 1 from public.snick_catalog c where c.code = t.code);

-- first import only: switch off the old (pre-sheet) SNICKS for new days.
-- Rows stay for history; admin-added SNICKS later on stay active.
do $$ begin
  if not exists (select 1 from public.feature_flags where key = 'catalog_v2_imported') then
    update public.snick_catalog set active = false where code is null;
    insert into public.feature_flags (key, value) values ('catalog_v2_imported', now()::text);
  end if;
end $$;

-- ------------------------------------------------------------ helpers ------
create or replace function public.roman(n int) returns text
language plpgsql immutable as $$
declare vals int[] := array[1000,900,500,400,100,90,50,40,10,9,5,4,1];
        syms text[] := array['M','CM','D','CD','C','XC','L','XL','X','IX','V','IV','I'];
        r text := ''; i int; x int := greatest(1, n);
begin
  for i in 1..13 loop
    while x >= vals[i] loop r := r || syms[i]; x := x - vals[i]; end loop;
  end loop;
  return r;
end $$;

-- Levels (same as the app): 0 Honeymoon Glade, 900 Synchronous Orbit,
-- 2000 Vulnerability Dungeon, 4000 Celestial Resonance, then a new
-- sub-tier (II, III, ...) every 250 XP - the game never ends.
create or replace function public.xp_level_for(p_xp int) returns jsonb
language sql immutable as $$
  select case
    when p_xp >= 4000 then jsonb_build_object(
      'name', 'Celestial Resonance' || case when (p_xp - 4000) / 250 > 0
              then ' ' || public.roman((p_xp - 4000) / 250 + 1) else '' end,
      'tier', (p_xp - 4000) / 250 + 1,
      'nextAt', 4000 + ((p_xp - 4000) / 250 + 1) * 250)
    when p_xp >= 2000 then jsonb_build_object('name', 'Vulnerability Dungeon', 'tier', 0, 'nextAt', 4000)
    when p_xp >= 900  then jsonb_build_object('name', 'Synchronous Orbit', 'tier', 0, 'nextAt', 2000)
    else jsonb_build_object('name', 'Honeymoon Glade', 'tier', 0, 'nextAt', 900)
  end
$$;

-- ------------------------------------------ Personalization Engine ---------
-- Fold finished days/weeks/months into the EMA pillar scores:
--   score = 0.18 * 100 * outcome + 0.82 * score
--   outcome per pillar = avg(1.0 verified, 0.3 submitted-not-confirmed, 0 missed)
create or replace function public.pillar_scores_fold(p_cid text, p_cadence text, p_before date)
returns void
language plpgsql security definer set search_path = public as $$
declare d record;
begin
  insert into public.couple_pillar_scores (couple_id, cadence, pillar)
  select p_cid, p_cadence, p
  from unnest(array['communication','emotional','efforts','trust']) p
  on conflict do nothing;

  for d in
    select distinct ds.local_date from public.daily_snicks ds
    where ds.couple_id = p_cid and ds.period = p_cadence
      and not ds.scored and ds.local_date < p_before
    order by 1 limit 60
  loop
    update public.couple_pillar_scores s
    set score = 0.18 * 100 * x.v + 0.82 * s.score, updated_at = now()
    from (
      select public.pillar_of(c.pillar, c.category) as p,
             avg(case ds.state when 'VERIFIED' then 1.0 when 'SUBMITTED' then 0.3 else 0 end) as v
      from public.daily_snicks ds
      join public.snick_catalog c on c.id = ds.catalog_id
      where ds.couple_id = p_cid and ds.period = p_cadence
        and ds.local_date = d.local_date and ds.window_start is not null
      group by 1
    ) x
    where s.couple_id = p_cid and s.cadence = p_cadence and s.pillar = x.p;

    update public.daily_snicks set scored = true
    where couple_id = p_cid and period = p_cadence and local_date = d.local_date;
  end loop;
end $$;

-- Pick p_n SNICKS: weighted pillar (weaker pillar -> more likely), at most
-- p_cap per pillar, life-stage filter, question cooldown, least-recently-seen.
create or replace function public.snick_pick_v25(
  p_cid text, p_cadence text, p_n int,
  p_exclude text[] default '{}', p_cap int default 2
) returns setof public.snick_catalog
language plpgsql security definer set search_path = public as $$
declare
  pillars text[] := array['communication','emotional','efforts','trust'];
  w float8[] := array[0,0,0,0]::float8[];
  used int[] := array[0,0,0,0];
  chosen text[] := coalesce(p_exclude, '{}');
  stages text[];
  score_cad text := case when p_cadence = 'CHALLENGE' then 'DAY' else p_cadence end;
  picked public.snick_catalog;
  q_today boolean := false;
  q_recent boolean;
  sc real; tot float8; r float8; pk int; i int; k int; attempt int;
begin
  select coalesce(life_stages, '{}') into stages from public.couples where id = p_cid;
  stages := coalesce(stages, '{}');

  for k in 1..4 loop
    select s.score into sc from public.couple_pillar_scores s
    where s.couple_id = p_cid and s.cadence = score_cad and s.pillar = pillars[k];
    w[k] := 15 + power(greatest(0, 100 - coalesce(sc, 50)), 1.3);
  end loop;

  select exists (
    select 1 from public.daily_snicks ds
    join public.snick_catalog c on c.id = ds.catalog_id
    where ds.couple_id = p_cid and c.is_question
      and ds.created_at > now() - interval '4 days'
  ) into q_recent;

  for i in 1..p_n loop
    picked := null;
    for attempt in 1..4 loop
      tot := 0;
      for k in 1..4 loop
        if used[k] < p_cap and w[k] > 0 then tot := tot + w[k]; end if;
      end loop;
      exit when tot <= 0;
      r := random() * tot;
      pk := 0;
      for k in 1..4 loop
        if used[k] < p_cap and w[k] > 0 then
          r := r - w[k];
          if r <= 0 then pk := k; exit; end if;
        end if;
      end loop;
      if pk = 0 then
        for k in reverse 4..1 loop
          if used[k] < p_cap and w[k] > 0 then pk := k; exit; end if;
        end loop;
      end if;

      select c.* into picked
      from public.snick_catalog c
      left join lateral (
        select max(ds.created_at) as last_seen from public.daily_snicks ds
        where ds.couple_id = p_cid and ds.catalog_id = c.id
      ) ls on true
      where c.active and c.cadence = p_cadence
        and public.pillar_of(c.pillar, c.category) = pillars[pk]
        and (c.life_stage = 'ALL' or c.life_stage = any(stages))
        and not (c.id = any(chosen))
        and (not c.is_question or (not q_today and not q_recent))
      order by (ls.last_seen is not null), ls.last_seen, random()
      limit 1;

      exit when picked.id is not null;
      w[pk] := 0;                       -- nothing left in that pillar
    end loop;

    if picked.id is null then           -- fallback: any pillar
      select c.* into picked
      from public.snick_catalog c
      left join lateral (
        select max(ds.created_at) as last_seen from public.daily_snicks ds
        where ds.couple_id = p_cid and ds.catalog_id = c.id
      ) ls on true
      where c.active and c.cadence = p_cadence
        and (c.life_stage = 'ALL' or c.life_stage = any(stages))
        and not (c.id = any(chosen))
      order by (ls.last_seen is not null), ls.last_seen, random()
      limit 1;
    end if;
    exit when picked.id is null;

    chosen := chosen || picked.id;
    if picked.is_question then q_today := true; end if;
    for k in 1..4 loop
      if pillars[k] = public.pillar_of(picked.pillar, picked.category) then
        used[k] := used[k] + 1;
      end if;
    end loop;
    return next picked;
  end loop;
end $$;

-- ------------------------------------------------ daily: 3 + Mystery -------
create or replace function public.snick_ensure_day()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_cid text := public.my_couple_id();
  c public.couples;
  v_date date;
  v_mystery public.snick_catalog;
  v_picks text[];
  v_leg boolean;
  n_timed int;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  perform pg_advisory_xact_lock(hashtext('snick_day'), hashtext(v_cid));

  select * into c from public.couples where id = v_cid;
  v_date := public.couple_local_date(c.tz_offset);

  if exists (select 1 from public.daily_snicks
             where couple_id = v_cid and local_date = v_date and period = 'DAY') then
    return jsonb_build_object('date', v_date);
  end if;

  perform public.pillar_scores_fold(v_cid, 'DAY', v_date);

  drop table if exists tmp_picks;
  create temp table tmp_picks on commit drop as
    select p.*, row_number() over () as rn from public.snick_pick_v25(v_cid, 'DAY', 3) p;
  select coalesce(array_agg(id), '{}') into v_picks from tmp_picks;

  -- 4th SNICK = Mystery bonus: sometimes a Challenge, sometimes LEGENDARY
  if random() < 0.35 then
    select * into v_mystery from public.snick_pick_v25(v_cid, 'CHALLENGE', 1, v_picks, 1) limit 1;
  end if;
  if v_mystery.id is null then
    select * into v_mystery from public.snick_pick_v25(v_cid, 'DAY', 1, v_picks, 3) limit 1;
  end if;
  v_leg := random() < 0.12;

  -- 3 timed slots at couple-local 09:00, 14:00, 20:00 (2-hour windows)
  insert into public.daily_snicks
    (couple_id, catalog_id, local_date, slot_index, is_mystery, window_start, window_end, period, xp)
  select v_cid, p.id, v_date, p.rn - 1, false, p.v_start, p.v_start + interval '2 hours', 'DAY', p.xp
  from (
    select tp.id, tp.rn,
      coalesce(tp.base_xp, public.snick_xp(tp.difficulty, tp.rarity)) as xp,
      case tp.rn
        when 1 then greatest(public.couple_local_instant(v_date, 9, c.tz_offset), now())
        when 2 then public.couple_local_instant(v_date, 14, c.tz_offset)
        else public.couple_local_instant(v_date, 20, c.tz_offset)
      end as v_start
    from tmp_picks tp
  ) p;
  get diagnostics n_timed = row_count;

  if v_mystery.id is not null then
    insert into public.daily_snicks
      (couple_id, catalog_id, local_date, slot_index, is_mystery, period, xp, legendary)
    values (v_cid, v_mystery.id, v_date, 3, true, 'DAY',
      coalesce(v_mystery.base_xp, public.snick_xp(v_mystery.difficulty, v_mystery.rarity))
        * case when v_leg then 5 else 2 end,
      v_leg);
  end if;

  insert into public.couple_stats (couple_id, snicks_offered) values (v_cid, n_timed)
  on conflict (couple_id) do update set snicks_offered = couple_stats.snicks_offered + n_timed;

  perform public.emit('DAILY_SNICKS_CREATED',
    jsonb_build_object('coupleId', v_cid, 'date', v_date));
  return jsonb_build_object('date', v_date);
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
    v_end := v_start + 7; base := 10;
    n := case when extract(week from v_start)::int % 2 = 1 then 3 else 2 end;
  else
    v_start := date_trunc('month', v_today)::date;
    v_end := (v_start + interval '1 month')::date; n := 1; base := 20;
  end if;

  perform pg_advisory_xact_lock(hashtext('snick_period'), hashtext(v_cid || p_period));
  if exists (select 1 from public.daily_snicks
             where couple_id = v_cid and period = p_period and local_date = v_start) then
    return v_start;
  end if;

  perform public.pillar_scores_fold(v_cid, p_period, v_start);

  insert into public.daily_snicks
    (couple_id, catalog_id, local_date, slot_index, is_mystery, window_start, window_end, period, xp)
  select v_cid, p.id, v_start, base + p.rn - 1, false,
         public.couple_local_instant(v_start, 0, c.tz_offset),
         public.couple_local_instant(v_end, 0, c.tz_offset), p_period,
         coalesce(p.base_xp, public.snick_xp_for(p.difficulty, p.rarity, p_period))
  from (select pk.*, row_number() over () as rn
        from public.snick_pick_v25(v_cid, p_period, n) pk) p;
  get diagnostics n = row_count;

  insert into public.couple_stats (couple_id, snicks_offered) values (v_cid, n)
  on conflict (couple_id) do update set snicks_offered = couple_stats.snicks_offered + n;
  return v_start;
end $$;

-- ------------------------------------------------ list (with teaser) -------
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
      (not ds.is_mystery and st.s = 'LOCKED') as teaser,
      (ds.legendary and st.s <> 'LOCKED') as legendary,
      case when ds.is_mystery and st.s = 'LOCKED' then 'Mystery Snick'
           when st.s = 'LOCKED' then 'Coming soon'
           else sc.title end as title,
      case when ds.is_mystery and ds.window_start is null
        then 'Pehle 3 SNICKS poore karo, phir ye khulega.'
        when ds.is_mystery and st.s = 'LOCKED' then 'Window khulte hi pata chalega.'
        when st.s = 'LOCKED' then 'Window khulte hi reveal hoga 👀'
        else sc.prompt end as prompt,
      case when ds.is_mystery and st.s = 'LOCKED' then null else sc.category end as category,
      case when ds.is_mystery and st.s = 'LOCKED' then null
           else public.pillar_of(sc.pillar, sc.category) end as pillar,
      sc.difficulty,
      case when st.s = 'LOCKED' then null else sc.effort end as effort,
      case when ds.is_mystery and st.s = 'LOCKED' then null else sc.verification end as verification,
      case when ds.is_mystery and st.s = 'LOCKED' then null
           when ds.legendary then 'LEGENDARY' else sc.rarity end as rarity,
      coalesce(ds.xp, public.snick_xp_for(sc.difficulty, sc.rarity, ds.period)) as xp,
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

-- ------------------------------------------------ detail -------------------
create or replace function public.snick_detail(p_snick_id text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id();
        s record; sub record; state text; hidden boolean; notearned boolean; teaser boolean;
        v_total int;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  perform public.snick_maybe_unlock_mystery();

  select ds.*, sc.title, sc.prompt, sc.category, sc.difficulty, sc.pillar as cpillar,
         sc.verification, sc.rarity, sc.effort, sc.cue, sc.identity, sc.hook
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
  teaser := not s.is_mystery and state = 'LOCKED';

  select * into sub from public.snick_submissions
  where daily_snick_id = s.id order by created_at desc limit 1;

  return jsonb_build_object(
    'id', s.id, 'slot', s.slot_index, 'total', v_total, 'state', state,
    'period', s.period,
    'isMystery', s.is_mystery,
    'legendary', s.legendary and state <> 'LOCKED',
    'teaser', teaser,
    'windowStart', extract(epoch from s.window_start) * 1000,
    'windowEnd', extract(epoch from s.window_end) * 1000,
    'startedAt', extract(epoch from s.started_at) * 1000,
    'startedByMe', s.started_by = auth.uid(),
    'locked', notearned,
    'title', case when hidden then 'Mystery Snick' when teaser then 'Coming soon' else s.title end,
    'prompt', case
      when notearned then 'Pehle 3 SNICKS poore karo, phir ye khulega.'
      when hidden then 'Window khulte hi pata chalega.'
      when teaser then 'Window khulte hi reveal hoga 👀'
      else s.prompt end,
    'category', case when hidden then null else s.category end,
    'pillar', case when hidden then null else public.pillar_of(s.cpillar, s.category) end,
    'effort', case when hidden or teaser then null else s.effort end,
    'cue', case when hidden or teaser then null else s.cue end,
    'identity', case when hidden or teaser then null else s.identity end,
    'verification', case when hidden then null else s.verification end,
    'rarity', case when hidden then null when s.legendary then 'LEGENDARY' else s.rarity end,
    'xp', coalesce(s.xp, public.snick_xp_for(s.difficulty, s.rarity, s.period)),
    'submission', case when sub is null then null else jsonb_build_object(
      'id', sub.id, 'user_id', sub.user_id, 'type', sub.type,
      'text', sub.text, 'media_id', sub.media_id, 'status', sub.status,
      'created_at', extract(epoch from sub.created_at) * 1000,
      'isMine', sub.user_id = auth.uid(),
      'canConfirm', sub.user_id <> auth.uid() and sub.status = 'AWAITING_PARTNER'
    ) end
  );
end $$;

-- ------------------------------------------------ to verify (stored XP) ----
create or replace function public.snicks_to_verify() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); tz int; items jsonb;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select tz_offset into tz from public.couples where id = v_cid;
  select coalesce(jsonb_agg(jsonb_build_object(
      'snickId', ds.id, 'submissionId', su.id, 'title', sc.title,
      'category', sc.category, 'pillar', public.pillar_of(sc.pillar, sc.category),
      'period', ds.period, 'type', su.type,
      'text', su.text, 'hasPhoto', su.media_id is not null,
      'xp', coalesce(ds.xp, public.snick_xp_for(sc.difficulty, sc.rarity, ds.period)),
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

-- ------------------------------------------------ streak (no milestone) ----
-- Milestones now fire from snick_pass on every verified SNICK.
create or replace function public.snick_update_streak(p_couple_id text, p_date date)
returns void
language plpgsql security definer set search_path = public as $$
declare s public.couple_stats; streak int;
begin
  select * into s from public.couple_stats where couple_id = p_couple_id;
  if s is null then return; end if;
  if s.last_completed_date = p_date then return; end if;
  streak := case when s.last_completed_date = p_date - 1 then s.current_streak + 1 else 1 end;
  update public.couple_stats
  set current_streak = streak,
      longest_streak = greatest(streak, s.longest_streak),
      last_completed_date = p_date
  where couple_id = p_couple_id;
  perform public.emit('STREAK_UPDATED',
    jsonb_build_object('coupleId', p_couple_id, 'streak', streak));
end $$;

-- ------------------------------------------------ verified -> rewards ------
create or replace function public.snick_pass(
  p_submission_id text, p_method text, p_confidence real, p_actor uuid
) returns void
language plpgsql security definer set search_path = public as $$
declare sub record; srow record; st public.couple_stats;
        v_xp int; v_streak int := 0; v_bonus int := 0; v_total int;
        k int := 0; v_prev date; v_chance float8;
begin
  select * into sub from public.snick_submissions where id = p_submission_id;
  if sub is null or sub.status = 'VERIFIED' then return; end if;

  insert into public.verification_events
    (submission_id, method, result, confidence, actor_user_id)
  values (p_submission_id, p_method, 'PASS', p_confidence, p_actor);
  update public.snick_submissions set status = 'VERIFIED' where id = p_submission_id;
  update public.daily_snicks set state = 'VERIFIED' where id = sub.daily_snick_id;

  select ds.*, sc.difficulty, sc.rarity, sc.category, sc.variable_reward,
         public.pillar_of(sc.pillar, sc.category) as pil
  into srow
  from public.daily_snicks ds join public.snick_catalog sc on sc.id = ds.catalog_id
  where ds.id = sub.daily_snick_id;
  v_xp := coalesce(srow.xp, public.snick_xp_for(srow.difficulty, srow.rarity, srow.period));

  -- streak bonus (sheet: +1/day cap 15, +5/week cap 25, +10/month cap 30)
  if srow.period = 'DAY' then
    select * into st from public.couple_stats where couple_id = sub.couple_id;
    if st.last_completed_date = srow.local_date then
      v_streak := least(15, greatest(0, st.current_streak - 1));
    elsif st.last_completed_date = srow.local_date - 1 then
      v_streak := least(15, st.current_streak);
    end if;
  elsif srow.period = 'WEEK' then
    v_prev := srow.local_date - 7;
    while k < 5 and exists (select 1 from public.daily_snicks
        where couple_id = sub.couple_id and period = 'WEEK'
          and local_date = v_prev and state = 'VERIFIED') loop
      k := k + 1; v_prev := v_prev - 7;
    end loop;
    v_streak := least(25, k * 5);
  else
    v_prev := (srow.local_date - interval '1 month')::date;
    while k < 3 and exists (select 1 from public.daily_snicks
        where couple_id = sub.couple_id and period = 'MONTH'
          and local_date = v_prev and state = 'VERIFIED') loop
      k := k + 1; v_prev := (v_prev - interval '1 month')::date;
    end loop;
    v_streak := least(30, k * 10);
  end if;

  perform public.emit('SNICK_VERIFIED', jsonb_build_object(
    'coupleId', sub.couple_id, 'userId', sub.user_id,
    'snickId', sub.daily_snick_id, 'submissionId', p_submission_id,
    'xp', v_xp, 'streakBonus', v_streak, 'category', srow.category,
    'pillar', srow.pil, 'rarity', srow.rarity, 'legendary', srow.legendary,
    'period', srow.period, 'localDate', srow.local_date));

  perform public.snick_award_xp(sub.couple_id, sub.user_id, v_xp, 'snick_verified',
    'snick:' || sub.daily_snick_id);
  if v_streak > 0 then
    perform public.snick_award_xp(sub.couple_id, sub.user_id, v_streak, 'streak_bonus',
      'streak:' || sub.daily_snick_id);
  end if;

  -- Surprise Bonus (Craving Machine 1.2)
  v_chance := case when srow.variable_reward then 1.0 / 6 else 1.0 / 8 end;
  if random() < v_chance then
    v_bonus := least(50, greatest(10, v_xp));
    perform public.snick_award_xp(sub.couple_id, sub.user_id, v_bonus,
      'surprise_bonus', 'bonus:' || sub.daily_snick_id);
    perform public.emit('SURPRISE_BONUS', jsonb_build_object(
      'coupleId', sub.couple_id, 'snickId', sub.daily_snick_id, 'amount', v_bonus));
    perform public.notify_push(sub.couple_id, null, 'SURPRISE_BONUS',
      jsonb_build_object('snickId', sub.daily_snick_id, 'amount', v_bonus));
  end if;

  update public.couple_stats
  set snicks_completed = snicks_completed + 1
  where couple_id = sub.couple_id
  returning snicks_completed into v_total;
  insert into public.category_progress (couple_id, category, completed)
  values (sub.couple_id, srow.category, 1)
  on conflict (couple_id, category)
  do update set completed = category_progress.completed + 1;

  -- Milestone Diamonds (Infinite Game 2.2)
  if v_total in (25, 50, 100, 250, 500, 1000) then
    perform public.emit('MILESTONE_REACHED', jsonb_build_object(
      'coupleId', sub.couple_id, 'milestone', v_total, 'snickId', sub.daily_snick_id));
    perform public.notify_push(sub.couple_id, null, 'MILESTONE',
      jsonb_build_object('milestone', v_total));
  end if;

  if srow.period = 'DAY' then
    perform public.snick_update_streak(sub.couple_id, srow.local_date);
  end if;

  perform public.notify_push(sub.couple_id,
    (select user_id from public.couple_members
     where couple_id = sub.couple_id and user_id <> sub.user_id limit 1),
    'SNICK_VERIFIED', jsonb_build_object('snickId', sub.daily_snick_id,
      'xp', v_xp + v_streak + v_bonus));
end $$;

-- Partner confirms -> returns everything the app needs to celebrate.
create or replace function public.snick_confirm(p_submission_id text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare sub record; ds record; v_before int; v_after int;
        v_base int; v_streak int; v_bonus int; v_ms int;
        l_before text; l_after text; v_myst_before boolean; v_myst_after boolean;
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

  select coalesce(total_xp, 0) into v_before from public.couple_stats where couple_id = sub.couple_id;
  v_before := coalesce(v_before, 0);
  select bool_or(window_start is not null) into v_myst_before from public.daily_snicks
  where couple_id = sub.couple_id and local_date = ds.local_date and period = 'DAY' and is_mystery;

  perform public.emit('PARTNER_CONFIRMED', jsonb_build_object(
    'coupleId', sub.couple_id, 'userId', auth.uid(), 'submissionId', p_submission_id));
  perform public.snick_pass(p_submission_id, 'partner', 1.0, auth.uid());
  perform public.notify_push(sub.couple_id, sub.user_id, 'SNICK_CONFIRMED',
    jsonb_build_object('snickId', sub.daily_snick_id));
  if ds.period = 'DAY' then perform public.snick_maybe_unlock_mystery(); end if;

  select coalesce(total_xp, 0) into v_after from public.couple_stats where couple_id = sub.couple_id;
  select coalesce(sum(amount) filter (where reason = 'snick_verified'), 0),
         coalesce(sum(amount) filter (where reason = 'streak_bonus'), 0),
         coalesce(sum(amount) filter (where reason = 'surprise_bonus'), 0)
  into v_base, v_streak, v_bonus
  from public.xp_transactions
  where idempotency_key in ('snick:' || sub.daily_snick_id, 'streak:' || sub.daily_snick_id,
                            'bonus:' || sub.daily_snick_id);
  select (e.payload->>'milestone')::int into v_ms from public.events e
  where e.couple_id = sub.couple_id and e.type = 'MILESTONE_REACHED'
    and e.payload->>'snickId' = sub.daily_snick_id
  limit 1;
  l_before := public.xp_level_for(v_before)->>'name';
  l_after := public.xp_level_for(coalesce(v_after, 0))->>'name';
  select bool_or(window_start is not null) into v_myst_after from public.daily_snicks
  where couple_id = sub.couple_id and local_date = ds.local_date and period = 'DAY' and is_mystery;

  return jsonb_build_object('status', 'VERIFIED',
    'xp', v_base, 'streakBonus', v_streak, 'bonus', v_bonus,
    'milestone', v_ms,
    'levelUp', case when l_after <> l_before then l_after end,
    'mysteryUnlocked', coalesce(v_myst_after, false) and not coalesce(v_myst_before, false));
end $$;

-- ------------------------------------------------ pillar progress ----------
-- Counts only - gameplay progress, never a relationship "score".
create or replace function public.pillar_progress() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); items jsonb; v_focus text;
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  with done as (
    select public.pillar_of(c.pillar, c.category) as p, count(*) as n
    from public.daily_snicks ds join public.snick_catalog c on c.id = ds.catalog_id
    where ds.couple_id = v_cid and ds.state = 'VERIFIED'
    group by 1
  )
  select jsonb_agg(jsonb_build_object('pillar', p.k, 'done', coalesce(d.n, 0)) order by p.o)
  into items
  from (values ('communication', 1), ('emotional', 2), ('efforts', 3), ('trust', 4)) p(k, o)
  left join done d on d.p = p.k;

  select s.pillar into v_focus from public.couple_pillar_scores s
  where s.couple_id = v_cid and s.cadence = 'DAY' and s.score < 49.9
  order by s.score asc limit 1;
  return jsonb_build_object('pillars', items, 'focus', v_focus);
end $$;

-- ------------------------------------------------ life stage ---------------
create or replace function public.couple_set_life_stages(p_stages text[]) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cid text := public.my_couple_id(); v text[];
begin
  if v_cid is null then raise exception 'no_active_couple'; end if;
  select coalesce(array_agg(distinct x), '{}') into v
  from unnest(coalesce(p_stages, '{}')) x where x in ('LD', 'LT', 'NJ');
  update public.couples set life_stages = v where id = v_cid;
  perform public.emit('LIFE_STAGE_UPDATED', jsonb_build_object('coupleId', v_cid, 'stages', v));
  return jsonb_build_object('lifeStages', v);
end $$;

-- ------------------------------------------------ terms acceptance ---------
create or replace function public.terms_accept(p_version text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'missing_token'; end if;
  if coalesce(length(trim(p_version)), 0) = 0 then raise exception 'bad_version'; end if;
  update public.users
  set terms_version = trim(p_version), age_confirmed = true, consent_accepted_at = now()
  where id = auth.uid();
  perform public.emit('TERMS_ACCEPTED', jsonb_build_object(
    'userId', auth.uid(), 'version', trim(p_version)));
  return jsonb_build_object('termsVersion', trim(p_version));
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
      'relationshipStatus', u.relationship_status, 'role', u.role,
      'termsVersion', u.terms_version, 'ageConfirmed', u.age_confirmed),
    'couple', case when c is null then null
              else jsonb_build_object('id', c.id, 'state', c.state,
                     'nickname', c.nickname,
                     'leagueVisibility', c.league_visibility,
                     'avatar', c.avatar, 'city', c.city,
                     'lifeStages', c.life_stages) end
  );
end $$;

-- ------------------------------------------------ analytics ----------------
create or replace function public.track(p_name text, p_props jsonb default '{}'::jsonb)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return; end if;
  if p_name !~ '^[a-z][a-z0-9_.]{1,63}$' then return; end if;
  if length(coalesce(p_props, '{}'::jsonb)::text) > 2000 then p_props := '{}'::jsonb; end if;
  if (select count(*) from public.analytics_events
      where user_id = auth.uid() and created_at > now() - interval '1 hour') > 400 then
    return;                                   -- simple rate limit
  end if;
  insert into public.analytics_events (name, user_id, couple_id, props)
  values (p_name, auth.uid(), public.my_couple_id(), coalesce(p_props, '{}'::jsonb));
end $$;

-- ------------------------------------------------ privileges ---------------
revoke execute on function
  public.pillar_scores_fold(text, text, date),
  public.snick_pick_v25(text, text, int, text[], int)
from public, anon, authenticated;

revoke execute on function
  public.pillar_progress(), public.couple_set_life_stages(text[]),
  public.terms_accept(text), public.track(text, jsonb)
from public, anon;
grant execute on function
  public.pillar_progress(), public.couple_set_life_stages(text[]),
  public.terms_accept(text), public.track(text, jsonb)
to authenticated;

notify pgrst, 'reload schema';

commit;
