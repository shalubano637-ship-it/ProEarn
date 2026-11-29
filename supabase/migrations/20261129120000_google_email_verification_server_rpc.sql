-- Allow the verified Google identity bridge to sync email verification safely.
-- This RPC is callable only by service_role; it keeps the users-column protection trigger enabled.
CREATE OR REPLACE FUNCTION public.mark_google_email_verified(p_uid uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_rows integer;
BEGIN
  IF p_uid IS NULL THEN
    RAISE EXCEPTION 'User id is required';
  END IF;

  PERFORM pg_catalog.set_config('app.bypass_column_protection', 'on', true);

  UPDATE public.users
  SET "isEmailVerified" = TRUE
  WHERE uid = p_uid;

  GET DIAGNOSTICS v_rows = ROW_COUNT;

  PERFORM pg_catalog.set_config('app.bypass_column_protection', 'off', true);

  IF v_rows = 0 THEN
    RAISE EXCEPTION 'User profile not found';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.mark_google_email_verified(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mark_google_email_verified(uuid) TO service_role;
