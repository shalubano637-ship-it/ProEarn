-- Keep post visibility in sync with private-account settings.
-- Posts created while an account is private stay private if the account is made public later.

ALTER TABLE public.notifications
  ADD COLUMN IF NOT EXISTS "commentId" uuid;

CREATE INDEX IF NOT EXISTS notifications_target_unread_timestamp_idx
  ON public.notifications ("targetOwnerId", "isRead", "timestamp" DESC);

CREATE OR REPLACE FUNCTION public.enforce_private_account_post_visibility()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM public.users u
    WHERE u.uid::text = NEW."userName"
      AND coalesce(u."isPrivateAccount", false) = true
  ) THEN
    NEW."isPrivatePost" := true;
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS enforce_private_account_post_visibility ON public.posts;
CREATE TRIGGER enforce_private_account_post_visibility
BEFORE INSERT ON public.posts
FOR EACH ROW
EXECUTE FUNCTION public.enforce_private_account_post_visibility();

CREATE OR REPLACE FUNCTION public.sync_private_account_posts()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  -- When an account becomes private, lock every existing post out of Reels.
  -- Do not set these flags back to false when the account becomes public:
  -- content created while private remains private by product design.
  IF NEW."isPrivateAccount" IS TRUE
     AND OLD."isPrivateAccount" IS DISTINCT FROM NEW."isPrivateAccount" THEN
    PERFORM set_config('app.bypass_column_protection', 'on', true);

    UPDATE public.posts
       SET "isPrivatePost" = true
     WHERE "userName" = NEW.uid::text
       AND "isPrivatePost" IS DISTINCT FROM true;

    PERFORM set_config('app.bypass_column_protection', 'off', true);
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS sync_private_account_posts ON public.users;
CREATE TRIGGER sync_private_account_posts
AFTER UPDATE OF "isPrivateAccount" ON public.users
FOR EACH ROW
WHEN (OLD."isPrivateAccount" IS DISTINCT FROM NEW."isPrivateAccount")
EXECUTE FUNCTION public.sync_private_account_posts();

-- Backfill old posts owned by accounts that are already private.
PERFORM set_config('app.bypass_column_protection', 'on', true);

UPDATE public.posts p
   SET "isPrivatePost" = true
  FROM public.users u
 WHERE u.uid::text = p."userName"
   AND coalesce(u."isPrivateAccount", false) = true
   AND p."isPrivatePost" IS DISTINCT FROM true;

PERFORM set_config('app.bypass_column_protection', 'off', true);
