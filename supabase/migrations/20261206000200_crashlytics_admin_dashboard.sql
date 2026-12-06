create table if not exists public.crashlytics_events (
  event_id text primary key,
  issue_id text,
  event_type text not null default 'OTHER',
  title text,
  message text,
  stack_trace text,
  app_version text,
  build_version text,
  platform text,
  device_manufacturer text,
  device_model text,
  os_version text,
  process_state text,
  installation_uuid text,
  user_id text,
  event_timestamp timestamptz,
  synced_at timestamptz not null default now(),
  is_deleted boolean not null default false,
  deleted_at timestamptz,
  deleted_by uuid,
  raw_event jsonb not null default '{}'::jsonb
);

create index if not exists crashlytics_events_timestamp_idx
  on public.crashlytics_events (event_timestamp desc);
create index if not exists crashlytics_events_type_timestamp_idx
  on public.crashlytics_events (event_type, event_timestamp desc);
create index if not exists crashlytics_events_issue_idx
  on public.crashlytics_events (issue_id);

alter table public.crashlytics_events enable row level security;

drop policy if exists "Admins can read Crashlytics events" on public.crashlytics_events;
create policy "Admins can read Crashlytics events"
  on public.crashlytics_events
  for select
  to authenticated
  using (public.is_admin());

drop policy if exists "Admins can delete Crashlytics events" on public.crashlytics_events;
create policy "Admins can delete Crashlytics events"
  on public.crashlytics_events
  for update
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

create table if not exists public.crashlytics_event_deletions (
  event_id text primary key,
  deleted_at timestamptz not null default now(),
  deleted_by uuid not null
);

alter table public.crashlytics_event_deletions enable row level security;
