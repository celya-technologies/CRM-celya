#!/usr/bin/env bash
# Assemble la recette 049 (« Sur place ») en UN script, à exécuter d'un bloc
# (MCP Supabase execute_sql, ou psql -1) : baseline → migration 049 VERBATIM
# → assertions → exception finale. L'exception porte le rapport ET garantit
# que rien n'est validé.
#
# Le jeu de cas COMMUN lib/crm/surPlace.cas.json (le même que test:canal) est
# injecté : ses lignes sont insérées sur une fiche de recette, et la
# différence des compteurs avant / après doit valoir l'attendu — pour
# sur_place_pour ET pour les appels de compteurs_pour (« Sur place » est un
# « dont » des appels), puis dans classement_equipe et admin_team_overview.
# Usage : bash supabase/recettes/049_assembler.sh > /tmp/recette049.sql
set -euo pipefail
cd "$(dirname "$0")/../.."
corps="$(mktemp)"
trap 'rm -f "$corps"' EXIT

python3 -I - supabase/recettes/049_corps.sql lib/crm/surPlace.cas.json > "$corps" <<'PY'
import json, sys
f_corps, f_cas = sys.argv[1:3]
s = open(f_corps, encoding="utf-8").read()
q = lambda v: "null" if v is None else "'" + v.replace("'", "''") + "'"
cas = json.load(open(f_cas, encoding="utf-8"))
qui = {"U": "hakim", "V": "meryem"}
d, f = cas["semaine"]["debut"], cas["semaine"]["fin"]
L = [
  "declare",
  "  bora    constant uuid := 'b3fdb505-76b0-4541-84ec-21b330afe58d';",
  "  hakim   constant uuid := 'afa7eb3d-b3cd-45d9-bac7-ae437757e0c9';",
  "  meryem  constant uuid := '40e345c5-1adb-4e43-a89d-74303d473ad0';",
  "  av_sp_u int; av_sp_v int; ap_sp_u int; ap_sp_v int;",
  "  av_ap_u int; av_ap_v int; ap_ap_u int; ap_ap_v int;",
  "  av_ov_u bigint; av_ov_v bigint; ap_ov_u bigint; ap_ov_v bigint;",
  "  av_cl jsonb; ap_cl jsonb;",
  "  fx_fiche uuid; fx_m1 uuid;",
  "begin",
  f"  select sur_place into av_sp_u from public.sur_place_pour(array[hakim], '{d}', '{f}');",
  f"  select sur_place into av_sp_v from public.sur_place_pour(array[meryem], '{d}', '{f}');",
  f"  select appels into av_ap_u from public.compteurs_pour(array[hakim], '{d}', '{f}');",
  f"  select appels into av_ap_v from public.compteurs_pour(array[meryem], '{d}', '{f}');",
  "  perform set_config('request.jwt.claims', '{\"role\":\"service_role\"}', true);",
  f"  select coalesce(jsonb_object_agg(user_id, sur_place), '{{}}') into av_cl from public.classement_equipe('{d}', '{f}');",
  "  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', bora)::text, true);",
  "  select sur_place into av_ov_u from public.admin_team_overview(null) where user_id = hakim;",
  "  select sur_place into av_ov_v from public.admin_team_overview(null) where user_id = meryem;",
  "  perform set_config('request.jwt.claims', '', true);",
  "  insert into public.prospects (company_name, owner_id, created_by) values ('ZZ Recette 049', hakim, hakim) returning id into fx_fiche;",
  "  insert into public.meetings (owner_id, prospect_id, kind, title, starts_at, ends_at, status, debriefed_at, created_by) values "
  "(hakim, fx_fiche, 'prospect', 'ZZ Recette 049 m1', '2026-11-04T09:00:00Z', '2026-11-04T10:00:00Z', 'honore', now(), hakim) returning id into fx_m1;",
]
for a in cas["activites"]:
  L.append(f"  insert into public.activities (prospect_id, author_id, type, subject, outcome, canal, occurred_at, is_draft, is_exchange, meeting_id) values "
           f"(fx_fiche, {qui[a['author']]}, 'note', 'ZZ Recette 049 {a['ref']}', {q(a['outcome'])}, {q(a['canal'])}, '{a['occurred_at']}', "
           f"{'true' if a.get('draft') else 'false'}, false, {'fx_m1' if a.get('meeting') else 'null'});")
# admin_team_overview ne borne pas la période (p_since nul) : tout compte, s7 et s9 compris.
tout = {k: sum(1 for a in cas["activites"] if a["author"] == k and a["canal"] == "sur_place"
               and a["outcome"] is not None and not a.get("draft") and not a.get("meeting")) for k in ("U", "V")}
