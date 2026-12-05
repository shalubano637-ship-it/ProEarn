-- Fix follow-request UUID comparisons, make message-removal RPCs
-- unambiguous, and align admin RLS with Firebase/Supabase user identities.

create or replace function public.respond_follow_request(
  p_request_id uuid,
  p_accept boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_me uuid := auth.uid();
  v_request public.follow_requests%rowtype;
begin
  if v_me is null then
    raise exception 'Not authenticated';
  end if;

  select *
    into v_request
  from public.follow_requests
  where id = p_request_id
  for update;

  if not found or v_request.target_uid <> v_me then
    raise exception 'Follow request not found';
  end if;

  if v_request.status <> 'pending' then
    update public.notifications
       set "isRead" = true
     where "requestId" = p_request_id
       and "targetOwnerId" = v_me
       and type = 'follow_request';
    return;
  end if;

  if p_accept then
    if exists (
      select 1 from public.users
      where uid = v_me and "blockedUsers" @> array[v_request.requester_uid::text]
    ) or exists (
      select 1 from public.users
      where uid = v_request.requester_uid and "blockedUsers" @> array[v_me::text]
    ) then
      raise exception 'Blocked users cannot follow each other';
    end if;

    perform set_config('app.bypass_column_protection', 'on', true);

    update public.users
       set followers = array_append(coalesce(followers, array[]::text[]), v_request.requester_uid::text)
     where uid = v_me
       and not (coalesce(followers, array[]::text[]) @> array[v_request.requester_uid::text]);

    update public.users
       set following = array_append(coalesce(following, array[]::text[]), v_me::text)
     where uid = v_request.requester_uid
       and not (coalesce(following, array[]::text[]) @> array[v_me::text]);

    perform set_config('app.bypass_column_protection', 'off', true);

    update public.follow_requests
       set status = 'accepted', updated_at = now()
     where id = p_request_id;
  else
    update public.follow_requests
       set status = 'declined', updated_at = now()
     where id = p_request_id;
  end if;

  -- targetOwnerId is UUID; compare UUID-to-UUID, never UUID-to-text.
  update public.notifications
     set "isRead" = true
   where "requestId" = p_request_id
     and "targetOwnerId" = v_me
     and type = 'follow_request';
end;
$function$;

create or replace function public.cancel_follow_request(p_target_uid uuid)
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_me uuid := auth.uid();
  v_request_id uuid;
begin
  if v_me is null then
    raise exception 'Not authenticated';
  end if;

  select id
    into v_request_id
  from public.follow_requests
  where requester_uid = v_me
    and target_uid = p_target_uid
    and status = 'pending'
  for update;

  if v_request_id is null then
    return;
  end if;

  update public.follow_requests
     set status = 'cancelled', updated_at = now()
   where id = v_request_id;

  -- targetOwnerId is UUID; compare UUID-to-UUID.
  update public.notifications
     set "isRead" = true
   where "requestId" = v_request_id
     and "targetOwnerId" = p_target_uid
     and type = 'follow_request';
end;
$function$;

-- The message IDs are UUIDs. Keep only UUID RPC signatures so PostgREST
-- does not see ambiguous text/UUID overloads when Flutter sends a JSON string.
drop function if exists public.delete_message_for_everyone(text);
drop function if exists public.hide_message_for_me(text);

create or replace function public.delete_message_for_everyone(p_message_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_caller uuid := auth.uid();
  v_sender uuid;
begin
  if v_caller is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select "senderId"
    into v_sender
  from public.messages
  where id = p_message_id
  for update;

  if v_sender is null then
    raise exception 'Message not found';
  end if;
  if v_sender is distinct from v_caller then
    raise exception 'Only the sender can remove this message for everyone'
      using errcode = '42501';
  end if;

  update public.messages
     set "deletedForEveryone" = true,
         text = null,
         "imageUrl" = null,
         "voicePath" = null,
         "voiceDurationMs" = null,
         "voiceListenLimit" = null
   where id = p_message_id;
end;
$function$;

create or replace function public.hide_message_for_me(p_message_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_caller uuid := auth.uid();
  v_conversation_id uuid;
begin
  if v_caller is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select "conversationId"
    into v_conversation_id
  from public.messages
  where id = p_message_id;

  if v_conversation_id is null then
    raise exception 'Message not found';
  end if;

  if not exists (
    select 1
    from public.conversations
    where id = v_conversation_id
      and ("participantA" = v_caller or "participantB" = v_caller)
  ) then
    raise exception 'Not a participant in this conversation' using errcode = '42501';
  end if;

  update public.messages
     set "deletedFor" = array_append(
       coalesce("deletedFor", array[]::text[]),
       v_caller::text
     )
   where id = p_message_id
     and not (coalesce("deletedFor", array[]::text[]) @> array[v_caller::text]);
end;
$function$;

-- Resolve admin identity from the JWT email claim or the app's own users row.
-- This supports Firebase-backed app sessions where the email claim may be absent
-- from the Supabase JWT, while still requiring an explicit admins-table entry.
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select exists (
    select 1
    from public.admins a
    where lower(trim(a.email)) = lower(trim(coalesce(auth.jwt() ->> 'email', '')))
       or lower(trim(a.email)) = lower(trim(coalesce((
         select u.email from public.users u where u.uid = auth.uid()
       ), '')))
  );
$function$;

-- Both app administrators must also pass the database RLS/admin edge checks.
insert into public.admins(email)
select 'shalubano637@gmail.com'
where not exists (
  select 1 from public.admins
  where lower(trim(email)) = 'shalubano637@gmail.com'
);

revoke all on function public.respond_follow_request(uuid, boolean) from public, anon;
revoke all on function public.cancel_follow_request(uuid) from public, anon;
revoke all on function public.delete_message_for_everyone(uuid) from public, anon;
revoke all on function public.hide_message_for_me(uuid) from public, anon;
grant execute on function public.respond_follow_request(uuid, boolean) to authenticated;
grant execute on function public.cancel_follow_request(uuid) to authenticated;
grant execute on function public.delete_message_for_everyone(uuid) to authenticated;
grant execute on function public.hide_message_for_me(uuid) to authenticated;
