-- =====================================================================
-- Founders Nook – SFA Bicol · Supabase schema
-- Paste this whole file into Supabase → SQL Editor → New query → Run.
-- It is safe to run again: tables, functions and policies are replaced.
-- =====================================================================

-- ---------- 1. Tables ------------------------------------------------
-- Every collection is a table of (id, data jsonb). The app keeps its
-- records as JSON; the security rules below read the fields they need.
do $$
declare t text;
begin
  foreach t in array array['chapters','profiles','startups','roles','applications','posts',
                           'submissions','traction','documents','notifications','audit_log','app_settings']
  loop
    execute format('create table if not exists public.%I (
        id text primary key,
        data jsonb not null default ''{}''::jsonb,
        updated_at timestamptz not null default now())', t);
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;

-- Private contact details live apart from public profiles.
create table if not exists public.contacts (
  id text primary key,            -- same id as the profile (the auth user id)
  email text,
  phone text,
  student_no text,
  updated_at timestamptz not null default now()
);
alter table public.contacts enable row level security;

grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to anon, authenticated;

-- ---------- 2. Helper functions --------------------------------------
create or replace function public.me() returns text
language sql stable as $$ select auth.uid()::text $$;

create or replace function public.is_active() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select data->>'status' = 'active' from profiles where id = auth.uid()::text), false)
$$;

create or replace function public.is_regional() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles
                 where id = auth.uid()::text
                   and data->>'status' = 'active'
                   and data->>'role' in ('radviser','rpres'))
$$;

