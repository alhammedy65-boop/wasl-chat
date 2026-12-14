create table public.wasl_statuses (
  id uuid primary key,
  room_id uuid not null references public.rooms(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  ciphertext text not null check (length(ciphertext) between 24 and 380000),
  created_at timestamptz not null default now()
);
create index wasl_statuses_room_date on public.wasl_statuses (room_id, created_at desc);
alter table public.wasl_statuses enable row level security;
revoke all on public.wasl_statuses from public, anon, authenticated;
grant select, delete on public.wasl_statuses to authenticated;
grant insert (id, room_id, author_id, ciphertext) on public.wasl_statuses to authenticated;
create policy wasl_status_read on public.wasl_statuses for select to authenticated
  using (wasl_private.is_member(room_id) and created_at > now() - interval '24 hours');
create policy wasl_status_create on public.wasl_statuses for insert to authenticated
  with check (author_id = (select auth.uid()) and wasl_private.is_member(room_id));
create policy wasl_status_delete on public.wasl_statuses for delete to authenticated
  using (author_id = (select auth.uid()));

create table public.wasl_calls (
  id uuid primary key,
  room_id uuid not null references public.rooms(id) on delete cascade,
  caller_id uuid not null references public.profiles(id) on delete cascade,
  callee_id uuid not null references public.profiles(id) on delete cascade,
  video boolean not null,
  offer text not null check (length(offer) between 24 and 96000),
  answer text check (length(answer) between 24 and 96000),
  ended boolean not null default false,
  created_at timestamptz not null default now(),
  check (caller_id <> callee_id)
);
create index wasl_calls_incoming on public.wasl_calls (callee_id, created_at desc);
alter table public.wasl_calls enable row level security;
revoke all on public.wasl_calls from public, anon, authenticated;
grant select on public.wasl_calls to authenticated;
grant insert (id, room_id, caller_id, callee_id, video, offer) on public.wasl_calls to authenticated;
grant update (answer, ended) on public.wasl_calls to authenticated;
create policy wasl_call_read on public.wasl_calls for select to authenticated
  using ((select auth.uid()) in (caller_id, callee_id)
    and wasl_private.is_member(room_id) and created_at > now() - interval '1 day');
create policy wasl_call_create on public.wasl_calls for insert to authenticated
  with check (caller_id = (select auth.uid()) and wasl_private.is_member(room_id)
    and exists (select 1 from public.rooms r where r.id = wasl_calls.room_id and r.kind = 'direct')
    and exists (select 1 from public.room_members m where m.room_id = wasl_calls.room_id and m.user_id = callee_id));
create policy wasl_call_update on public.wasl_calls for update to authenticated
  using ((select auth.uid()) in (caller_id, callee_id)
    and wasl_private.is_member(room_id) and not ended and created_at > now() - interval '1 day')
  with check ((select auth.uid()) in (caller_id, callee_id) and wasl_private.is_member(room_id));

create function wasl_private.guard_wasl_call_update() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.answer is distinct from old.answer and
     ((select auth.uid()) is distinct from old.callee_id or old.answer is not null
      or old.created_at <= now() - interval '75 seconds' or new.ended) then
    raise exception 'Call cannot be answered';
  end if;
  return new;
end;
$$;
create trigger guard_wasl_call_update before update on public.wasl_calls
  for each row execute function wasl_private.guard_wasl_call_update();
alter publication supabase_realtime add table public.wasl_calls;
