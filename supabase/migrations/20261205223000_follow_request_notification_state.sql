-- Keep private-follow notification actions in sync with the authoritative
-- follow_requests state. Repeated taps must not leave stale Accept/Cancel UI.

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

  -- Treat a repeated response as an idempotent no-op and clear any stale
  -- notification action left by an older app version.
  if v_request.status <> 'pending' then
    update public.notifications
       set "isRead" = true
     where "requestId" = p_request_id
       and "targetOwnerId" = v_me::text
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

  -- Update the notification in the same transaction as the request response.
  update public.notifications
     set "isRead" = true
   where "requestId" = p_request_id
     and "targetOwnerId" = v_me::text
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

  update public.notifications
     set "isRead" = true
   where "requestId" = v_request_id
     and "targetOwnerId" = p_target_uid::text
     and type = 'follow_request';
end;
$function$;

-- Repair old notification rows whose requests were already accepted,
-- declined, or cancelled before the app hid handled actions.
update public.notifications n
   set "isRead" = true
  from public.follow_requests r
 where n."requestId" = r.id
   and n.type = 'follow_request'
   and r.status <> 'pending'
   and n."isRead" is distinct from true;

revoke all on function public.respond_follow_request(uuid, boolean) from public, anon;
revoke all on function public.cancel_follow_request(uuid) from public, anon;
grant execute on function public.respond_follow_request(uuid, boolean) to authenticated;
grant execute on function public.cancel_follow_request(uuid) to authenticated;