create or replace function public.is_officer_of(ch text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_regional() or exists (
    select 1 from profiles
    where id = auth.uid()::text
      and data->>'status' = 'active'
      and data->>'role' in ('adviser','president')
      and data->>'ch' = ch)
$$;

create or replace function public.startup_ch(sid text) returns text
language sql stable security definer set search_path = public as $$
  select data->>'ch' from startups where id = sid
$$;

create or replace function public.post_scope(pid text) returns text
language sql stable security definer set search_path = public as $$
  select data->>'scope' from posts where id = pid
$$;

create or replace function public.is_member_of(sid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from startups where id = sid and (data->'members') ? auth.uid()::text)
$$;

create or replace function public.is_manager_of(sid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from startups
                 where id = sid
                   and (data->>'founder' = auth.uid()::text or (data->'managers') ? auth.uid()::text))
$$;

-- ---------- 3. Guard trigger (who may change which fields) -----------
create or replace function public.guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  uid text := auth.uid()::text;
  off boolean;
begin
  new.updated_at := now();
  if uid is null then return new; end if;        -- SQL editor / service role

  if tg_table_name = 'profiles' then
    off := public.is_officer_of(coalesce(old.data->>'ch', new.data->>'ch'));
    if tg_op = 'INSERT' and not off then
      if new.id <> uid then raise exception 'You can only create your own profile'; end if;
      if coalesce(new.data->>'role','') not in ('seeker','member','founder') then
        raise exception 'That role must be assigned by an officer'; end if;
      new.data := new.data || '{"status":"pending"}'::jsonb;
    elsif tg_op = 'UPDATE' and not off then
      if (new.data->>'status') is distinct from (old.data->>'status')
         and not (old.data->>'status' = 'renewal' and new.data->>'status' = 'pending') then
        raise exception 'Only chapter officers can change membership status'; end if;
      if (new.data->>'ch') is distinct from (old.data->>'ch') then
        raise exception 'Only the Regional Council can transfer chapters'; end if;
      if (new.data->>'role') is distinct from (old.data->>'role')
         and ((new.data->>'role') not in ('seeker','member','founder')
              or (old.data->>'role') not in ('seeker','member','founder')) then
        raise exception 'Only officers can change officer roles'; end if;
    end if;
    if off and not public.is_regional() and tg_op = 'UPDATE' then
      if (new.data->>'role') in ('radviser','rpres') and (new.data->>'role') is distinct from (old.data->>'role') then
        raise exception 'Only the Regional Council can assign regional roles'; end if;
      if (new.data->>'ch') is distinct from (old.data->>'ch') then
        raise exception 'Only the Regional Council can transfer chapters'; end if;
    end if;

  elsif tg_table_name = 'startups' then
    off := public.is_officer_of(coalesce(old.data->>'ch', new.data->>'ch'));
    if not off then
      if tg_op = 'INSERT' then
        new.data := new.data || '{"status":"pending","badges":[]}'::jsonb;
      elsif (new.data->'status') is distinct from (old.data->'status')
         or (new.data->'badges') is distinct from (old.data->'badges')
         or (new.data->>'ch') is distinct from (old.data->>'ch') then
        raise exception 'Only chapter officers can change approval, awards or chapter';
      end if;
    end if;

  elsif tg_table_name = 'posts' then
    if tg_op = 'UPDATE' and not public.is_officer_of(old.data->>'scope') then
      if (new.data - 'rsvps' - 'regs') is distinct from (old.data - 'rsvps' - 'regs') then
        raise exception 'Only officers can edit posts'; end if;
    end if;

  elsif tg_table_name = 'traction' then
    if not public.is_officer_of(public.startup_ch(new.data->>'sid')) then
      if tg_op = 'INSERT' then
        new.data := new.data || '{"status":"pending"}'::jsonb;
      elsif (new.data->>'status') is distinct from (old.data->>'status') and new.data->>'status' <> 'pending' then
        raise exception 'Only chapter officers can verify traction';
      end if;
    end if;

  elsif tg_table_name = 'applications' then
    if tg_op = 'UPDATE'
       and not (public.is_manager_of(old.data->>'sid') or public.is_officer_of(public.startup_ch(old.data->>'sid'))) then
      if (new.data->>'status') is distinct from (old.data->>'status') and new.data->>'status' <> 'Withdrawn' then
        raise exception 'Only the startup can move an application'; end if;
    end if;

  elsif tg_table_name = 'submissions' then
    if not public.is_officer_of(public.post_scope(new.data->>'pid'))
       and coalesce(new.data->>'status','Submitted') <> 'Submitted' then
      raise exception 'Only officers can review submissions';
    end if;
  end if;
  return new;
end $$;

do $$
declare t text;
begin
  foreach t in array array['chapters','profiles','startups','roles','applications','posts','submissions',
                           'traction','documents','notifications','audit_log','app_settings','contacts']
  loop
    execute format('drop trigger if exists guard on public.%I', t);
    execute format('create trigger guard before insert or update on public.%I for each row execute function public.guard()', t);
  end loop;
end $$;

-- ---------- 4. Row Level Security policies ---------------------------
do $$
declare r record;
begin
  for r in select policyname, tablename from pg_policies where schemaname = 'public' loop
    execute format('drop policy if exists %I on public.%I', r.policyname, r.tablename);
  end loop;
end $$;

-- chapters: everyone reads; Regional Council manages; chapter officers edit their own chapter
create policy fn_read   on public.chapters for select using (true);
create policy fn_add    on public.chapters for insert with check (public.is_regional());
create policy fn_edit   on public.chapters for update using (public.is_officer_of(id)) with check (public.is_officer_of(id));
create policy fn_remove on public.chapters for delete using (public.is_regional());

-- profiles: names and roles are visible; contact details are in "contacts"
create policy fn_read   on public.profiles for select using (true);
create policy fn_add    on public.profiles for insert with check (id = public.me() or public.is_officer_of(data->>'ch'));
create policy fn_edit   on public.profiles for update
  using (id = public.me() or public.is_officer_of(data->>'ch'))
  with check (id = public.me() or public.is_officer_of(data->>'ch'));
create policy fn_remove on public.profiles for delete using (public.is_officer_of(data->>'ch') or public.is_regional());

-- contacts: only the person and their chapter officers
create policy fn_read on public.contacts for select
  using (id = public.me() or public.is_officer_of((select p.data->>'ch' from public.profiles p where p.id = contacts.id)));
create policy fn_add  on public.contacts for insert
  with check (id = public.me() or public.is_officer_of((select p.data->>'ch' from public.profiles p where p.id = contacts.id)));
create policy fn_edit on public.contacts for update
  using (id = public.me() or public.is_officer_of((select p.data->>'ch' from public.profiles p where p.id = contacts.id)));
create policy fn_remove on public.contacts for delete using (public.is_regional());

-- startups: approved ones are public; pending ones only for their team and officers
create policy fn_read on public.startups for select
  using (data->>'status' = 'active' or data->>'founder' = public.me() or public.is_member_of(id) or public.is_officer_of(data->>'ch'));
create policy fn_add  on public.startups for insert
  with check (public.is_active() and (data->>'founder' = public.me() or public.is_officer_of(data->>'ch')));
create policy fn_edit on public.startups for update
  using (public.is_manager_of(id) or public.is_officer_of(data->>'ch'))
  with check (public.is_manager_of(id) or public.is_officer_of(data->>'ch'));
create policy fn_remove on public.startups for delete using (public.is_officer_of(data->>'ch'));

-- open roles
create policy fn_read  on public.roles for select using (true);
create policy fn_write on public.roles for all
  using (public.is_manager_of(data->>'sid') or public.is_officer_of(public.startup_ch(data->>'sid')))
  with check (public.is_manager_of(data->>'sid') or public.is_officer_of(public.startup_ch(data->>'sid')));

-- applications: the applicant, the startup's managers and its chapter officers
create policy fn_read on public.applications for select
  using (data->>'uid' = public.me() or public.is_manager_of(data->>'sid') or public.is_officer_of(public.startup_ch(data->>'sid')));
create policy fn_add  on public.applications for insert with check (data->>'uid' = public.me() and public.is_active());
create policy fn_edit on public.applications for update
  using (data->>'uid' = public.me() or public.is_manager_of(data->>'sid') or public.is_officer_of(public.startup_ch(data->>'sid')));
create policy fn_remove on public.applications for delete using (public.is_officer_of(public.startup_ch(data->>'sid')) or public.is_regional());

-- posts: everyone reads; officers post for their chapter, the Regional Council for the region.
-- Signed-in members may update a post only to RSVP or register (enforced by the guard trigger).
create policy fn_read on public.posts for select using (true);
create policy fn_add  on public.posts for insert
  with check (case when data->>'scope' = 'regional' then public.is_regional() else public.is_officer_of(data->>'scope') end);
create policy fn_edit on public.posts for update using (public.is_active()) with check (public.is_active());
create policy fn_remove on public.posts for delete
  using (case when data->>'scope' = 'regional' then public.is_regional() else public.is_officer_of(data->>'scope') end);

-- competition submissions: the entrant team and the officers who posted the competition
create policy fn_read on public.submissions for select
  using (data->>'by' = public.me() or data->>'key' = public.me() or public.is_member_of(data->>'key')
         or public.is_officer_of(public.post_scope(data->>'pid')));
create policy fn_add  on public.submissions for insert with check (data->>'by' = public.me() and public.is_active());
create policy fn_edit on public.submissions for update
  using (data->>'by' = public.me() or public.is_manager_of(data->>'key') or public.is_officer_of(public.post_scope(data->>'pid')));
create policy fn_remove on public.submissions for delete
  using (data->>'by' = public.me() or public.is_manager_of(data->>'key') or public.is_officer_of(public.post_scope(data->>'pid')));

-- traction: readable so the leaderboard can be scored; startups submit, officers verify
create policy fn_read on public.traction for select using (true);
create policy fn_add  on public.traction for insert with check (public.is_manager_of(data->>'sid'));
create policy fn_edit on public.traction for update
  using (public.is_manager_of(data->>'sid') or public.is_officer_of(public.startup_ch(data->>'sid')));
create policy fn_remove on public.traction for delete using (public.is_officer_of(public.startup_ch(data->>'sid')));

-- documents: public ones for everyone; private ones for the team, its chapter officers and the Regional Council
create policy fn_read  on public.documents for select
  using (data->>'vis' = 'public' or public.is_member_of(data->>'sid') or public.is_officer_of(public.startup_ch(data->>'sid')));
create policy fn_write on public.documents for all
  using (public.is_member_of(data->>'sid') or public.is_officer_of(public.startup_ch(data->>'sid')))
  with check (public.is_member_of(data->>'sid') or public.is_officer_of(public.startup_ch(data->>'sid')));

-- notifications: each person sees their own plus announcements to everyone ("*")
create policy fn_read   on public.notifications for select using (data->>'u' in (public.me(), '*') or public.is_regional());
create policy fn_add    on public.notifications for insert with check (auth.uid() is not null);
create policy fn_edit   on public.notifications for update using (data->>'u' = public.me() or public.is_regional());
create policy fn_remove on public.notifications for delete using (data->>'u' = public.me() or public.is_regional());

-- audit log: anyone signed in can add, only the Regional Council reads or clears it
create policy fn_read   on public.audit_log for select using (public.is_regional());
create policy fn_add    on public.audit_log for insert with check (auth.uid() is not null);
create policy fn_remove on public.audit_log for delete using (public.is_regional());

-- app settings (weights, school years, officer terms): everyone reads, Regional Council writes
create policy fn_read  on public.app_settings for select using (true);
create policy fn_write on public.app_settings for all using (public.is_regional()) with check (public.is_regional());

-- ---------- 5. Realtime (live updates for everyone) ------------------
do $$
declare t text;
begin
  foreach t in array array['chapters','profiles','startups','roles','applications','posts','submissions',
                           'traction','documents','notifications','audit_log','app_settings']
  loop
    begin
      execute format('alter publication supabase_realtime add table public.%I', t);
    exception when duplicate_object then null;
    end;
  end loop;
end $$;

-- ---------- 6. File storage (documents and competition uploads) ------
insert into storage.buckets (id, name, public, file_size_limit)
values ('files', 'files', false, 26214400)          -- 25 MB per file
on conflict (id) do update set file_size_limit = excluded.file_size_limit;

drop policy if exists "files read"   on storage.objects;
drop policy if exists "files upload" on storage.objects;
drop policy if exists "files delete" on storage.objects;

-- Paths: <startupId>/<file> for startup documents, subs/<postId>/<userId>/<file> for competition uploads
create policy "files read" on storage.objects for select using (
  bucket_id = 'files' and (
    ((storage.foldername(name))[1] <> 'subs' and (
        public.is_member_of((storage.foldername(name))[1])
        or public.is_officer_of(public.startup_ch((storage.foldername(name))[1]))
        or exists (select 1 from public.documents d where d.data->>'path' = name and d.data->>'vis' = 'public')))
    or ((storage.foldername(name))[1] = 'subs' and (
        (storage.foldername(name))[3] = auth.uid()::text
        or public.is_officer_of(public.post_scope((storage.foldername(name))[2]))))
  ));

create policy "files upload" on storage.objects for insert with check (
  bucket_id = 'files' and auth.uid() is not null and (
    ((storage.foldername(name))[1] <> 'subs' and public.is_member_of((storage.foldername(name))[1]))
    or ((storage.foldername(name))[1] = 'subs' and (storage.foldername(name))[3] = auth.uid()::text)
  ));

create policy "files delete" on storage.objects for delete using (
  bucket_id = 'files' and (
    public.is_member_of((storage.foldername(name))[1])
    or (storage.foldername(name))[3] = auth.uid()::text
    or public.is_regional()
  ));

-- ---------- 7. Starter data ------------------------------------------
insert into public.chapters (id, data) values
 ('ncf',   '{"acr":"NCF","name":"Naga College Foundation, Inc.","place":"Naga City","color":"#E0457B","logo":"","desc":"","chartered":"","status":"active"}'),
 ('cspc',  '{"acr":"CSPC","name":"Camarines Sur Polytechnic Colleges","place":"Nabua, Camarines Sur","color":"#1F6FE5","logo":"","desc":"","chartered":"","status":"active"}'),
 ('parsu', '{"acr":"ParSU","name":"Partido State University","place":"Goa, Camarines Sur","color":"#12B886","logo":"","desc":"","chartered":"","status":"active"}')
on conflict (id) do nothing;

-- ---------- 8. Make yourself the first Regional Council admin --------
-- 1) Open the live site and register with your email.
-- 2) Replace the email below with yours, then run only these lines:
--
-- update public.profiles
--   set data = data || '{"role":"radviser","status":"active","ch":null}'::jsonb
--   where id = (select id::text from auth.users where email = 'you@example.com');
