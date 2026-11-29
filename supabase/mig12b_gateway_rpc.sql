-- ============================================================================
-- Migration 12b: The gateway dispatcher — one RPC, every Flutter action.
-- Responses mirror the FastAPI contract: {ok, data:{...}} or {ok:false,error}.
-- ============================================================================

create or replace function public.fl_gateway(p_body jsonb default '{}'::jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_action text := lower(trim(coalesce(p_body->>'action', '')));
  v_cid text := public.my_couple_id();
  v_uid uuid := auth.uid();
  r record;
  j jsonb;
  j2 jsonb;
  v_date date;
  v_err text;

begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated', 'status', 401);
  end if;

  begin
    case v_action

  -- ======== USERS / SESSION ========
  when 'users.me' then
    return jsonb_build_object('ok', true, 'data', public.fl_user_map());

  when 'users.settings' then
    update public.users
    set settings = coalesce(settings, '{}'::jsonb) || coalesce(p_body->'update', '{}'::jsonb)
    where id = v_uid;
    return jsonb_build_object('ok', true, 'data', public.fl_user_map());

  when 'analytics.track' then
    insert into public.analytics_events (name, user_id, couple_id, props)
    values (coalesce(p_body->>'kind', 'UNKNOWN'), v_uid, v_cid,
            coalesce(p_body->'props', '{}'::jsonb));
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  -- ======== COUPLES ========
  when 'couples.me' then
    if v_cid is null then
      return jsonb_build_object('ok', true, 'data', jsonb_build_object('state', 'NONE'));
    end if;
    return jsonb_build_object('ok', true, 'data',
      public.fl_user_map() || public.fl_progression());

  when 'couples.invite' then
    j := public.couple_invite(null);
    return jsonb_build_object('ok', true, 'data',
      jsonb_build_object('invite_code', j->>'code', 'state', 'PENDING'));

  when 'couples.accept' then
    j := public.couple_join(p_body->>'code');
    return jsonb_build_object('ok', true, 'data', j);

  -- ======== SNICKS ========
  when 'snicks.categories' then
    return jsonb_build_object(
      'ok', true,
      'data', jsonb_build_object(
        'categories',
        [
          jsonb_build_object('emoji', '❤️', 'name', 'Love'),
          jsonb_build_object('emoji', '🎉', 'name', 'Fun'),
          jsonb_build_object('emoji', '💬', 'name', 'Talk'),
          jsonb_build_object('emoji', '🧘', 'name', 'Calm'),
          jsonb_build_object('emoji', '🌱', 'name', 'Grow'),
          jsonb_build_object('emoji', '🪞', 'name', 'Reflect'),
          jsonb_build_object('emoji', '🤝', 'name', 'Team')
        ]
      )
    );
  when 'snicks.today' then
    if v_cid is null then
      return jsonb_build_object('ok', false, 'error', 'no_active_couple', 'status', 400);
    end if;
    perform public.snick_ensure_day();
    perform public.snick_maybe_unlock_mystery();
    select (now() + (cx.tz_offset || ' minutes')::interval)::date into v_date
      from public.couples cx where cx.id = v_cid;
    select coalesce(jsonb_agg(x order by x.slot), '[]') into j
    from (
      select ds.slot_index as slot,
        ds.id,
        ds.is_mystery as is_mystery,
        (ds.is_mystery and ds.window_start is not null) as revealed,
        public.snick_state(ds.state, ds.is_mystery, ds.window_start, ds.window_end) as state,
        public.snick_state(ds.state, ds.is_mystery, ds.window_start, ds.window_end) as display_state,
        case ds.slot_index when 3 then 'MYSTERY' else 'NORMAL' end as kind,
        ds.slot_index as slot_number,
        extract(epoch from ds.window_start) * 1000 as window_start,
        extract(epoch from ds.window_end) * 1000 as window_end,
        greatest(0, extract(epoch from (ds.window_end - now()))::int) as seconds_remaining,
        case when ds.window_start > now()
          then extract(epoch from (ds.window_start - now()))::int else 0 end as seconds_until_open,
        case when ds.is_mystery and ds.window_start is null
          then 'Teenon Snicks poore karo, phir ye khulega.' else sc.prompt end as description,
        case when ds.is_mystery and ds.window_start is null
          then null else sc.title end as title,
        sc.category,
        sc.difficulty,
        sc.verification as verification_type,
        case when ds.is_mystery and ds.window_start is null
          then null else sc.rarity end as rarity,
        public.snick_xp(sc.difficulty, sc.rarity) as xp,
        (select count(*) from public.snick_submissions sub
          where sub.daily_snick_id = ds.id) as submissions
      from public.daily_snicks ds
      join public.snick_catalog sc on sc.id = ds.catalog_id
      where ds.couple_id = v_cid and ds.local_date = v_date
    ) x;
    return jsonb_build_object('ok', true, 'data',
      jsonb_build_object('date', v_date, 'snicks', coalesce(j, '[]'::jsonb)));

  when 'snicks.detail' then
    select ds.*, sc.title as sc_title, sc.prompt as sc_prompt, sc.category,
           sc.difficulty, sc.verification as sc_verification, sc.rarity as sc_rarity
      into r
    from public.daily_snicks ds
    join public.snick_catalog sc on sc.id = ds.catalog_id
    where ds.id = p_body->>'id' and ds.couple_id = v_cid;
    if r is null then
      return jsonb_build_object('ok', false, 'error', 'not_found', 'status', 404);
    end if;
    select coalesce(jsonb_agg(x), null) into j
    from (
      select jsonb_build_object(
        'id', sub.id, 'is_me', sub.user_id = v_uid, 'status', sub.status,
        'text', sub.text, 'media_id', sub.media_id,
        'created_at', extract(epoch from sub.created_at) * 1000
      ) as s
      from public.snick_submissions sub
      where sub.daily_snick_id = r.id
      order by sub.created_at desc limit 1
    ) q;
    return jsonb_build_object('ok', true, 'data', jsonb_build_object(
      'id', r.id,
      'slot_number', r.slot_index,
      'title', case when r.is_mystery and r.window_start is null then null else r.sc_title end,
      'description', r.sc_prompt,
      'category', r.category,
      'verification_type', r.sc_verification,
      'is_mystery', r.is_mystery,
      'revealed', (r.is_mystery and r.window_start is not null),
      'state', public.snick_state(r.state, r.is_mystery, r.window_start, r.window_end),
      'display_state', public.snick_state(r.state, r.is_mystery, r.window_start, r.window_end),
      'window_start', extract(epoch from r.window_start) * 1000,
      'window_end', extract(epoch from r.window_end) * 1000,
      'seconds_remaining', greatest(0, extract(epoch from (r.window_end - now()))::int),
      'xp', public.snick_xp(r.difficulty, r.rarity),
      'submission', case when j is null then null else j->'s' end
    ));

  when 'snicks.submit' then
    if coalesce(p_body->>'media_id', '') <> '' then
      return jsonb_build_object('ok', true, 'data',
        jsonb_strip_nulls(public.snick_submit(p_body->>'id', p_body->>'text', p_body->>'media_id'))
        || jsonb_build_object('state', 'VERIFIED'));
    else
      return jsonb_build_object('ok', true, 'data',
        jsonb_strip_nulls(public.snick_submit(p_body->>'id', p_body->>'text', null))
        || jsonb_build_object('state', 'VERIFIED'));
    end if;

  when 'snicks.reveal' then
    -- mystery window already opened by unlock logic; reveal is client-side only
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  when 'snicks.start' then
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  when 'snicks.skip' then
    update public.daily_snicks set state = 'FAILED'
    where id = p_body->>'id' and couple_id = v_cid
      and state in ('PENDING','SUBMITTED');
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  when 'snicks.ask_partner' then
    update public.daily_snicks set window_end = greatest(window_end, now() + interval '30 minutes')
    where id = p_body->>'id' and couple_id = v_cid;
    perform public.notify_push(v_cid,
      (select user_id from public.couple_members
       where couple_id = v_cid and user_id <> v_uid limit 1),
      'ASK_PARTNER', jsonb_build_object('snickId', p_body->>'id'));
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  when 'snicks.confirm' then
    j := public.snick_confirm(p_body->>'submission_id');
    return jsonb_build_object('ok', true, 'data', j);

  -- ======== CHAT ========
  when 'chat.send' then
    if v_cid is null then
      return jsonb_build_object('ok', false, 'error', 'no_active_couple', 'status', 400);
    end if;
    j := public.chat_send(p_body->>'ciphertext', p_body->>'nonce',
          coalesce(p_body->>'kind', 'text'), p_body->>'media_id', null,
          (p_body->>'ttl_seconds')::int);
    update public.messages set sender_public_key = p_body->>'sender_public_key'
    where id = j->>'id';
    return jsonb_build_object('ok', true, 'data', jsonb_build_object(
      'id', j->>'id',
      'created_at', j->'createdAt',
      'expires_at', j->'expiresAt'));

  when 'chat.list' then
    if v_cid is null then
      return jsonb_build_object('ok', false, 'error', 'no_active_couple', 'status', 400);
    end if;
    delete from public.messages
    where couple_id = v_cid and expires_at is not null and expires_at < now();
    select coalesce(jsonb_agg(x order by x.at), '[]') into j
    from (
      select jsonb_build_object(
        'id', m.id,
        'mine', m.sender_id = v_uid,
        'body', m.ciphertext,
        'nonce', m.nonce,
        'kind', m.kind,
        'media_id', m.media_id,
        'sender_public_key', m.sender_public_key,
        'is_encrypted', true,
        'created_at', extract(epoch from m.created_at) * 1000,
        'expires_at', extract(epoch from m.expires_at) * 1000,
        'read', m.read_at is not null
      ) as o, m.created_at as at
      from public.messages m
      where m.couple_id = v_cid
        and extract(epoch from m.created_at) * 1000 > coalesce((p_body->>'since')::bigint, 0)
    ) x;
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('messages', coalesce(j, '[]'::jsonb)));

  when 'chat.mark_read' then
    perform public.chat_mark_read();
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  when 'chat.keys.put' then
    perform public.key_put(p_body->>'public_key');
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  when 'chat.keys.partner' then
    if v_cid is null then
      return jsonb_build_object('ok', true, 'data', jsonb_build_object('keys', '[]'::jsonb));
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'user_id', k.user_id, 'public_key', k.public_key, 'algorithm', 'x25519-hkdf-aes256gcm-v2'
    )), '[]') into j
    from public.e2ee_keys k
    where k.couple_id = v_cid and k.user_id <> v_uid;
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('keys', coalesce(j, '[]'::jsonb)));

  -- ======== MEMORIES ========
  when 'memories.list' then
    if v_cid is null then
      return jsonb_build_object('ok', false, 'error', 'no_active_couple', 'status', 400);
    end if;
    j := public.memories_list();
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('memories', j->'items'));

  when 'memories.create' then
    j := public.memory_create(p_body->>'title', p_body->>'note',
      (p_body->>'happened_on')::date, coalesce(p_body->'media_ids', '[]'::jsonb));
    return jsonb_build_object('ok', true, 'data', j);

  when 'memories.delete' then
    perform public.memory_delete(p_body->>'id');
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  -- ======== CALENDAR ========
  when 'calendar.list' then
    if v_cid is null then
      return jsonb_build_object('ok', false, 'error', 'no_active_couple', 'status', 400);
    end if;
    j := public.calendar_list();
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('events', j->'items'));

  when 'calendar.create' then
    j := public.calendar_create(p_body->>'title', (p_body->>'event_date')::date,
      coalesce(p_body->>'kind', 'date'),
      coalesce((p_body->>'recurs_yearly')::boolean, false),
      coalesce((p_body->>'remind_days_before')::int, 1));
    return jsonb_build_object('ok', true, 'data', j);

  when 'calendar.delete' then
    perform public.calendar_delete(p_body->>'id');
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  -- ======== NOTIFICATIONS ========
  when 'notifications.list' then
    if v_cid is null then
      return jsonb_build_object('ok', true, 'data',
        jsonb_build_object('notifications', '[]'::jsonb, 'unread', 0));
    end if;
    j := public.notifications_list();
    select count(*) into r from public.notifications
    where couple_id = v_cid and not read and (user_id is null or user_id = v_uid);
    return jsonb_build_object('ok', true, 'data', jsonb_build_object(
      'notifications', j->'items', 'unread', r.count));

  when 'notifications.read' then
    perform public.notifications_mark_read();
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  when 'notifications.preferences' then
    select coalesce(jsonb_object_agg(kv.key, kv.value), '{}'::jsonb) into j
    from public.users u, jsonb_each_text(coalesce(u.settings, '{}'::jsonb)) kv
    where u.id = v_uid and kv.key like 'notif_%';
    if p_body ? 'update' then
      update public.users
      set settings = coalesce(settings, '{}'::jsonb) || (p_body->'update')
      where id = v_uid;
    end if;
    return jsonb_build_object('ok', true, 'data',
      jsonb_build_object('preferences', coalesce(j, '{}'::jsonb)));

  when 'push.token' then
    update public.users
    set settings = coalesce(settings, '{}'::jsonb)
      || jsonb_build_object('push_token', p_body->>'token')
    where id = v_uid;
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  -- ======== COMMUNITY ========
  when 'community.posts' then
    if v_cid is null then
      return jsonb_build_object('ok', false, 'error', 'no_active_couple', 'status', 400);
    end if;
    j := public.community_feed();
    select coalesce(jsonb_agg(y), '[]') into j2 from (
      select jsonb_build_object(
        'id', p->>'id',
        'body', p->>'body',
        'created_at', p->'created_at',
        'is_me', p->'isMine',
        'couple_nickname', (select string_agg(u.name, ' & ')
          from public.couple_members m
          join public.users u on u.id = m.user_id
          where m.couple_id = (p->>'couple_id')),
        'likes', coalesce((select sum((rx->>'n')::int) from jsonb_array_elements(p->'reactions') rx), 0),
        'liked', coalesce(p->>'myReaction', '') <> ''
      ) as o
      from jsonb_array_elements(j->'items') p
    ) y;
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('posts', coalesce(j2, '[]'::jsonb)));

  when 'community.create' then
    j := public.community_post_create(p_body->>'body', coalesce(p_body->>'visibility', 'COMMUNITY'), null);
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('id', j->>'id'));

  when 'community.like' then
    select * into r from public.post_reactions
    where post_id = p_body->>'id' and user_id = v_uid;
    if r is null then
      perform public.community_post_react(p_body->>'id', '❤️');
    else
      perform public.community_post_react(p_body->>'id', null);
    end if;
    return jsonb_build_object('ok', true, 'data', jsonb_build_object('ok', true));

  -- ======== LEADERBOARD / PROGRESSION / STORY ========
  when 'leaderboard' then
    select coalesce(jsonb_agg(y order by y.xp desc), '[]') into j
    from (
      select jsonb_build_object(
        'rank', row_number() over (order by s.total_xp desc),
        'name', (select string_agg(u.name, ' & ')
          from public.couple_members m
          join public.users u on u.id = m.user_id
          where m.couple_id = s.couple_id),
        'xp', s.total_xp,
        'streak', s.current_streak,
        'completed', s.snicks_completed,
        'is_me', s.couple_id = v_cid
      ) as o, s.total_xp as xp
      from public.couple_stats s
      where s.snicks_completed > 0
      limit 50
    ) y;
    select to_jsonb(coalesce(max(n.rank), 0)) into j2 from (
      select row_number() over (order by total_xp desc) as rank, couple_id, total_xp
      from public.couple_stats where snicks_completed > 0
    ) n where n.couple_id = v_cid;
    return jsonb_build_object('ok', true, 'data', jsonb_build_object(
      'board', coalesce(j, '[]'::jsonb), 'my_rank', j2));

  when 'progression' then
    return jsonb_build_object('ok', true, 'data', public.fl_progression());

  when 'diamonds' then
    return jsonb_build_object('ok', true, 'data', public.fl_diamonds());

  when 'story' then
    return jsonb_build_object('ok', true, 'data', public.fl_story());

  when 'story_card' then
    return jsonb_build_object('ok', true, 'data', public.fl_story_card());

  -- ======== EVENTS (polling fallback) ========
  when 'events.since' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'seq', e.seq, 'kind', e.type, 'payload', e.payload,
      'created_at', extract(epoch from e.created_at) * 1000
    ) order by e.seq), '[]') into j
    from (
      select * from public.events
      where (couple_id = v_cid or couple_id is null)
        and seq > coalesce((p_body->>'since')::bigint, 0)
      order by seq asc limit 100
    ) e;
    select coalesce(max(seq), 0) into j2 from public.events;
    return jsonb_build_object('ok', true, 'data', jsonb_build_object(
      'events', coalesce(j, '[]'::jsonb), 'last_seq', j2));

  -- ======== SEARCH ========
  when 'search' then
    j := public.search_all(p_body->>'q', coalesce(p_body->>'scope', 'all'));
    return jsonb_build_object('ok', true, 'data', j);

  else
    return jsonb_build_object('ok', false, 'error', 'unknown_action: ' || v_action, 'status', 404);
  end case;

  exception when others then
    v_err := SQLERRM;
    return jsonb_build_object('ok', false, 'error', v_err, 'status', 400);
  end;
end $$;

grant execute on function public.fl_gateway(jsonb) to authenticated;
