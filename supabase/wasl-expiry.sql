create extension if not exists pg_cron;
select cron.schedule(
  'wasl-remove-expired-items',
  '*/15 * * * *',
  $job$
  delete from public.wasl_statuses where created_at <= now() - interval '24 hours';
  delete from public.wasl_calls where created_at <= now() - interval '1 day';
  $job$
);
