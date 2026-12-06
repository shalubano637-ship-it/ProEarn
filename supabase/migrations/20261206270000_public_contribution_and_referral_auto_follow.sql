-- Make referral contribution stats publicly viewable to authenticated users.
-- Only expose the referral code and invited-user count, not invitee identities.

DO $backfill$
BEGIN
  PERFORM set_config('app.bypass_column_protection', 'on', true);

  UPDATE public.users
     SET "referralCode" = public.generate_referral_code()
   WHERE "referralCode" IS NULL
      OR trim("referralCode") = '';

  PERFORM set_config('app.bypass_column_protection', 'off', true);
END;
$backfill$;

CREATE INDEX IF NOT EXISTS users_referred_by_contribution_idx
  ON public.users ("referredBy")
  WHERE "referredBy" IS NOT NULL;

CREATE OR REPLACE FUNCTION public.get_public_referral_stats(p_user_uid uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_code text;
  v_invite_count integer;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;

  SELECT "referralCode"
    INTO v_code
  FROM public.users
  WHERE uid = p_user_uid;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'User profile not found';
  END IF;

  SELECT count(*)::integer
    INTO v_invite_count
  FROM public.users
  WHERE "referredBy" = p_user_uid;

  RETURN jsonb_build_object(
    'referralCode', coalesce(v_code, ''),
    'inviteCount', coalesce(v_invite_count, 0)
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_public_referral_stats(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_public_referral_stats(uuid) TO authenticated;

-- When a new profile was created using a referral code, automatically connect
-- the invitee to the inviter according to the inviter's account privacy:
-- public inviter => follow both sides immediately;
-- private inviter => create a pending follow request for the inviter to approve.
CREATE OR REPLACE FUNCTION public.handle_referral_auto_follow()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_inviter public.users%ROWTYPE;
  v_request_id uuid;
BEGIN
  IF NEW."referredBy" IS NULL OR NEW."referredBy" = NEW.uid THEN
    RETURN NEW;
  END IF;

  SELECT *
    INTO v_inviter
  FROM public.users
  WHERE uid = NEW."referredBy"
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  -- A referral must not bypass an existing block in either direction.
  IF coalesce(v_inviter."blockedUsers", ARRAY[]::text[]) @> ARRAY[NEW.uid::text]
     OR coalesce(NEW."blockedUsers", ARRAY[]::text[]) @> ARRAY[v_inviter.uid::text] THEN
    RETURN NEW;
  END IF;

  -- Do not create a request if this account is already following the inviter.
  IF coalesce(v_inviter.followers, ARRAY[]::text[]) @> ARRAY[NEW.uid::text] THEN
    RETURN NEW;
  END IF;

  IF coalesce(v_inviter."isPrivateAccount", false) THEN
    INSERT INTO public.follow_requests (requester_uid, target_uid, status)
    VALUES (NEW.uid, v_inviter.uid, 'pending')
    ON CONFLICT (requester_uid, target_uid) WHERE status = 'pending'
    DO NOTHING
    RETURNING id INTO v_request_id;

    IF v_request_id IS NULL THEN
      SELECT id
        INTO v_request_id
      FROM public.follow_requests
      WHERE requester_uid = NEW.uid
        AND target_uid = v_inviter.uid
        AND status = 'pending'
      LIMIT 1;
    END IF;

    IF v_request_id IS NOT NULL AND NOT EXISTS (
      SELECT 1
      FROM public.notifications
      WHERE "targetOwnerId" = v_inviter.uid
        AND type = 'follow_request'
        AND "requestId" = v_request_id
    ) THEN
      INSERT INTO public.notifications (
        "targetOwnerId", type, title, body,
        "senderId", "senderName", "senderProfile", "senderProfileUrl",
        message, "targetPostId", "requestId", "isRead", "timestamp"
      )
      VALUES (
        v_inviter.uid, 'follow_request', 'Follow request',
        'Someone joined ProSN using your referral code and sent you a follow request.',
        NEW.uid::text, coalesce(NEW."userName", 'User'),
        coalesce(NEW."profileUrl", ''), coalesce(NEW."profileUrl", ''),
        'joined using your referral code and sent you a follow request.',
        '', v_request_id, false, now()
      );
    END IF;
  ELSE
    PERFORM set_config('app.bypass_column_protection', 'on', true);

    UPDATE public.users
       SET followers = array_append(
         coalesce(followers, ARRAY[]::text[]),
         NEW.uid::text
       )
     WHERE uid = v_inviter.uid
       AND NOT (coalesce(followers, ARRAY[]::text[]) @> ARRAY[NEW.uid::text]);

    UPDATE public.users
       SET following = array_append(
         coalesce(following, ARRAY[]::text[]),
         v_inviter.uid::text
       )
     WHERE uid = NEW.uid
       AND NOT (coalesce(following, ARRAY[]::text[]) @> ARRAY[v_inviter.uid::text]);

    PERFORM set_config('app.bypass_column_protection', 'off', true);

    IF NOT EXISTS (
      SELECT 1
      FROM public.notifications
      WHERE "targetOwnerId" = v_inviter.uid
        AND type = 'follow'
        AND "senderId" = NEW.uid::text
        AND message = 'started following you via your referral code.'
    ) THEN
      INSERT INTO public.notifications (
        "targetOwnerId", type, title, body,
        "senderId", "senderName", "senderProfile", "senderProfileUrl",
        message, "targetPostId", "isRead", "timestamp"
      )
      VALUES (
        v_inviter.uid, 'follow', 'New follower', 'Someone started following you.',
        NEW.uid::text, coalesce(NEW."userName", 'User'),
        coalesce(NEW."profileUrl", ''), coalesce(NEW."profileUrl", ''),
        'started following you via your referral code.',
        '', false, now()
      );
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS users_referral_auto_follow ON public.users;
CREATE TRIGGER users_referral_auto_follow
AFTER INSERT ON public.users
FOR EACH ROW
WHEN (NEW."referredBy" IS NOT NULL)
EXECUTE FUNCTION public.handle_referral_auto_follow();

REVOKE ALL ON FUNCTION public.handle_referral_auto_follow() FROM PUBLIC, anon, authenticated;
