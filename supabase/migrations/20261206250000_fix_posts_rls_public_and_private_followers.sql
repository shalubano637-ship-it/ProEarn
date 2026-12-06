-- Evaluate profile privacy using a SECURITY DEFINER helper.
-- The posts RLS policy previously queried public.users directly, but users_select_authorized
-- hides other users' rows. That made the policy reject public posts and followed private posts.
CREATE OR REPLACE FUNCTION public.can_view_profile_posts(p_owner_uid text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT auth.uid() IS NOT NULL
     AND EXISTS (
       SELECT 1
       FROM public.users owner
       WHERE owner.uid::text = p_owner_uid
         AND (
           owner.uid = auth.uid()
           OR coalesce(owner."isPrivateAccount", false) = false
           OR coalesce(owner.followers, ARRAY[]::text[]) @> ARRAY[auth.uid()::text]
         )
         AND (
           owner.uid = auth.uid()
           OR NOT (coalesce(owner."blockedUsers", ARRAY[]::text[]) @> ARRAY[auth.uid()::text])
         )
         AND (
           owner.uid = auth.uid()
           OR NOT EXISTS (
             SELECT 1
             FROM public.users viewer
             WHERE viewer.uid = auth.uid()
               AND coalesce(viewer."blockedUsers", ARRAY[]::text[]) @> ARRAY[p_owner_uid]
           )
         )
     );
$function$;

REVOKE ALL ON FUNCTION public.can_view_profile_posts(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_view_profile_posts(text) TO authenticated;

DROP POLICY IF EXISTS posts_select_all ON public.posts;
CREATE POLICY posts_select_all
ON public.posts
FOR SELECT
TO authenticated
USING (
  "moderationStatus" = 'approved'
  AND public.can_view_profile_posts("userName")
);
