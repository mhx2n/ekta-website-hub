-- ===== results: rows belong to the signed-in user =====
ALTER TABLE public.results ADD COLUMN IF NOT EXISTS user_id uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX IF NOT EXISTS results_user_created_idx ON public.results (user_id, created_at DESC);
DROP POLICY IF EXISTS "results readable" ON public.results;
DROP POLICY IF EXISTS "anyone can save results" ON public.results;
CREATE POLICY "own results readable" ON public.results FOR SELECT TO authenticated
  USING (user_id = (select auth.uid()));
CREATE POLICY "save own results" ON public.results FOR INSERT TO authenticated
  WITH CHECK (user_id = (select auth.uid()));
REVOKE ALL ON public.results FROM anon;

-- ===== wrong_answers: rows belong to the signed-in user =====
ALTER TABLE public.wrong_answers ADD COLUMN IF NOT EXISTS user_id uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE INDEX IF NOT EXISTS wrong_answers_user_created_idx ON public.wrong_answers (user_id, created_at DESC);
DROP POLICY IF EXISTS "wrong answers readable" ON public.wrong_answers;
DROP POLICY IF EXISTS "anyone can save wrong answers" ON public.wrong_answers;
DROP POLICY IF EXISTS "anyone can delete wrong answers" ON public.wrong_answers;
CREATE POLICY "own wrong answers readable" ON public.wrong_answers FOR SELECT TO authenticated
  USING (user_id = (select auth.uid()));
CREATE POLICY "save own wrong answers" ON public.wrong_answers FOR INSERT TO authenticated
  WITH CHECK (user_id = (select auth.uid()));
CREATE POLICY "delete own wrong answers" ON public.wrong_answers FOR DELETE TO authenticated
  USING (user_id = (select auth.uid()));
REVOKE ALL ON public.wrong_answers FROM anon;

-- ===== live_exam_participants: only people who may see the live exam =====
DROP POLICY IF EXISTS "participants readable" ON public.live_exam_participants;
CREATE POLICY "participants readable to exam viewers" ON public.live_exam_participants FOR SELECT TO authenticated
  USING (
    user_id = (select auth.uid())
    OR (select public.has_role((select auth.uid()), 'admin'))
    OR public.can_view_live_exam(live_exam_id)
  );
REVOKE ALL ON public.live_exam_participants FROM anon;

-- ===== profiles: own row or admin; leaderboards get a limited card =====
DROP POLICY IF EXISTS "profiles readable to signed in" ON public.profiles;
CREATE POLICY "own profile readable" ON public.profiles FOR SELECT TO authenticated
  USING (user_id = (select auth.uid()) OR (select public.has_role((select auth.uid()), 'admin')));

CREATE OR REPLACE FUNCTION public.get_profile_cards(_user_ids uuid[])
RETURNS TABLE (user_id uuid, full_name text, avatar_url text, batch_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT p.user_id, p.full_name, p.avatar_url, p.batch_name
  FROM public.profiles p
  WHERE p.user_id = ANY (_user_ids)
$$;
REVOKE EXECUTE ON FUNCTION public.get_profile_cards(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_profile_cards(uuid[]) TO authenticated;

-- ===== page_visits: signed-in tracking, admin-only rows, totals for everyone signed in =====
DROP POLICY IF EXISTS "visits readable" ON public.page_visits;
DROP POLICY IF EXISTS "anyone can track visit" ON public.page_visits;
CREATE POLICY "visits readable by admins" ON public.page_visits FOR SELECT TO authenticated
  USING ((select public.has_role((select auth.uid()), 'admin')));
CREATE POLICY "signed in can track visit" ON public.page_visits FOR INSERT TO authenticated
  WITH CHECK (char_length(session_id) BETWEEN 1 AND 100 AND char_length(page_path) BETWEEN 1 AND 300);
REVOKE ALL ON public.page_visits FROM anon;

CREATE OR REPLACE FUNCTION public.get_visitor_stats(_today_start timestamptz)
RETURNS TABLE (total_visits bigint, today_visits bigint, active_now bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT
    count(DISTINCT session_id),
    count(DISTINCT session_id) FILTER (WHERE created_at >= _today_start),
    count(DISTINCT session_id) FILTER (WHERE created_at >= now() - interval '2 minutes')
  FROM public.page_visits
$$;
REVOKE EXECUTE ON FUNCTION public.get_visitor_stats(timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_visitor_stats(timestamptz) TO authenticated;

-- ===== live_exams: status follows the schedule on the server, no open updates =====
DROP POLICY IF EXISTS "signed in can sync live status" ON public.live_exams;

CREATE OR REPLACE FUNCTION public.sync_live_exam_status(_live_exam_id uuid)
RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_status text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not authenticated';
  END IF;
  UPDATE public.live_exams le
  SET status = CASE WHEN now() >= le.end_time THEN 'ended'
                    WHEN now() >= le.start_time THEN 'live'
                    ELSE 'scheduled' END
  WHERE le.id = _live_exam_id
    AND le.status <> 'ended'
  RETURNING le.status INTO v_status;
  RETURN v_status;
END; $$;
REVOKE EXECUTE ON FUNCTION public.sync_live_exam_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_live_exam_status(uuid) TO authenticated;

-- ===== avatars files: owner folder only =====
DROP POLICY IF EXISTS "Avatars are publicly accessible" ON storage.objects;
CREATE POLICY "Users read own avatar" ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id = 'avatars' AND (select auth.uid())::text = (storage.foldername(name))[1]);