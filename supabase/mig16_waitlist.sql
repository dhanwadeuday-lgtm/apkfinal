-- ============================================================================
-- Migration 16: website couple waitlist (snickylink.com)
--   * waitlist table: first name, email, optional city, share code, partner link
--   * waitlist_join(...)   -> join (optionally through a partner's invite code)
--   * waitlist_status(code)-> linked? partner first name, place in line
--   * waitlist_stats()     -> public counters (people, couples)
-- The table is NOT readable from the website; only these functions are, and
-- they never return anyone's email. Run once in Supabase -> SQL Editor.
-- Safe to re-run.
-- ============================================================================
begin;

create table if not exists public.waitlist (
  id text primary key default public.gen_id('wl_'),
  email text not null,
  first_name text not null,
  city text,
  code text not null,
  partner_id text references public.waitlist(id) on delete set null,
  source text,
  consent_at timestamptz not null default now(),
  linked_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index if not exists waitlist_email_uq on public.waitlist (lower(email));
create unique index if not exists waitlist_code_uq on public.waitlist (code);
create index if not exists waitlist_created_idx on public.waitlist (created_at);
alter table public.waitlist enable row level security;   -- no policies: no direct access
revoke all on public.waitlist from anon, authenticated;

create or replace function public.waitlist_code() returns text
language plpgsql volatile as $$
declare abc text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; c text; i int;
begin
  loop
    c := '';
    for i in 1..6 loop
      c := c || substr(abc, 1 + floor(random() * length(abc))::int, 1);
    end loop;
    exit when not exists (select 1 from public.waitlist where code = c);
  end loop;
  return c;
end $$;

create or replace function public.waitlist_place(p_id text) returns int
language sql stable security definer set search_path = public as $$
  select count(*)::int from public.waitlist w
  where w.created_at <= (select created_at from public.waitlist where id = p_id)
$$;

create or replace function public.waitlist_join(
  p_email text, p_first_name text, p_city text default null,
  p_invite text default null, p_consent boolean default false, p_source text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
  v_name text := left(trim(regexp_replace(coalesce(p_first_name, ''), '\s+', ' ', 'g')), 40);
  v_city text := nullif(left(trim(coalesce(p_city, '')), 60), '');
  me public.waitlist;
  inviter public.waitlist;
begin
  if not coalesce(p_consent, false) then raise exception 'consent_required'; end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[a-z]{2,}$' or length(v_email) > 200 then
    raise exception 'bad_email';
  end if;
  if length(v_name) < 1 then raise exception 'name_required'; end if;
  -- crude flood guard for a public form
  if (select count(*) from public.waitlist where created_at > now() - interval '1 minute') > 40 then
    raise exception 'slow_down';
  end if;

  select * into me from public.waitlist where lower(email) = v_email;
  if me.id is not null then
    -- never hand out an existing person's code (someone could hijack the link)
    return jsonb_build_object('already', true);
  end if;

  insert into public.waitlist (email, first_name, city, code, source)
  values (v_email, v_name, v_city, public.waitlist_code(), left(p_source, 40))
  returning * into me;

  if nullif(trim(coalesce(p_invite, '')), '') is not null then
    select * into inviter from public.waitlist
    where code = upper(trim(p_invite)) and partner_id is null and id <> me.id
    for update;
    if inviter.id is not null then
      update public.waitlist set partner_id = me.id, linked_at = now() where id = inviter.id;
      update public.waitlist set partner_id = inviter.id, linked_at = now() where id = me.id;
    end if;
  end if;

  return jsonb_build_object(
    'already', false,
    'code', me.code,
    'place', public.waitlist_place(me.id),
    'linked', inviter.id is not null,
    'partner', case when inviter.id is not null then split_part(inviter.first_name, ' ', 1) end);
end $$;

-- Status for the person holding a code (their own link). First name only.
create or replace function public.waitlist_status(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me public.waitlist; p public.waitlist;
begin
  select * into me from public.waitlist where code = upper(trim(coalesce(p_code, '')));
  if me.id is null then return jsonb_build_object('found', false); end if;
  select * into p from public.waitlist where id = me.partner_id;
  return jsonb_build_object(
    'found', true,
    'name', split_part(me.first_name, ' ', 1),
    'place', public.waitlist_place(me.id),
    'linked', p.id is not null,
    'partner', case when p.id is not null then split_part(p.first_name, ' ', 1) end,
    'open', me.partner_id is null);
end $$;

create or replace function public.waitlist_stats() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'people', (select count(*) from public.waitlist),
    'couples', (select count(*) / 2 from public.waitlist where partner_id is not null))
$$;

revoke execute on function public.waitlist_code(), public.waitlist_place(text) from public, anon, authenticated;
revoke execute on function
  public.waitlist_join(text, text, text, text, boolean, text),
  public.waitlist_status(text), public.waitlist_stats()
from public;
grant execute on function
  public.waitlist_join(text, text, text, text, boolean, text),
  public.waitlist_status(text), public.waitlist_stats()
to anon, authenticated;

notify pgrst, 'reload schema';
commit;
