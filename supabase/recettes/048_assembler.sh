#!/usr/bin/env bash
# Assemble la recette 048 (la RLS calculée une fois par requête) en UN script,
# à exécuter d'un bloc (MCP Supabase execute_sql, ou psql -1) :
# baseline (visibilité de 11 sujets × 7 relations, can_see_prospect, 30
# écritures 020/021, temps) → migration 048 VERBATIM → les mêmes mesures →
# assertions → exception finale. L'exception porte le rapport ET garantit
# que rien n'est validé (pas même le `notify`, envoyé seulement au commit).
# Usage : bash supabase/recettes/048_assembler.sh <partie> [sujets] > recette048.sql
#   partie : visibilite | ecritures | temps
#   sujets (visibilite) : noms de crm_users.full_name séparés par « ; », plus
#   « (jeton sans sub) », « (sub inconnu) », « (anon) ». Les parties jouées le
#   02/12 : voir le rapport de la PR.
set -euo pipefail
cd "$(dirname "$0")/../.."
partie="${1:?partie : visibilite | ecritures | temps}"
sujets="${2:-}"
python3 -I - supabase/recettes/048_corps.sql supabase/migrations/048_rls_rapide.sql "$partie" "$sujets" <<'PY'
import sys, hashlib
corps, mig = (open(p, encoding="utf-8").read() for p in sys.argv[1:3])
partie, sujets = sys.argv[3], sys.argv[4]
assert partie in ("visibilite", "ecritures", "temps")
assert (partie == "visibilite") == bool(sujets)
corps = corps.replace("@@PARTIE@@", partie).replace("@@SUJETS@@", sujets.replace("'", "''"))
marque = "-- @@MIGRATION_048@@"
assert corps.count(marque) == 1
sys.stdout.write(corps.replace(marque, "-- === Migration 048, verbatim ===\n" + mig))
sys.stdout.write(r"""
-- === Fin : le rapport, et le ROLLBACK garanti ===
do $fin$
begin
  raise exception 'RECETTE 048 — % OK, % FAUTE(S)%',
    coalesce(nullif(current_setting('recette.ok', true), ''), '0'),
    coalesce(nullif(current_setting('recette.ko', true), ''), '0'),
    current_setting('recette.log', true);
end $fin$;
""")
print("md5 de la migration 048 :", hashlib.md5(open(sys.argv[2], "rb").read()).hexdigest(), file=sys.stderr)
PY
