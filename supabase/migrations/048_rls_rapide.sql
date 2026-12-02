-- 048 — La RLS calculée UNE fois par requête, plus une fois par ligne
-- (02/12/2026, panne du lundi 30/11).
--
-- Le 30/11 entre 14h00 et 14h03 (Bruxelles), une trentaine de lectures de
-- `prospect_action_state` ont fini en 500 « canceling statement due to
-- statement timeout » (8 s pour `authenticated`) : toute l'équipe connectée à
-- la fois. Mesuré le 02/12 au soir, base calme (EXPLAIN ANALYZE, médiane de 5,
-- la requête de /prospects) : admin 1 356 ms, Collins 2 816 ms, Meryem 883 ms.
--
-- Cause : `prospects_select` = `can_see_prospect(owner_id)`, évaluée À CHAQUE
-- LIGNE, et chaque appel relance is_member(), is_admin(), partage_equipe() et
-- encadre() — quatre lectures de crm_users / supervision. Les policies SELECT
-- de activities, tasks et emails font un EXISTS sur prospects, qui rejoue
-- cette RLS pour CHAQUE activité, relance et e-mail ; la vue fait quatre
-- LATERAL par fiche.
--
-- Le remède : la règle de visibilité vit dans UNE fonction,
-- `mes_proprietaires_visibles()`, qui rend la liste des responsables dont
-- l'appelant voit les fiches. Les policies l'appellent sous `(select …)` :
-- Postgres en fait un InitPlan, calculé une fois par requête.
--
-- Visibilité STRICTEMENT identique pour chaque compte — prouvé par la recette
-- `supabase/recettes/048_assembler.sh` (comparaison avant / après, compte par
-- compte, table par table, contenu compris).
--
-- Ce qui ne bouge PAS : les policies INSERT / UPDATE / DELETE, la vue
-- `prospect_action_state`, la vue `meetings_visibles` (le masquage « Occupé »),
-- `partage_equipe` et `encadre` (corps inchangés — elles servent aussi
-- `objectifs_select`), la recopie TypeScript `lib/crm/access.ts`.
--
-- ⚠ Postgres applique la policy SELECT à la NOUVELLE ligne d'un UPDATE : changer
-- `prospects_select` touche donc aussi les écritures. La logique étant
-- identique, rien ne bouge — la recette rejoue les écritures de la 020/021.
--
-- Défaire : remettre `prospects_select` à `can_see_prospect(owner_id)`, le
-- corps 021 de `can_see_prospect`, `meetings_select` à
-- `is_member() and (is_admin() or owner_id = auth.uid() or
-- partage_equipe(owner_id) or encadre(owner_id))`, les policies de tasks et
-- emails sans `(select …)`, et `statement_timeout` à 8s.

-- 1. LA règle, une seule fois ----------------------------------------------
-- Rend :
--   · '{}'  — pas membre actif (compte inactif, inconnu, pas de jeton) ;
--   · NULL  — admin actif : « tout » (les policies testent is_admin() d'abord) ;
--   · sinon moi, mes co-porteurs (partage_equipe : réciproque, commerciaux
--     actifs et cochés des deux côtés) et mes encadrés (encadre : orienté,
--     un seul saut).
-- Elle COMPOSE partage_equipe() et encadre() au lieu de les recopier : leurs
-- conditions restent écrites une fois. crm_users compte une poignée de lignes,
-- et la fonction ne tourne qu'une fois par requête.
create or replace function public.mes_proprietaires_visibles()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select case
    when not public.is_member() then '{}'::uuid[]
    when public.is_admin() then null
    else array(
      select u.id
        from public.crm_users u
       where u.id = auth.uid()
          or public.partage_equipe(u.id)
          or public.encadre(u.id)
    )
  end;
$$;

comment on function public.mes_proprietaires_visibles() is
  'LA règle de visibilité des fiches (048) : les owner_id que l''appelant voit. '
  '''{}'' = rien (pas membre actif), NULL = tout (admin), sinon moi + partage_equipe + encadre. '
  'Appelée sous (select …) dans les policies : une fois par requête. Recopie TS : lib/crm/access.ts.';

revoke all on function public.mes_proprietaires_visibles() from public, anon;
grant execute on function public.mes_proprietaires_visibles() to authenticated, service_role;

-- 2. can_see_prospect s'appuie dessus (même signature, mêmes droits) ---------
-- Aucune policy ne l'appelle plus ; elle reste pour qui l'appellerait.
-- Admin → vrai ; non membre → faux ; fiche sans responsable pour un
-- non-admin → NULL (comme avant : `null = any(…)`).
create or replace function public.can_see_prospect(p_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case when v is null then true else p_owner = any (v) end
    from (select public.mes_proprietaires_visibles() as v) x;
$$;

-- 3. Les policies SELECT ------------------------------------------------------
-- `alter policy` : rôles et nom inchangés, pas de fenêtre sans policy.
-- ⚠ Le `::uuid[]` n'est pas décoratif : sans lui, `any ((select …))` est lu
-- comme `ANY (sous-requête)` (des parenthèses en plus restent une sous-requête
-- pour la grammaire) et Postgres compare uuid à uuid[] (42883). Avec, c'est
-- une expression tableau, calculée une fois (InitPlan).
alter policy prospects_select on public.prospects
  using ((select public.is_admin())
         or owner_id = any ((select public.mes_proprietaires_visibles())::uuid[]));

-- La même règle — elle recopiait celle de can_see_prospect.
alter policy meetings_select on public.meetings
  using ((select public.is_admin())
         or owner_id = any ((select public.mes_proprietaires_visibles())::uuid[]));

-- Logique inchangée : les appels sans argument passent sous (select …).
-- activities_select (EXISTS sur prospects seul) n'a rien à envelopper.
alter policy tasks_select on public.tasks
  using ((select public.is_member())
         and ((select public.is_admin())
              or assignee_id = (select auth.uid())
              or created_by = (select auth.uid())
              or exists (select 1 from public.prospects c where c.id = tasks.prospect_id)));

-- owns_mailbox(mailbox) dépend de la ligne : il reste évalué par ligne.
alter policy emails_select on public.emails
  using ((select public.is_member())
         and ((select public.is_admin())
              or exists (select 1 from public.prospects c where c.id = emails.prospect_id)
              or public.owns_mailbox(mailbox)));

-- 4. Le filet ------------------------------------------------------------------
-- 15 s au lieu de 8 s. PostgREST garde en cache les réglages du rôle qu'il
-- emprunte : le `notify` les lui fait relire.
alter role authenticated set statement_timeout = '15s';
notify pgrst, 'reload config';
