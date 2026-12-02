-- Recette 048 — la RLS calculée une fois par requête.
-- Assemblée par 048_assembler.sh : ce corps, la migration 048 VERBATIM à la
-- place du marqueur, puis l'exception finale (rapport + ROLLBACK garanti).
--
-- EN PARTIES (une transaction chacune : l'outil MCP coupe à 60 s, et un
-- instantané « avant » complet de 11 sujets en coûte plus sous l'ancienne
-- RLS) : `visibilite` (une liste de sujets), `ecritures` (les 30 essais),
-- `temps` (avant ET après dans la même transaction). Chaque partie rejoue
-- avant → migration → après → comparaison → ROLLBACK sur SON instantané ;
-- les contrôles de forme (policies, fonctions, réglage) tournent partout.
--
-- DIFFÉRENTIELLE, et en REPEATABLE READ : « avant » et « après » lisent le
-- MÊME instantané — une saisie d'un étudiant pendant la recette ne peut pas
-- passer pour une différence. Les phases lentes (avant) passent AVANT tout
-- DDL : les verrous de `alter policy` ne sont tenus que pendant la phase
-- « après », rapide par construction.
set transaction isolation level repeatable read;
set local lock_timeout = '3s';
set local statement_timeout = '58s';
select set_config('recette.partie', '@@PARTIE@@', true),
       set_config('recette.sujets', '@@SUJETS@@', true);

create function pg_temp.verifie(p_nom text, p_ok boolean, p_detail text default null)
returns void language plpgsql as $v$
begin
  if coalesce(p_ok, false) then
    perform set_config('recette.ok', (coalesce(nullif(current_setting('recette.ok', true), ''), '0')::int + 1)::text, true);
    perform set_config('recette.log', coalesce(current_setting('recette.log', true), '') || E'\n OK    ' || p_nom, true);
  else
    perform set_config('recette.ko', (coalesce(nullif(current_setting('recette.ko', true), ''), '0')::int + 1)::text, true);
    perform set_config('recette.log', coalesce(current_setting('recette.log', true), '') || E'\n FAUTE ' || p_nom || coalesce(' — ' || p_detail, ''), true);
  end if;
end $v$;
create function pg_temp.info(p text) returns void language sql as $i$
  select set_config('recette.log', coalesce(current_setting('recette.log', true), '') || E'\n  info  ' || p, true);
$i$;

-- Les sujets : les 8 comptes de crm_users (admin actif, admin INACTIF,
-- Collins et Nathan — co-porteurs et encadrants —, les quatre étudiants),
-- plus un jeton sans `sub`, un `sub` inconnu, et `anon`.
create temp table sujets048 (qui text primary key, sub uuid, role text) on commit drop;
insert into sujets048
  select coalesce(u.full_name, u.email), u.id, 'authenticated' from public.crm_users u;
insert into sujets048 values
  ('(jeton sans sub)', null, 'authenticated'),
  ('(sub inconnu)', '00000000-0000-4000-8000-000000000048', 'authenticated'),
  ('(anon)', null, 'anon');
delete from sujets048
 where current_setting('recette.partie') <> 'visibilite'
    or not (qui = any (string_to_array(current_setting('recette.sujets'), ';')));

-- Ce que voit un sujet : par relation, le nombre de lignes et l'empreinte md5
-- de leur CONTENU entier (t::text), dans l'ordre de la clé. Un refus est noté.
create function pg_temp.vue048(p_sub uuid, p_role text) returns jsonb language plpgsql as $f$
declare
  res jsonb := '{}';
  rel text; n bigint; h text;
begin
  foreach rel in array array['prospects','activities','tasks','emails','meetings','meetings_visibles','prospect_action_state'] loop
    begin
      perform set_config('request.jwt.claims',
        (case when p_sub is null then json_build_object('role', p_role)
              else json_build_object('sub', p_sub, 'role', p_role) end)::text, true);
      execute format('set local role %I', p_role);
      execute format('select count(*), md5(coalesce(string_agg(t::text, %L order by t.%I), %L)) from public.%I t',
                     '|', case when rel = 'prospect_action_state' then 'prospect_id' else 'id' end, '', rel)
        into n, h;
      execute 'reset role';
      res := res || jsonb_build_object(rel, jsonb_build_object('n', n, 'md5', h));
    exception when others then
      res := res || jsonb_build_object(rel, jsonb_build_object('refus', sqlstate));
    end;
  end loop;
  return res;
