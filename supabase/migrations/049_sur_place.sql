-- 049 — « Sur place » : le canal d'un résultat (10/12/2026, décision de Bora).
--
-- Les étudiants ne font pas que des appels : une partie de leurs contacts se
-- fait EN PERSONNE, dans le commerce. Les résultats restent les mêmes (pas
-- décroché — « patron absent » sur place —, à rappeler, intéressé, suivi par
-- email, pas intéressé), avec les mêmes règles ; seul le CANAL s'ajoute.
--
--   1. `activities.canal` — 'telephone' | 'sur_place', NON NULL, 'telephone'
--      par défaut : tout l'historique est au téléphone (valeur constante :
--      PG 11+ n'a pas à réécrire la table). Contrainte `activities_canal_connu`.
--   2. `prospect_action_state` — deux colonnes EN FIN de liste (un `create or
--      replace view` refuse de réordonner, 42P16) : `last_canal` (le canal de
--      la dernière action affichée, null pour un email) et
--      `last_contact_canal` (le canal du dernier RÉSULTAT noté — c'est lui
--      que le filtre « Contact » lit). `security_invoker = on` RESTATÉ.
--   3. `sur_place_pour` — le compteur « Sur place » : un résultat noté (même
--      règle que « appels » de `compteurs_pour` : non brouillon, avec un
--      résultat, sans RDV rattaché) dont le canal est « sur_place ». C'est un
--      « DONT » : « Appels » continue de compter tous les résultats notés,
--      téléphone ET sur place (Bora, 10/12). `compteurs_pour` N'EST PAS
--      touchée — la 045 la réécrit, les deux ne doivent pas se croiser.
--   4. `classement_equipe` et `admin_team_overview` gagnent `sur_place` (en
--      fin de colonnes). Un type de retour ne change pas par `create or
--      replace` (42P13) : drop + create dans la même transaction, droits
--      reposés. Corps identiques à ceux en ligne (relus le 10/12), à la
--      colonne près.
--
-- La RLS NE CHANGE PAS : aucune policy n'est touchée.
-- Indépendante des 042 à 048 : aucune ne touche ces objets.
-- Recopie TypeScript : lib/crm/canal.ts (libellés, filtre) et
-- lib/crm/compteurs.ts (`compterSurPlace`) ; même jeu de cas :
-- lib/crm/compteurs.cas.json (test:objectifs et recette 049).
--
-- Défaire : rejouer la vue de la 019, les deux fonctions d'avant (sans
-- sur_place), `drop function public.sur_place_pour`, puis
-- `alter table public.activities drop column canal`.

-- 1. La colonne ---------------------------------------------------------------

alter table public.activities
  add column if not exists canal text not null default 'telephone';

alter table public.activities
  add constraint activities_canal_connu check (canal in ('telephone', 'sur_place'));

comment on column public.activities.canal is
  'Le canal du contact : telephone (défaut, tout l''historique) ou sur_place (en personne, dans le commerce). Migration 049. Libellés : lib/crm/canal.ts.';

-- 2. La vue -------------------------------------------------------------------

