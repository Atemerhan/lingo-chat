-- 密文保留期清理。
--
-- PENDING_OWNER_CONFIRMATION
-- The number of days ciphertext is kept lives in exactly one place:
-- message_retention_days inside public.purge_expired_messages().
-- Change that constant (and replace the function) to adjust retention.
-- Default below is 30 days, pending confirmation from the product owner.

create or replace function public.purge_expired_messages() returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  -- PENDING_OWNER_CONFIRMATION: single knob for message retention, in days.
  message_retention_days constant integer := 30;
  deleted_count integer;
begin
  delete from public.messages
  where created_at < now() - make_interval(days => message_retention_days);
  get diagnostics deleted_count = row_count;
  return deleted_count;
end;
$$;

comment on function public.purge_expired_messages() is
  'Deletes messages older than message_retention_days (PENDING_OWNER_CONFIRMATION, default 30). Called by pg_cron.';

revoke all on function public.purge_expired_messages() from public, anon, authenticated;

-- The delete above filters on created_at alone. The conversation index does not serve that scan.
create index if not exists messages_created_at_idx on public.messages (created_at);

-- pg_cron 1.5+ must live in pg_catalog. Hosted Supabase and the CLI both expect that.
create extension if not exists pg_cron with schema pg_catalog;

grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;

do $$
begin
  perform cron.unschedule('purge-expired-messages');
exception
  when undefined_object then
    -- First apply: the job name is not registered yet.
    null;
  when undefined_function or invalid_schema_name then
    raise exception 'pg_cron is not available; enable the pg_cron extension before applying this migration';
end $$;

select cron.schedule(
  'purge-expired-messages',
  '15 3 * * *',
  $cron$select public.purge_expired_messages()$cron$
);
