-- Daily Rewards tasks: progress is recorded only by database triggers
-- after the underlying social/chest action succeeds. Gift rewards are random
-- Low-tier gifts and can only be claimed once per task per India calendar day.

create table if not exists public.daily_task_progress (
  uid uuid not null references public.users(uid) on delete cascade,
  "istDate" date not null,
  "taskKey" text not null,
  progress integer not null default 0 check (progress >= 0),
  "claimedAt" timestamptz,
  primary key (uid, "istDate", "taskKey"),
  constraint daily_task_progress_key_check
    check ("taskKey" in ('upload_post', 'open_chest_3', 'send_gift', 'like_post', 'comment_post'))
);

alter table public.daily_task_progress enable row level security;
revoke all on public.daily_task_progress from public, anon, authenticated;

create or replace function public.bump_daily_task_progress(p_uid uuid, p_task_key text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_goal integer;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
begin
  if p_uid is null then return; end if;

  v_goal := case p_task_key
    when 'upload_post' then 1
    when 'open_chest_3' then 3
    when 'send_gift' then 1
    when 'like_post' then 1
    when 'comment_post' then 1
    else null
  end;
  if v_goal is null then return; end if;

  insert into public.daily_task_progress(uid, "istDate", "taskKey", progress)
  values (p_uid, v_today, p_task_key, 1)
  on conflict (uid, "istDate", "taskKey")
  do update set progress = least(v_goal, public.daily_task_progress.progress + 1);
end;
$$;

revoke all on function public.bump_daily_task_progress(uuid, text) from public, anon, authenticated;

create or replace function public.track_daily_task_post()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid;
begin
  v_uid := nullif(to_jsonb(new)->>'userName', '')::uuid;
  if v_uid is not null then
    perform public.bump_daily_task_progress(v_uid, 'upload_post');
  end if;
  return new;
exception when invalid_text_representation then
  return new;
end;
$$;

drop trigger if exists daily_task_post_created on public.posts;
create trigger daily_task_post_created
after insert on public.posts
for each row execute function public.track_daily_task_post();

create or replace function public.track_daily_task_like()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_new_likes jsonb := coalesce(to_jsonb(new)->'likedBy', '[]'::jsonb);
  v_old_likes jsonb := coalesce(to_jsonb(old)->'likedBy', '[]'::jsonb);
  v_uid_text text;
begin
  if jsonb_typeof(v_new_likes) <> 'array' then return new; end if;
  if jsonb_typeof(v_old_likes) <> 'array' then v_old_likes := '[]'::jsonb; end if;

  for v_uid_text in
    select value
    from jsonb_array_elements_text(v_new_likes)
    where not (v_old_likes ? value)
  loop
    begin
      perform public.bump_daily_task_progress(v_uid_text::uuid, 'like_post');
    exception when invalid_text_representation then
      null;
    end;
  end loop;
  return new;
end;
$$;

drop trigger if exists daily_task_post_liked on public.posts;
create trigger daily_task_post_liked
after update of "likedBy" on public.posts
for each row
when (old."likedBy" is distinct from new."likedBy")
execute function public.track_daily_task_like();

create or replace function public.track_daily_task_comment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_comment_text text := coalesce(to_jsonb(new)->>'commentText', '');
  v_image_url text := coalesce(to_jsonb(new)->>'imageUrl', '');
  v_uid uuid;
begin
  -- Gift stickers are separate gift actions, not a normal comment task.
  if v_comment_text like '🎁 Sent %' then return new; end if;
  if length(btrim(v_comment_text)) = 0 and length(btrim(v_image_url)) = 0 then
    return new;
  end if;

  v_uid := nullif(to_jsonb(new)->>'userId', '')::uuid;
  if v_uid is not null then
    perform public.bump_daily_task_progress(v_uid, 'comment_post');
  end if;
  return new;
exception when invalid_text_representation then
  return new;
end;
$$;

drop trigger if exists daily_task_comment_created on public.comments;
create trigger daily_task_comment_created
after insert on public.comments
for each row execute function public.track_daily_task_comment();

create or replace function public.track_daily_task_gift()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new."fromUid" is not null
     and new."recipientUid" is not null
     and new."fromUid" <> new."recipientUid" then
    perform public.bump_daily_task_progress(new."fromUid", 'send_gift');
  end if;
  return new;
end;
$$;

drop trigger if exists daily_task_gift_sent on public.gift_received_log;
create trigger daily_task_gift_sent
after insert on public.gift_received_log
for each row execute function public.track_daily_task_gift();

create or replace function public.track_daily_task_chest()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old."currentChestIndex" is distinct from new."currentChestIndex" then
    perform public.bump_daily_task_progress(new.uid, 'open_chest_3');
  end if;
  return new;
end;
$$;

drop trigger if exists daily_task_chest_opened on public.chest_progress;
create trigger daily_task_chest_opened
after update of "currentChestIndex" on public.chest_progress
for each row
when (old."currentChestIndex" is distinct from new."currentChestIndex")
execute function public.track_daily_task_chest();

create or replace function public.get_daily_tasks_status()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_tasks jsonb;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'key', d.task_key,
        'title', d.title,
        'goal', d.goal,
        'progress', least(d.goal, coalesce(p.progress, 0)),
        'claimed', p."claimedAt" is not null
      )
      order by d.sort_order
    ),
    '[]'::jsonb
  )
  into v_tasks
  from (
    values
      ('upload_post'::text, 'Upload a post'::text, 1, 1),
      ('open_chest_3'::text, 'Open chest x3'::text, 3, 2),
      ('send_gift'::text, 'Send a random gift'::text, 1, 3),
      ('like_post'::text, 'Like a post'::text, 1, 4),
      ('comment_post'::text, 'Comment on a post'::text, 1, 5)
  ) as d(task_key, title, goal, sort_order)
  left join public.daily_task_progress p
    on p.uid = v_uid
   and p."istDate" = v_today
   and p."taskKey" = d.task_key;

  return jsonb_build_object('date', v_today, 'tasks', v_tasks);