create or replace view public.prospect_action_state
with (security_invoker = on) as
select p.id as prospect_id,
       ev.kind as last_kind,
       ev.at as last_at,
       sortants.last_email_sent_at,
       entrants.last_reply_at,
       ev.outcome as last_outcome,
       ev.texte as last_text,
       coalesce(sans_rep.n, 0::bigint)::integer as last_no_answer_streak,
       -- 049 : EN FIN de liste
       ev.canal as last_canal,
       resultat.canal as last_contact_canal
  from public.prospects p
  left join lateral (
    select events.kind, events.at, events.outcome, events.texte, events.canal
      from (
        select case
                 when a.type = 'rendez_vous'::public.activity_type then 'rendez_vous'::text
                 when a.type = 'email'::public.activity_type then 'email_sortant'::text
                 when a.is_exchange then 'echange'::text
                 when a.outcome = 'sans_reponse'::text then 'appel_sans_reponse'::text
                 else 'note_interne'::text
               end as kind,
               a.occurred_at as at,
               a.outcome,
               coalesce(nullif(btrim(a.subject), ''::text), left(a.body, 140)) as texte,
               a.canal
          from public.activities a
         where a.prospect_id = p.id and not a.is_draft
        union all
        select case
                 when e.direction = 'entrant'::public.email_direction then 'email_entrant'::text
                 else 'email_sortant'::text
               end,
               e.received_at,
               null::text,
               coalesce(nullif(btrim(e.subject), ''::text), left(e.body_text, 140)),
               null::text
          from public.emails e
         where e.prospect_id = p.id
      ) events
     order by events.at desc
     limit 1
  ) ev on true
  left join lateral (
    select count(*) as n
      from public.activities a
     where a.prospect_id = p.id
       and not a.is_draft
       and a.outcome = 'sans_reponse'::text
       and a.occurred_at > coalesce((
         select max(reel.at)
           from (
             select a2.occurred_at as at
               from public.activities a2
              where a2.prospect_id = p.id
                and not a2.is_draft
                and (a2.is_exchange or a2.type = any (array['email'::public.activity_type, 'rendez_vous'::public.activity_type]))
             union all
             select e2.received_at
               from public.emails e2
              where e2.prospect_id = p.id
           ) reel
       ), '-infinity'::timestamptz)
  ) sans_rep on true
  left join lateral (
    select max(e.received_at) as last_email_sent_at
      from public.emails e
     where e.prospect_id = p.id and e.direction = 'sortant'::public.email_direction
  ) sortants on true
  left join lateral (
    select max(e.received_at) as last_reply_at
      from public.emails e
     where e.prospect_id = p.id and e.direction = 'entrant'::public.email_direction
  ) entrants on true
  -- 049 : le canal du dernier RÉSULTAT noté (le « dernier contact »)
  left join lateral (
    select a.canal
      from public.activities a
     where a.prospect_id = p.id
       and not a.is_draft
       and a.outcome is not null
     order by a.occurred_at desc
     limit 1
  ) resultat on true;

-- 3. Le compteur « Sur place » -------------------------------------------------

create or replace function public.sur_place_pour(p_users uuid[], p_debut date, p_fin date)
returns table (user_id uuid, sur_place integer)
language sql
stable
security definer
set search_path = ''
as $$
  with bornes as (
    select (p_debut::timestamp at time zone 'Europe/Brussels') as d,
           (p_fin::timestamp at time zone 'Europe/Brussels') as f
  ),
  u as (select unnest(p_users) as id),
  a as (
    select a.author_id as id, count(*) as n
      from public.activities a, bornes b
     where a.author_id = any(p_users)
       and not coalesce(a.is_draft, false)
       and a.outcome is not null
       and a.meeting_id is null
       and a.canal = 'sur_place'
       and a.occurred_at >= b.d and a.occurred_at < b.f
     group by a.author_id
  )
  select u.id, coalesce(a.n, 0)::int
    from u left join a on a.id = u.id;
$$;

comment on function public.sur_place_pour(uuid[], date, date) is
  'Le compteur « Sur place » (049) : résultats notés EN PERSONNE (même règle que « appels » de compteurs_pour, canal = sur_place) sur [début, fin) en dates de Bruxelles. Un « dont » des appels. Recopie : lib/crm/compteurs.ts (compterSurPlace). Service_role seul.';

revoke all on function public.sur_place_pour(uuid[], date, date) from public, anon, authenticated;
grant execute on function public.sur_place_pour(uuid[], date, date) to service_role;

-- 4. Le classement --------------------------------------------------------------

drop function if exists public.classement_equipe(date, date);

