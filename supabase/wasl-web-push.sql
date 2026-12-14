create extension if not exists pg_net with schema extensions;

create table public.wasl_push_devices (
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null check (length(endpoint) <= 2048
    and endpoint ~ '^https://(fcm[.]googleapis[.]com|updates[.]push[.]services[.]mozilla[.]com|web[.]push[.]apple[.]com)/[^[:space:]]+$'),
  p256dh text not null check (p256dh ~ '^[A-Za-z0-9_-]{87}$'),
  auth_key text not null check (auth_key ~ '^[A-Za-z0-9_-]{22}$'),
  primary key (user_id, endpoint)
);
alter table public.wasl_push_devices enable row level security;
revoke all on public.wasl_push_devices from public, anon, authenticated;
grant select, insert, update, delete on public.wasl_push_devices to authenticated;
create policy wasl_push_self on public.wasl_push_devices for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create function public.wasl_push_delivery(hook_key text, message_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
begin
  select decrypted_secret::jsonb into cfg from vault.decrypted_secrets where name = 'wasl_push_v1';
  if cfg is null or hook_key is distinct from cfg->>'hook' then
    return null;
  end if;
  return jsonb_build_object('publicKey',cfg->>'publicKey','privateKey',cfg->>'privateKey','devices',(
    select coalesce(jsonb_agg(d), '[]'::jsonb) from (
      select device.user_id, device.endpoint, device.p256dh, device.auth_key
      from public.messages m
      join public.room_members rm on rm.room_id = m.room_id and rm.user_id <> m.sender_id
      join public.wasl_push_devices device on device.user_id = rm.user_id
      where m.id = message_id and m.created_at > now() - interval '10 minutes'
      limit 100
    ) d
  ));
end;
$$;
revoke all on function public.wasl_push_delivery(text, uuid) from public, anon, authenticated;
grant execute on function public.wasl_push_delivery(text, uuid) to service_role;

create function wasl_private.queue_push() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  hook_key text;
begin
  if not exists (
    select 1 from public.room_members m
    join public.wasl_push_devices d on d.user_id = m.user_id
    where m.room_id = new.room_id and m.user_id <> new.sender_id
  ) then
    return new;
  end if;
  select decrypted_secret::jsonb->>'hook' into hook_key
    from vault.decrypted_secrets where name = 'wasl_push_v1';
  if hook_key is not null then
    perform net.http_post(
      url := 'https://jhpgbrcynzrlyzuftzby.supabase.co/functions/v1/wasl-web-push',
      headers := jsonb_build_object('Content-Type','application/json','X-Wasl-Hook',hook_key),
      body := jsonb_build_object('id',new.id),
      timeout_milliseconds := 12000
    );
  end if;
  return new;
exception when others then
  -- Notification delivery cannot roll back a chat message.
  return new;
end;
$$;
revoke all on function wasl_private.queue_push() from public, anon, authenticated;
create trigger wasl_queue_message_push after insert on public.messages
  for each row execute function wasl_private.queue_push();