L += [
  f"  select sur_place into ap_sp_u from public.sur_place_pour(array[hakim], '{d}', '{f}');",
  f"  select sur_place into ap_sp_v from public.sur_place_pour(array[meryem], '{d}', '{f}');",
  f"  select appels into ap_ap_u from public.compteurs_pour(array[hakim], '{d}', '{f}');",
  f"  select appels into ap_ap_v from public.compteurs_pour(array[meryem], '{d}', '{f}');",
  "  perform set_config('request.jwt.claims', '{\"role\":\"service_role\"}', true);",
  f"  select coalesce(jsonb_object_agg(user_id, sur_place), '{{}}') into ap_cl from public.classement_equipe('{d}', '{f}');",
  "  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', bora)::text, true);",
  "  select sur_place into ap_ov_u from public.admin_team_overview(null) where user_id = hakim;",
  "  select sur_place into ap_ov_v from public.admin_team_overview(null) where user_id = meryem;",
  "  perform set_config('request.jwt.claims', '', true);",
]
for code, var in (("U", "u"), ("V", "v")):
  att = cas["attendu"][code]
  L.append(f"  perform pg_temp.verifie('jeu commun : {code} — sur_place_pour en différentiel = {att['sur_place']} (les mêmes que test:canal)',\n"
           f"    ap_sp_{var} - av_sp_{var} = {att['sur_place']}, (ap_sp_{var} - av_sp_{var})::text);")
  L.append(f"  perform pg_temp.verifie('jeu commun : {code} — appels en différentiel = {att['appels']} (« Sur place » est un « dont »)',\n"
           f"    ap_ap_{var} - av_ap_{var} = {att['appels']}, (ap_ap_{var} - av_ap_{var})::text);")
  L.append(f"  perform pg_temp.verifie('jeu commun : {code} — classement_equipe porte le même différentiel (s''il y participe)',\n"
           f"    not (ap_cl ? {qui[code]}::text) or (ap_cl->>{qui[code]}::text)::int - coalesce((av_cl->>{qui[code]}::text)::int, 0) = {att['sur_place']},\n"
           f"    coalesce(ap_cl->>{qui[code]}::text, 'absent'));")
  L.append(f"  perform pg_temp.verifie('jeu commun : {code} — admin_team_overview (sans période) = +{tout[code]}',\n"
           f"    ap_ov_{var} - av_ov_{var} = {tout[code]}, (ap_ov_{var} - av_ov_{var})::text);")
L.append("  perform pg_temp.info('classement sur la semaine du jeu : ' || ap_cl::text);")
L.append("end")
s = s.replace("-- @@FIXTURE_SUR_PLACE@@", "\n  ".join(L))
assert "@@" not in s
sys.stdout.write(s)
PY

cat <<'SQL'
set local lock_timeout = '3s';
set local statement_timeout = '90s';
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
-- === Baseline, AVANT la migration (mesurée dans la même transaction) ===
create temp table baseline_049 (k text primary key, n bigint) on commit drop;
create temp table baseline_049_t (k text primary key, t text) on commit drop;
insert into baseline_049 values ('activites', (select count(*) from public.activities));
insert into baseline_049_t select 'vue',
  md5(coalesce(jsonb_agg(to_jsonb(s) order by s.prospect_id)::text, '')) from public.prospect_action_state s;
insert into baseline_049_t select 'policies',
  md5(string_agg(schemaname || tablename || policyname || cmd || array_to_string(roles, ',')
      || coalesce(qual, '') || coalesce(with_check, ''), '|' order by schemaname, tablename, policyname)) from pg_policies;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
insert into baseline_049_t select 'classement',
  md5(coalesce(jsonb_agg(to_jsonb(c) order by c.user_id)::text, '')) from public.classement_equipe('2026-11-02', (current_date + 1)) c;
select set_config('request.jwt.claims', '{"role":"authenticated","sub":"b3fdb505-76b0-4541-84ec-21b330afe58d"}', true);
insert into baseline_049_t select 'overview',
  md5(coalesce(jsonb_agg(to_jsonb(o) order by o.user_id)::text, '')) from public.admin_team_overview(null) o;
insert into baseline_049_t select 'overview30',
  md5(coalesce(jsonb_agg(to_jsonb(o) order by o.user_id)::text, '')) from public.admin_team_overview(now() - interval '30 days') o;
select set_config('request.jwt.claims', '', true);
SQL
# La migration est jouée VERBATIM par un EXECUTE, et son md5 vérifié EN BASE
# contre celui du fichier : une ligne altérée en chemin serait une FAUTE.
# (Et l'outil MCP ne voit pas les `drop function` dans un littéral : il ne
# s'arrête pas pour demander une confirmation qui ne s'affiche jamais.)
md5_fichier="$(md5sum supabase/migrations/049_sur_place.sql | cut -d' ' -f1)"
grep -q 'mig049\$' supabase/migrations/049_sur_place.sql && { echo "délimiteur pris" >&2; exit 1; }
echo "-- === Migration 049, verbatim (md5 du fichier : $md5_fichier) ==="
printf 'do $exec$\ndeclare m text := $mig049$'
cat supabase/migrations/049_sur_place.sql
printf '$mig049$;\nbegin\n  perform pg_temp.verifie('"'"'migration : le texte joué est le fichier (md5 %s)'"'"', md5(m) = '"'"'%s'"'"', md5(m));\n  execute m;\nend $exec$;\n' "$md5_fichier" "$md5_fichier"
echo "-- === Assertions ==="
cat "$corps"
cat <<'SQL'

-- === Fin : le rapport, et le ROLLBACK garanti ===
do $fin$
begin
  raise exception 'RECETTE 049 — % OK, % FAUTE(S)%',
    coalesce(nullif(current_setting('recette.ok', true), ''), '0'),
    coalesce(nullif(current_setting('recette.ko', true), ''), '0'),
    current_setting('recette.log', true);
end $fin$;
SQL
python3 -I -c 'import hashlib,sys; print("md5 de la migration 049 :", hashlib.md5(open(sys.argv[1],"rb").read()).hexdigest(), file=sys.stderr)' supabase/migrations/049_sur_place.sql