create function public.classement_equipe(p_debut date, p_fin date)
returns table (
  user_id uuid,
  nom text,
  appels integer,
  reponses integer,
  interesses integer,
  rdv integer,
  essais integer,
  numeros integer,
  sur_place integer
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
#variable_conflict use_column
declare
  v_ids uuid[];
begin
  if not (public.is_member() or coalesce(auth.role(), '') = 'service_role') then
    raise exception 'classement_equipe : réservé aux membres actifs' using errcode = '42501';
  end if;
  if p_fin <= p_debut or p_fin - p_debut > 400 then
    raise exception 'classement_equipe : période invalide' using errcode = '22023';
  end if;
  select array_agg(c.id) into v_ids
    from public.crm_users c
   where c.is_active and c.role = 'commercial'
     and (exists (select 1 from public.objectifs o where o.user_id = c.id)
          or exists (select 1 from public.objectifs_periode o where o.user_id = c.id));
  if v_ids is null then return; end if;
  return query
    select k.user_id, coalesce(nullif(btrim(c.full_name), ''), split_part(c.email, '@', 1)),
           k.appels, k.reponses, k.interesses, k.rdv, k.essais, k.numeros,
           coalesce(s.sur_place, 0)
      from public.compteurs_pour(v_ids, p_debut, p_fin) k
      join public.crm_users c on c.id = k.user_id
      left join public.sur_place_pour(v_ids, p_debut, p_fin) s on s.user_id = k.user_id
     order by k.essais desc, k.rdv desc, k.reponses desc, k.appels desc, 2;
end;
$function$;

revoke all on function public.classement_equipe(date, date) from public, anon;
grant execute on function public.classement_equipe(date, date) to authenticated, service_role;

-- 5. L'équipe -------------------------------------------------------------------

drop function if exists public.admin_team_overview(timestamptz);

create function public.admin_team_overview(p_since timestamptz default null)
returns table (
  user_id uuid, email text, full_name text, role text, is_active boolean,
  must_change_password boolean, created_at timestamptz, last_sign_in_at timestamptz,
  mailbox text, mailbox_last_sync_at timestamptz, mailbox_error text,
  mailbox_has_credentials boolean, mcp_connected boolean, mcp_last_token_at timestamptz,
  prospects_total bigint, prospects_actifs bigint, notes bigint, appels_sans_reponse bigint,
  emails_envoyes bigint, reponses_recues bigint, rdv bigint, relances_faites bigint,
  relances_en_retard bigint, derniere_action timestamptz,
  sur_place bigint
)
language plpgsql
stable
security definer
set search_path = 'public'
as $function$
begin
  if not public.is_admin() then
    raise exception 'Réservé aux administrateurs.' using errcode = '42501';
  end if;

  return query
  select
    u.id,
    u.email,
    u.full_name,
    u.role::text,
    u.is_active,
    u.must_change_password,
    u.created_at,
    au.last_sign_in_at,
    a.email_address,
    a.last_sync_at,
    a.sync_error,
    a.credentials_secret_id is not null,
    exists (
      select 1 from public.mcp_oauth_tokens t
       where t.user_id = u.id and not t.revoked and t.expires_at > now()
    ),
    (select max(t.created_at) from public.mcp_oauth_tokens t
      where t.user_id = u.id and not t.revoked),
    (select count(*) from public.prospects p where p.owner_id = u.id),
    (select count(*) from public.prospects p
      where p.owner_id = u.id and p.status not in ('gagne','perdu')),
    (select count(*) from public.activities v
      where v.author_id = u.id and v.type = 'note' and not v.is_draft
        and v.outcome is distinct from 'sans_reponse'
        and (p_since is null or v.occurred_at >= p_since)),
    (select count(*) from public.activities v
      where v.author_id = u.id and v.outcome = 'sans_reponse' and not v.is_draft
        and (p_since is null or v.occurred_at >= p_since)),
    (select count(*) from public.activities v
      where v.author_id = u.id and v.type = 'email' and not v.is_draft
        and (p_since is null or v.occurred_at >= p_since)),
    (select count(*) from public.emails e
       join public.prospects p on p.id = e.prospect_id
      where p.owner_id = u.id and e.direction = 'entrant'
        and (p_since is null or e.received_at >= p_since)),
    (select count(*) from public.activities v
      where v.author_id = u.id and v.type = 'rendez_vous' and not v.is_draft
        and (p_since is null or v.occurred_at >= p_since)),
    (select count(*) from public.tasks k
      where k.assignee_id = u.id and k.status = 'fait'
        and (p_since is null or coalesce(k.completed_at, k.updated_at) >= p_since)),
    (select count(*) from public.tasks k
      where k.assignee_id = u.id and k.status = 'a_faire' and k.due_at < now()),
    greatest(
      (select max(v.occurred_at) from public.activities v
        where v.author_id = u.id and not v.is_draft),
      (select max(k.completed_at) from public.tasks k where k.assignee_id = u.id)
    ),
    -- 049 : les résultats notés EN PERSONNE (même règle que sur_place_pour)
    (select count(*) from public.activities v
      where v.author_id = u.id and v.canal = 'sur_place' and not v.is_draft
        and v.outcome is not null and v.meeting_id is null
        and (p_since is null or v.occurred_at >= p_since))
  from public.crm_users u
  left join auth.users au on au.id = u.id
  left join public.email_accounts a on a.user_id = u.id
  order by u.created_at;
end $function$;

revoke all on function public.admin_team_overview(timestamptz) from public, anon;
grant execute on function public.admin_team_overview(timestamptz) to authenticated, service_role;
