-- Disable every legacy recurring chest-ready notification cron.
-- The previous cleanup matched only one exact job name and missed
-- gift-chest-ready-notifications-every-minute.
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT jobid
    FROM cron.job
    WHERE jobname ILIKE 'gift-chest-ready-notifications%'
       OR command ILIKE '%create_due_chest_ready_notifications%'
  LOOP
    PERFORM cron.unschedule(r.jobid);
  END LOOP;
END;
$$;

-- The per-timer server job is the sole chest-ready notification path now.
-- Keep the former recurring-cron RPC harmless if an obsolete job is restored.
CREATE OR REPLACE FUNCTION public.create_due_chest_ready_notifications()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  RETURN 0;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_due_chest_ready_notifications()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_due_chest_ready_notifications()
  TO service_role;