end;
$$;

create or replace function public.claim_daily_task_reward(p_task_key text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_goal integer;
  v_progress public.daily_task_progress%rowtype;
  v_gift_id uuid;
  v_gift_name text;
  v_gift_url text;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;

  v_goal := case p_task_key
    when 'upload_post' then 1
    when 'open_chest_3' then 3
    when 'send_gift' then 1
    when 'like_post' then 1
    when 'comment_post' then 1
    else null
  end;
  if v_goal is null then raise exception 'Invalid daily task'; end if;

  select * into v_progress
  from public.daily_task_progress
  where uid = v_uid
    and "istDate" = v_today
    and "taskKey" = p_task_key
  for update;

  if not found or v_progress.progress < v_goal then
    raise exception 'Task is not completed yet';
  end if;
  if v_progress."claimedAt" is not null then
    raise exception 'Task reward already claimed';
  end if;

  select id, name, "gifUrl"
    into v_gift_id, v_gift_name, v_gift_url
  from public.gifts
  where tier = 'low' and "isActive"
  order by random()
  limit 1;

  if v_gift_id is null then
    raise exception 'No small gifts are available right now';
  end if;

  -- Mark this as a usable gift in the Bag; no coins are deducted.
  insert into public.gift_inventory ("ownerUid", "giftId", count, source, "expiresAt")
  values (v_uid, v_gift_id, 1, 'purchased', null)
  on conflict ("ownerUid", "giftId") where ("expiresAt" is null)
  do update set count = public.gift_inventory.count + 1;

  update public.daily_task_progress
  set "claimedAt" = now()
  where uid = v_uid
    and "istDate" = v_today
    and "taskKey" = p_task_key;

  return jsonb_build_object(
    'taskKey', p_task_key,
    'giftId', v_gift_id,
    'giftName', v_gift_name,
    'gifUrl', v_gift_url,
    'tier', 'low'
  );
end;
$$;

revoke all on function public.track_daily_task_post() from public, anon, authenticated;
revoke all on function public.track_daily_task_like() from public, anon, authenticated;
revoke all on function public.track_daily_task_comment() from public, anon, authenticated;
revoke all on function public.track_daily_task_gift() from public, anon, authenticated;
revoke all on function public.track_daily_task_chest() from public, anon, authenticated;

revoke all on function public.get_daily_tasks_status() from public, anon;
revoke all on function public.claim_daily_task_reward(text) from public, anon;
grant execute on function public.get_daily_tasks_status() to authenticated;
grant execute on function public.claim_daily_task_reward(text) to authenticated;
