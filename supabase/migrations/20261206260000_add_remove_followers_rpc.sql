-- Allow an account owner to remove selected users from their followers list.
-- This removes the relationship from both arrays; it does not block the removed users.
CREATE OR REPLACE FUNCTION public.remove_followers(p_follower_uids uuid[])
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_me uuid := auth.uid();
  v_follower_uid uuid;
  v_removed_count integer := 0;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;

  IF p_follower_uids IS NULL OR cardinality(p_follower_uids) = 0 THEN
    RETURN 0;
  END IF;

  IF cardinality(p_follower_uids) > 100 THEN
    RAISE EXCEPTION 'You can remove up to 100 followers at a time';
  END IF;

  IF array_position(p_follower_uids, NULL) IS NOT NULL OR v_me = ANY(p_follower_uids) THEN
    RAISE EXCEPTION 'Invalid follower selection';
  END IF;

  -- Serialize changes to this owner's follower list.
  PERFORM 1 FROM public.users WHERE uid = v_me FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'User profile not found';
  END IF;

  PERFORM set_config('app.bypass_column_protection', 'on', true);

  FOR v_follower_uid IN
    SELECT DISTINCT selected_uid
    FROM unnest(p_follower_uids) AS selected_uid
  LOOP
    -- Only remove users who are currently following the authenticated owner.
    UPDATE public.users
       SET followers = array_remove(coalesce(followers, ARRAY[]::text[]), v_follower_uid::text)
     WHERE uid = v_me
       AND coalesce(followers, ARRAY[]::text[]) @> ARRAY[v_follower_uid::text];

    IF FOUND THEN
      UPDATE public.users
         SET following = array_remove(coalesce(following, ARRAY[]::text[]), v_me::text)
       WHERE uid = v_follower_uid;

      v_removed_count := v_removed_count + 1;
    END IF;
  END LOOP;

  PERFORM set_config('app.bypass_column_protection', 'off', true);
  RETURN v_removed_count;
END;
$function$;

REVOKE ALL ON FUNCTION public.remove_followers(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.remove_followers(uuid[]) TO authenticated;
