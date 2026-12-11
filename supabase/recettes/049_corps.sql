-- ============================================================
-- Recette 049 — corps (assertions). NE S'EXÉCUTE PAS SEUL.
-- Assemblé par supabase/recettes/049_assembler.sh : baseline → migration 049
-- VERBATIM → ce corps (le jeu surPlace.cas.json injecté dans le bloc G)
-- → exception finale (rapport + rollback garanti).
-- Les identités se posent par request.jwt.claims (auth.uid / auth.role).
-- ============================================================

do $r$
declare
  bora    constant uuid := 'b3fdb505-76b0-4541-84ec-21b330afe58d';
  hakim   constant uuid := 'afa7eb3d-b3cd-45d9-bac7-ae437757e0c9';
  f_sp oid := 'public.sur_place_pour(uuid[], date, date)'::regprocedure;
  f_cl oid := 'public.classement_equipe(date, date)'::regprocedure;
  f_ov oid := 'public.admin_team_overview(timestamptz)'::regprocedure;
  v_n bigint;
  v_txt text;
  v_ok boolean;
begin
  -- A. La colonne canal ------------------------------------------------------
  perform pg_temp.verifie('colonne : activities.canal existe, NOT NULL, défaut telephone',
    exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'activities' and column_name = 'canal'
               and is_nullable = 'NO' and column_default like '%telephone%'));
  select count(*) into v_n from public.activities;
  perform pg_temp.verifie('colonne : aucune activité perdue (' || v_n || ')',
    v_n = (select n from baseline_049 where k = 'activites'));
  perform pg_temp.verifie('colonne : tout l''historique est au téléphone',
    not exists (select 1 from public.activities where canal <> 'telephone'),
    (select count(*)::text from public.activities where canal <> 'telephone'));
  perform pg_temp.verifie('colonne : la contrainte activities_canal_connu existe',
    exists (select 1 from pg_constraint where conname = 'activities_canal_connu'
             and conrelid = 'public.activities'::regclass));
  begin
    update public.activities set canal = 'visio'
     where id = (select id from public.activities order by occurred_at desc limit 1);
    perform pg_temp.verifie('colonne : un canal inconnu est REFUSÉ (23514)', false, 'accepté');
  exception when check_violation then
    perform pg_temp.verifie('colonne : un canal inconnu est REFUSÉ (23514)', true);
  end;

  -- B. La vue ---------------------------------------------------------------
  perform pg_temp.verifie('vue : security_invoker=on restaté',
    (select reloptions from pg_class where oid = 'public.prospect_action_state'::regclass) @> array['security_invoker=on'],
    (select reloptions::text from pg_class where oid = 'public.prospect_action_state'::regclass));
  select string_agg(attname, ',' order by attnum) into v_txt
    from pg_attribute where attrelid = 'public.prospect_action_state'::regclass and attnum > 0 and not attisdropped;
  perform pg_temp.verifie('vue : les huit colonnes d''avant, dans l''ordre, puis last_canal et last_contact_canal',
    v_txt = 'prospect_id,last_kind,last_at,last_email_sent_at,last_reply_at,last_outcome,last_text,last_no_answer_streak,last_canal,last_contact_canal', v_txt);
  perform pg_temp.verifie('vue : les huit colonnes d''avant, ligne à ligne, inchangées',
    (select md5(coalesce(jsonb_agg(to_jsonb(s) - 'last_canal' - 'last_contact_canal' order by s.prospect_id)::text, ''))
       from public.prospect_action_state s) = (select t from baseline_049_t where k = 'vue'));
  perform pg_temp.verifie('vue : last_contact_canal = telephone exactement pour les fiches qui ont un résultat noté',
    not exists (
      select 1 from public.prospect_action_state s
       where (s.last_contact_canal is not distinct from 'telephone')
          <> exists (select 1 from public.activities a where a.prospect_id = s.prospect_id
                      and not a.is_draft and a.outcome is not null)));
  perform pg_temp.verifie('vue : last_canal vaut telephone ou null (historique)',
    not exists (select 1 from public.prospect_action_state where last_canal is not null and last_canal <> 'telephone'));

  -- C. sur_place_pour : forme et droits --------------------------------------
  perform pg_temp.verifie('sur_place_pour : SECURITY DEFINER, search_path vide',
    (select prosecdef and proconfig = array['search_path=""'] from pg_proc where oid = f_sp));
  perform pg_temp.verifie('sur_place_pour : anon ne l''exécute PAS', not has_function_privilege('anon', f_sp, 'execute'));
  perform pg_temp.verifie('sur_place_pour : authenticated ne l''exécute PAS', not has_function_privilege('authenticated', f_sp, 'execute'));
  perform pg_temp.verifie('sur_place_pour : service_role l''exécute', has_function_privilege('service_role', f_sp, 'execute'));
  perform pg_temp.verifie('sur_place_pour : 0 pour toute l''équipe sur l''historique',
    not exists (select 1 from public.sur_place_pour(
      (select array_agg(id) from public.crm_users), '2026-01-01', (current_date + 1)) where sur_place <> 0));

  -- D. classement_equipe ------------------------------------------------------
  perform pg_temp.verifie('classement : SECURITY DEFINER', (select prosecdef from pg_proc where oid = f_cl));
  perform pg_temp.verifie('classement : anon ne l''exécute PAS', not has_function_privilege('anon', f_cl, 'execute'));
  perform pg_temp.verifie('classement : authenticated et service_role l''exécutent',
    has_function_privilege('authenticated', f_cl, 'execute') and has_function_privilege('service_role', f_cl, 'execute'));
  perform pg_temp.verifie('classement : sur_place est la DERNIÈRE colonne de sortie',
    (select proargnames[array_upper(proargnames, 1)] from pg_proc where oid = f_cl) = 'sur_place');
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform pg_temp.verifie('classement : les autres colonnes, ligne à ligne, inchangées (depuis le 2/11)',
    (select md5(coalesce(jsonb_agg(to_jsonb(c) - 'sur_place' order by c.user_id)::text, ''))
       from public.classement_equipe('2026-11-02', (current_date + 1)) c) = (select t from baseline_049_t where k = 'classement'));
  perform pg_temp.verifie('classement : sur_place = 0 pour tous (historique au téléphone)',
    not exists (select 1 from public.classement_equipe('2026-11-02', (current_date + 1)) where sur_place <> 0));
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  begin
    perform public.classement_equipe('2026-11-02', '2026-11-09');
    perform pg_temp.verifie('classement : un non-membre est refusé (42501)', false, 'accepté');
  exception when insufficient_privilege then
    perform pg_temp.verifie('classement : un non-membre est refusé (42501)', true);
  end;

  -- E. admin_team_overview ----------------------------------------------------
  perform pg_temp.verifie('équipe : anon ne l''exécute PAS', not has_function_privilege('anon', f_ov, 'execute'));
  perform pg_temp.verifie('équipe : sur_place est la DERNIÈRE colonne de sortie',
    (select proargnames[array_upper(proargnames, 1)] from pg_proc where oid = f_ov) = 'sur_place');
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', bora)::text, true);
  perform pg_temp.verifie('équipe : les autres colonnes, ligne à ligne, inchangées (tout l''historique)',
    (select md5(coalesce(jsonb_agg(to_jsonb(o) - 'sur_place' order by o.user_id)::text, ''))
       from public.admin_team_overview(null) o) = (select t from baseline_049_t where k = 'overview'));
  perform pg_temp.verifie('équipe : les autres colonnes inchangées (30 jours)',
    (select md5(coalesce(jsonb_agg(to_jsonb(o) - 'sur_place' order by o.user_id)::text, ''))
       from public.admin_team_overview(now() - interval '30 days') o) = (select t from baseline_049_t where k = 'overview30'));
  perform pg_temp.verifie('équipe : sur_place = 0 pour tous',
    not exists (select 1 from public.admin_team_overview(null) where sur_place <> 0));
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', hakim)::text, true);
  begin
    perform public.admin_team_overview(null);
    perform pg_temp.verifie('équipe : un commercial est refusé (42501)', false, 'accepté');
  exception when insufficient_privilege then
    perform pg_temp.verifie('équipe : un commercial est refusé (42501)', true);
  end;
  perform set_config('request.jwt.claims', '', true);

  -- F. La RLS ne change pas ---------------------------------------------------
  perform pg_temp.verifie('RLS : toutes les policies identiques (md5)',
    (select md5(string_agg(schemaname || tablename || policyname || cmd || array_to_string(roles, ',')
             || coalesce(qual, '') || coalesce(with_check, ''), '|' order by schemaname, tablename, policyname))
       from pg_policies) = (select t from baseline_049_t where k = 'policies'));
  perform pg_temp.verifie('RLS : activities garde la RLS activée',
    (select relrowsecurity from pg_class where oid = 'public.activities'::regclass));
end $r$;

-- G. Le jeu commun, en différentiel (les mêmes cas que test:canal).
do $fx$
  -- @@FIXTURE_SUR_PLACE@@
$fx$;
