-- Count self-gifts as completion of the daily "Send a random gift" task.
-- send_gift logs both self-gifts and gifts sent to other users in gift_received_log.

create or replace function public.track_daily_task_gift()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new."fromUid" is not null
     and new."recipientUid" is not null then
    perform public.bump_daily_task_progress(new."fromUid", 'send_gift');
  end if;
  return new;
end;
$$;

revoke all on function public.track_daily_task_gift() from public, anon, authenticated;