end $f$;

-- can_see_prospect, responsable par responsable (fiche sans responsable et
-- responsable inconnu compris) — la fonction reste, elle doit rendre pareil.
create function pg_temp.voit048(p_sub uuid) returns jsonb language plpgsql as $f$
declare res jsonb;
begin
  perform set_config('request.jwt.claims',
    (case when p_sub is null then json_build_object('role', 'authenticated')
          else json_build_object('sub', p_sub, 'role', 'authenticated') end)::text, true);
  select jsonb_object_agg(coalesce(o::text, 'null'), coalesce(public.can_see_prospect(o)::text, 'NULL'))
    into res
    from (select id as o from public.crm_users
          union all select null
          union all select '00000000-0000-4000-8000-000000000048'::uuid) x;
  return res;
end $f$;

-- Une écriture tentée SOUS la RLS d'un compte, dans une sous-transaction
-- TOUJOURS annulée : rien ne reste, même dans la transaction de la recette.
create function pg_temp.essai048(p_sub uuid, p_sql text) returns text language plpgsql as $e$
declare n bigint; r text;
begin
  begin
    perform set_config('request.jwt.claims', json_build_object('sub', p_sub, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    execute p_sql;
    get diagnostics n = row_count;
    raise exception using errcode = 'ZZ999', message = n::text;
  exception when others then
    r := case when sqlstate = 'ZZ999' then 'lignes:' || sqlerrm else 'refus:' || sqlstate end;
  end;
  return r;
end $e$;

-- La mesure (la requête de /prospects : LAST_ACTION_SELECT, limit 2000).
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

-- Les écritures de la 020 (binôme Collins / Nathan) et de la 021
-- (Collins encadre Meryem), avec l'attendu écrit en clair.
create temp table essais048 (num text primary key, qui text, sub uuid, sql text, attendu text, avant text, apres text) on commit drop;
do $ids$
declare
  bora    constant uuid := 'b3fdb505-76b0-4541-84ec-21b330afe58d';
  inactif constant uuid := 'b0000000-0000-4000-8000-00000000ad01';
  collins constant uuid := 'fc088df7-6bd5-4d28-b10a-417483964a9f';
  nathan  constant uuid := 'f9d07f3f-daea-46b8-ae6c-b9380444be4b';
  meryem  constant uuid := '40e345c5-1adb-4e43-a89d-74303d473ad0';
  hakim   constant uuid := 'afa7eb3d-b3cd-45d9-bac7-ae437757e0c9';
  b_f uuid; c_f uuid; n_f uuid; m_f uuid; h_f uuid;
  c_t uuid; n_t uuid; c_a uuid; n_a uuid; n_m uuid; m_e uuid;
begin
  select id into b_f from public.prospects where owner_id = bora    order by created_at, id limit 1;
  select id into c_f from public.prospects where owner_id = collins order by created_at, id limit 1;
  select id into n_f from public.prospects where owner_id = nathan  order by created_at, id limit 1;
  select id into m_f from public.prospects where owner_id = meryem  order by created_at, id limit 1;
  select id into h_f from public.prospects where owner_id = hakim   order by created_at, id limit 1;
  select t.id into c_t from public.tasks t join public.prospects p on p.id = t.prospect_id
   where t.assignee_id = collins and p.owner_id = collins order by t.created_at, t.id limit 1;
  select t.id into n_t from public.tasks t where t.assignee_id = nathan and t.prospect_id is not null order by t.created_at, t.id limit 1;
  select a.id into c_a from public.activities a join public.prospects p on p.id = a.prospect_id
   where a.author_id = collins and p.owner_id = collins order by a.occurred_at, a.id limit 1;
  select a.id into n_a from public.activities a where a.author_id = nathan order by a.occurred_at, a.id limit 1;
  select m.id into n_m from public.meetings m where m.owner_id = nathan order by m.starts_at, m.id limit 1;
  select e.id into m_e from public.emails e join public.prospects p on p.id = e.prospect_id
   where p.owner_id = meryem order by e.received_at, e.id limit 1;

  perform pg_temp.verifie('données des essais : toutes les lignes témoins existent',
    num_nulls(b_f, c_f, n_f, m_f, h_f, c_t, n_t, c_a, n_a, n_m, m_e) = 0,
    format('%s %s %s %s %s %s %s %s %s %s %s', b_f, c_f, n_f, m_f, h_f, c_t, n_t, c_a, n_a, n_m, m_e));

  insert into essais048 (num, qui, sub, sql, attendu) values
  -- Collins : co-porteur (020) de Nathan, encadrant (021) de Meryem
  ('e01', 'Collins modifie SA fiche',                       collins, format('update public.prospects set notes = notes where id = %L', c_f), 'lignes:1'),
  ('e02', 'Collins modifie la fiche de Nathan (020)',       collins, format('update public.prospects set notes = notes where id = %L', n_f), 'lignes:0'),
  ('e03', 'Collins modifie la fiche de Meryem (021)',       collins, format('update public.prospects set notes = notes where id = %L', m_f), 'lignes:0'),
  ('e04', 'Collins s''attribue la fiche de Meryem',         collins, format('update public.prospects set owner_id = %L where id = %L', collins, m_f), 'lignes:0'),
  ('e05', 'Collins supprime la fiche de Meryem',            collins, format('delete from public.prospects where id = %L', m_f), 'lignes:0'),
  ('e06', 'Collins note sur la fiche de Meryem',            collins, format('insert into public.activities (prospect_id, author_id, type, subject, is_exchange, is_draft) values (%L, %L, ''note'', ''ZZ Recette 048'', false, false)', m_f, collins), 'refus:42501'),
  ('e07', 'Collins note sur la fiche de Nathan',            collins, format('insert into public.activities (prospect_id, author_id, type, subject, is_exchange, is_draft) values (%L, %L, ''note'', ''ZZ Recette 048'', false, false)', n_f, collins), 'refus:42501'),
  ('e08', 'Collins note sur SA fiche',                      collins, format('insert into public.activities (prospect_id, author_id, type, subject, is_exchange, is_draft) values (%L, %L, ''note'', ''ZZ Recette 048'', false, false)', c_f, collins), 'lignes:1'),
  ('e09', 'Collins pose une relance chez Meryem',           collins, format('insert into public.tasks (prospect_id, title, due_at, assignee_id, created_by) values (%L, ''ZZ Recette 048'', now() + interval ''3 days'', %L, %L)', m_f, collins, collins), 'refus:42501'),
  ('e10', 'Collins pose une relance sur SA fiche',          collins, format('insert into public.tasks (prospect_id, title, due_at, assignee_id, created_by) values (%L, ''ZZ Recette 048'', now() + interval ''3 days'', %L, %L)', c_f, collins, collins), 'lignes:1'),
  ('e11', 'Collins re-date la relance de Nathan',           collins, format('update public.tasks set due_at = due_at where id = %L', n_t), 'lignes:0'),
  ('e12', 'Collins pousse SA relance chez Nathan',          collins, format('update public.tasks set prospect_id = %L where id = %L', n_f, c_t), 'refus:42501'),
  ('e13', 'Collins pousse SA note chez Meryem',             collins, format('update public.activities set prospect_id = %L where id = %L', m_f, c_a), 'refus:42501'),
  ('e14', 'Collins réécrit la note de Nathan',              collins, format('update public.activities set subject = subject where id = %L', n_a), 'lignes:0'),
  ('e15', 'Collins pose un RDV chez Meryem',                collins, format('insert into public.meetings (owner_id, prospect_id, kind, title, starts_at, ends_at, created_by) values (%L, %L, ''prospect'', ''ZZ Recette 048'', now() + interval ''30 days'', now() + interval ''30 days 1 hour'', %L)', collins, m_f, collins), 'refus:42501'),
  ('e16', 'Collins confirme le RDV de Nathan',              collins, format('update public.meetings set notes = notes where id = %L', n_m), 'lignes:0'),
  ('e17', 'Collins insère un e-mail chez Meryem',           collins, format('insert into public.emails (prospect_id, direction, from_email, subject, message_id, received_at) values (%L, ''sortant'', ''zz@celya.test'', ''ZZ Recette 048'', ''<zz-recette-048@celya.test>'', now())', m_f), 'refus:42501'),
  ('e18', 'Collins décoche son propre voit_equipe',         collins, format('update public.crm_users set voit_equipe = false where id = %L', collins), 'refus:P0001'),
  -- Meryem (étudiante, encadrée) : ne voit et n'écrit que chez elle
  ('e19', 'Meryem modifie SA fiche',                        meryem,  format('update public.prospects set notes = notes where id = %L', m_f), 'lignes:1'),
  ('e20', 'Meryem modifie la fiche de son encadrant',       meryem,  format('update public.prospects set notes = notes where id = %L', c_f), 'lignes:0'),
  ('e21', 'Meryem modifie la fiche d''un autre étudiant',   meryem,  format('update public.prospects set notes = notes where id = %L', h_f), 'lignes:0'),
  ('e22', 'Meryem note sur la fiche de Collins',            meryem,  format('insert into public.activities (prospect_id, author_id, type, subject, is_exchange, is_draft) values (%L, %L, ''note'', ''ZZ Recette 048'', false, false)', c_f, meryem), 'refus:42501'),
  ('e23', 'Meryem s''inscrit un encadrement',               meryem,  format('insert into public.supervision (encadrant_id, commercial_id) values (%L, %L)', meryem, hakim), 'refus:42501'),
  ('e24', 'Meryem se libère de son encadrement',            meryem,  format('delete from public.supervision where commercial_id = %L', meryem), 'lignes:0'),
  ('e25', 'Hakim modifie la fiche de Meryem',               hakim,   format('update public.prospects set notes = notes where id = %L', m_f), 'lignes:0'),
  -- L'admin : tout ; l'admin INACTIF : rien
  ('e26', 'Bora modifie la fiche de Meryem',                bora,    format('update public.prospects set notes = notes where id = %L', m_f), 'lignes:1'),
  ('e27', 'Bora rattache un e-mail de Meryem à sa fiche',   bora,    format('update public.emails set prospect_id = %L where id = %L', b_f, m_e), 'lignes:1'),
  ('e28', 'Bora note sur la fiche de Nathan',               bora,    format('insert into public.activities (prospect_id, author_id, type, subject, is_exchange, is_draft) values (%L, %L, ''note'', ''ZZ Recette 048'', false, false)', n_f, bora), 'lignes:1'),
  ('e29', 'l''admin inactif modifie une fiche de Bora',     inactif, format('update public.prospects set notes = notes where id = %L', b_f), 'lignes:0'),
  ('e30', 'l''admin inactif note sur une fiche de Bora',    inactif, format('insert into public.activities (prospect_id, author_id, type, subject, is_exchange, is_draft) values (%L, %L, ''note'', ''ZZ Recette 048'', false, false)', b_f, inactif), 'refus:42501');
end $ids$;
delete from essais048 where current_setting('recette.partie') <> 'ecritures';

-- === AVANT ===================================================================
create temp table avant048 on commit drop as
  select s.qui, pg_temp.vue048(s.sub, s.role) as vue,
         case when s.role = 'anon' then null else pg_temp.voit048(s.sub) end as voit
    from sujets048 s;
do $a$ declare r record; begin
  for r in select num, sub, sql from essais048 order by num loop
    update essais048 set avant = pg_temp.essai048(r.sub, r.sql) where num = r.num;
  end loop;
end $a$;
create temp table politiques_avant048 on commit drop as
  select tablename, policyname, cmd, roles::text, qual, with_check
    from pg_policies where schemaname = 'public' and cmd <> 'SELECT';
create temp table temps_avant048 on commit drop as
  select u.full_name as qui, pg_temp.mesure048(u.id, 5) as mesure
    from public.crm_users u
   where u.id in ('b3fdb505-76b0-4541-84ec-21b330afe58d', 'fc088df7-6bd5-4d28-b10a-417483964a9f', '40e345c5-1adb-4e43-a89d-74303d473ad0')
     and current_setting('recette.partie') = 'temps';

-- @@MIGRATION_048@@

-- === APRÈS ===================================================================
create temp table apres048 on commit drop as
  select s.qui, pg_temp.vue048(s.sub, s.role) as vue,
         case when s.role = 'anon' then null else pg_temp.voit048(s.sub) end as voit
    from sujets048 s;
do $a$ declare r record; begin
  for r in select num, sub, sql from essais048 order by num loop
    update essais048 set apres = pg_temp.essai048(r.sub, r.sql) where num = r.num;
  end loop;
end $a$;
create temp table temps_apres048 on commit drop as
  select u.full_name as qui, pg_temp.mesure048(u.id, 5) as mesure
    from public.crm_users u
   where u.id in ('b3fdb505-76b0-4541-84ec-21b330afe58d', 'fc088df7-6bd5-4d28-b10a-417483964a9f', '40e345c5-1adb-4e43-a89d-74303d473ad0')
     and current_setting('recette.partie') = 'temps';

do $verif$
declare
  r record; rel text; d text;
begin
  perform pg_temp.info(format('partie %s — sujets : %s ; essais : %s ; mesures : %s',
    current_setting('recette.partie'),
    coalesce((select string_agg(qui, ', ' order by qui) from avant048), 'aucun'),
    (select count(*) from essais048), (select count(*) from temps_apres048)));
  perform pg_temp.verifie(format('partie %s : la liste des sujets demandés est entièrement couverte', current_setting('recette.partie')),
    current_setting('recette.partie') <> 'visibilite'
    or (select count(*) from avant048) = cardinality(string_to_array(current_setting('recette.sujets'), ';')));
  perform pg_temp.verifie('instantané unique : la recette tourne en REPEATABLE READ',
    current_setting('transaction_isolation') = 'repeatable read', current_setting('transaction_isolation'));

  -- 1. La visibilité, compte par compte, relation par relation
  for r in select a.qui, a.vue as va, p.vue as vp, a.voit as ca, p.voit as cp
             from avant048 a join apres048 p using (qui) order by a.qui loop
    perform pg_temp.verifie(format('visibilité identique — %s (7 relations, contenu compris)', r.qui),
      r.va = r.vp,
      (select string_agg(k || ' ' || (r.va->k)::text || ' → ' || (r.vp->k)::text, ' ; ')
         from jsonb_object_keys(r.va) k where r.va->k is distinct from r.vp->k));
    perform pg_temp.info(format('%s : %s', r.qui,
      (select string_agg(k || ' ' || coalesce(r.vp->k->>'n', 'refus ' || (r.vp->k->>'refus')), ' · ' order by k)
         from jsonb_object_keys(r.vp) k)));
    if r.ca is not null then
      perform pg_temp.verifie(format('can_see_prospect identique — %s (chaque responsable, null et inconnu compris)', r.qui),
        r.ca = r.cp, (r.ca)::text || ' → ' || (r.cp)::text);
    end if;
  end loop;

  -- 2. Les écritures 020 / 021 : l'attendu, et pareil qu'avant
  for r in select * from essais048 order by num loop
    perform pg_temp.verifie(format('écriture %s — %s : %s (avant : %s)', r.num, r.qui, r.attendu, r.avant),
      r.apres = r.attendu and r.avant = r.attendu, 'obtenu ' || coalesce(r.apres, 'NULL'));
  end loop;

  -- 3. Les policies d'écriture n'ont pas bougé
  select string_agg(coalesce(a.policyname, p.policyname), ', ') into d
    from politiques_avant048 a
    full join (select tablename, policyname, cmd, roles::text as roles, qual, with_check
                 from pg_policies where schemaname = 'public' and cmd <> 'SELECT') p
      using (tablename, policyname)
   where row(a.cmd, a.roles, a.qual, a.with_check) is distinct from row(p.cmd, p.roles, p.qual, p.with_check);
  perform pg_temp.verifie('aucune policy INSERT / UPDATE / DELETE / ALL modifiée', d is null, d);

  -- 4. La forme des policies SELECT
  perform pg_temp.verifie('prospects_select et meetings_select appellent mes_proprietaires_visibles sous (select …)',
    (select count(*) from pg_policies where schemaname = 'public'
       and policyname in ('prospects_select', 'meetings_select')
       and qual like '%( SELECT mes_proprietaires_visibles() AS mes_proprietaires_visibles)%'
       and qual like '%( SELECT is_admin() AS is_admin)%') = 2);
  perform pg_temp.verifie('la règle ne vit plus dans aucune policy (ni can_see_prospect, ni partage_equipe, ni encadre sur prospects/meetings)',
    not exists (select 1 from pg_policies where schemaname = 'public'
                 and tablename in ('prospects', 'meetings', 'activities', 'tasks', 'emails')
                 and (qual ~ 'can_see_prospect|partage_equipe|encadre'
                      or coalesce(with_check, '') ~ 'can_see_prospect|partage_equipe|encadre')));
  perform pg_temp.verifie('tasks_select et emails_select : is_member / is_admin / auth.uid sous (select …)',
    (select count(*) from pg_policies where schemaname = 'public'
       and policyname in ('tasks_select', 'emails_select')
       and qual like '%( SELECT is_member() AS is_member)%'
       and qual not like '%AND is_admin()%' and qual not like '%(is_admin() OR%'
       and qual not like '%= auth.uid()%') = 2);
  perform pg_temp.verifie('les rôles des policies SELECT sont inchangés (meetings : public ; les autres : authenticated)',
    (select string_agg(tablename || ':' || roles::text, ',' order by tablename) from pg_policies
      where schemaname = 'public' and policyname in ('prospects_select','meetings_select','tasks_select','emails_select','activities_select'))
    = 'activities:{authenticated},emails:{authenticated},meetings:{public},prospects:{authenticated},tasks:{authenticated}');

  -- 5. La fonction
  perform pg_temp.verifie('mes_proprietaires_visibles : STABLE, SECURITY DEFINER, search_path=public',
    exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public' and p.proname = 'mes_proprietaires_visibles'
               and p.provolatile = 's' and p.prosecdef and p.proconfig = array['search_path=public']));
  perform pg_temp.verifie('mes_proprietaires_visibles : exécutable par authenticated et service_role, PAS par anon ni public',
    has_function_privilege('authenticated', 'public.mes_proprietaires_visibles()', 'execute')
    and has_function_privilege('service_role', 'public.mes_proprietaires_visibles()', 'execute')
    and not has_function_privilege('anon', 'public.mes_proprietaires_visibles()', 'execute'));
  perform pg_temp.verifie('can_see_prospect : même signature, STABLE, SECURITY DEFINER, mêmes droits (pas anon)',
    exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public' and p.proname = 'can_see_prospect' and p.provolatile = 's' and p.prosecdef)
    and has_function_privilege('authenticated', 'public.can_see_prospect(uuid)', 'execute')
    and not has_function_privilege('anon', 'public.can_see_prospect(uuid)', 'execute'));

  -- 6. Le filet
  perform pg_temp.verifie('statement_timeout de authenticated = 15s',
    exists (select 1 from pg_db_role_setting s join pg_roles ro on ro.oid = s.setrole
             where ro.rolname = 'authenticated' and s.setdatabase = 0
               and 'statement_timeout=15s' = any (s.setconfig)));

  -- 7. Les temps
  for r in select a.qui, a.mesure as av, p.mesure as ap from temps_avant048 a join temps_apres048 p using (qui) order by a.qui loop
    perform pg_temp.info(format('temps %s : %s ms → %s ms (médiane de 5 ; min %s, max %s ; %s lignes)',
      r.qui, r.av->>'ms_mediane', r.ap->>'ms_mediane', r.ap->>'ms_min', r.ap->>'ms_max', r.ap->>'lignes'));
    if r.qui ~* '^(bora|collins)' then
      perform pg_temp.verifie(format('prospect_action_state sous 300 ms — %s', r.qui),
        (r.ap->>'ms_mediane')::numeric < 300, (r.ap->>'ms_mediane') || ' ms');
    end if;
  end loop;
end $verif$;
