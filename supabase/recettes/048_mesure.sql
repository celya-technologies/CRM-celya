-- Mesure de prospect_action_state, telle que /prospects l'appelle (PostgREST :
-- les colonnes de LAST_ACTION_SELECT, limit 2000), sous la RLS de chaque compte.
-- Lecture seule. 5 passages par compte, temps d'exécution du moteur (EXPLAIN
-- ANALYZE). Rejouable avant et après la 048 : c'est la même requête.
create function pg_temp.mesure048(p_sub uuid, p_n int) returns jsonb language plpgsql as $m$
declare
  t numeric[] := '{}';
  plan jsonb;
  lignes bigint;
begin
  for i in 1 .. p_n loop
    perform set_config('request.jwt.claims', json_build_object('sub', p_sub, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    execute 'explain (analyze, format json) select prospect_id, last_kind, last_at, last_email_sent_at, last_reply_at, last_outcome, last_text, last_no_answer_streak from public.prospect_action_state limit 2000'
      into plan;
    execute 'reset role';
    t := t || (plan->0->>'Execution Time')::numeric;
    lignes := (plan->0->'Plan'->>'Actual Rows')::bigint;
  end loop;
  return jsonb_build_object(
    'lignes', lignes,
    'ms_mediane', round((select percentile_cont(0.5) within group (order by x) from unnest(t) x)::numeric, 1),
    'ms_min', round((select min(x) from unnest(t) x), 1),
    'ms_max', round((select max(x) from unnest(t) x), 1));
end $m$;
select u.full_name, u.role, u.is_active, pg_temp.mesure048(u.id, 5) as mesure
  from public.crm_users u
 where u.id in ('b3fdb505-76b0-4541-84ec-21b330afe58d',  -- Bora (admin)
                'fc088df7-6bd5-4d28-b10a-417483964a9f',  -- Collins
                '40e345c5-1adb-4e43-a89d-74303d473ad0')  -- Meryem
 order by u.role, u.full_name;
