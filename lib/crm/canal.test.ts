// npm run test:canal — « Sur place » (10/12, migration 049) : l'utilitaire
// unique du canal (valeurs, libellés, filtre « Contact ») et le compteur
// `compterSurPlace`, recopie de `sur_place_pour` — sur le jeu de cas COMMUN
// `surPlace.cas.json`, joué aussi par la recette SQL de la 049.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  CANAL_DEFAUT,
  CANAL_ICON,
  CANAL_LABEL,
  CANAUX,
  estSurPlace,
  libelleFiltreContact,
  libelleResultat,
  liensFiltreContact,
  lireCanal,
  lireFiltreContact,
  OPTIONS_CONTACT,
  passeFiltreContact,
  precisionResultat,
} from "./canal.ts";
import { compter, compterSurPlace } from "./compteurs.ts";
import { OUTCOME_LABEL, OUTCOME_ORDER } from "../constants.ts";

let ok = 0;
function cas(nom: string, f: () => void) {
  f();
  ok++;
  console.log(`  ✓ ${nom}`);
}

cas("deux canaux, « telephone » par défaut — tout l'historique", () => {
  assert.deepEqual([...CANAUX], ["telephone", "sur_place"]);
  assert.equal(CANAL_DEFAUT, "telephone");
});

cas("lireCanal : la case cochée (true, on, 1, sur_place) → sur place ; tout le reste → téléphone", () => {
  for (const v of [true, "on", "1", "true", "sur_place", "sur place", "Sur place"]) assert.equal(lireCanal(v), "sur_place", String(v));
  for (const v of [false, null, undefined, "", "0", "off", "telephone", "visite", 1, {}]) assert.equal(lireCanal(v), "telephone", String(v));
});

cas("libellés et pictogrammes : un pour chaque canal, jamais vide", () => {
  for (const c of CANAUX) {
    assert.ok(CANAL_LABEL[c]);
    assert.ok(CANAL_ICON[c]);
  }
  assert.equal(CANAL_LABEL.sur_place, "Sur place");
  assert.ok(estSurPlace("sur_place"));
  assert.ok(!estSurPlace("telephone"));
  assert.ok(!estSurPlace(null));
});

cas("« Pas décroché » devient « Patron absent » sur place — même valeur en base", () => {
  assert.equal(libelleResultat("sans_reponse", "sur_place"), "Patron absent");
  assert.equal(libelleResultat("sans_reponse", "telephone"), OUTCOME_LABEL.sans_reponse);
  assert.equal(libelleResultat("sans_reponse", null), OUTCOME_LABEL.sans_reponse);
});

cas("les autres résultats gardent leur libellé, sur place comme au téléphone", () => {
  for (const o of OUTCOME_ORDER) {
    if (o === "sans_reponse") continue;
    assert.equal(libelleResultat(o, "sur_place"), OUTCOME_LABEL[o], o);
    assert.equal(libelleResultat(o, "telephone"), OUTCOME_LABEL[o], o);
  }
});

cas("précisions : sur place, elles parlent du commerce, pas de la messagerie", () => {
  const p = precisionResultat("sans_reponse", "sur_place") ?? "";
  assert.ok(!/messagerie/i.test(p), p);
  assert.ok(p.length > 0);
});

cas("filtre « Contact » : Tous · Téléphone · Sur place, une valeur inconnue = Tous", () => {
  assert.deepEqual(OPTIONS_CONTACT.map((o) => o.libelle), ["Tous", "Téléphone", "Sur place"]);
  assert.equal(lireFiltreContact("sur_place"), "sur_place");
  assert.equal(lireFiltreContact("telephone"), "telephone");
  for (const v of [undefined, "", "tous", "visite", ["x"]]) assert.equal(lireFiltreContact(v), null, String(v));
  assert.equal(libelleFiltreContact("sur_place"), "Contact : sur place");
});

cas("filtre : sur le canal du DERNIER contact ; une fiche sans contact ne passe que « Tous »", () => {
  assert.ok(passeFiltreContact("sur_place", "sur_place"));
  assert.ok(!passeFiltreContact("telephone", "sur_place"));
  assert.ok(passeFiltreContact("telephone", "telephone"));
  assert.ok(!passeFiltreContact(null, "telephone"));
  assert.ok(!passeFiltreContact(undefined, "sur_place"));
  for (const c of [null, undefined, "telephone", "sur_place"]) assert.ok(passeFiltreContact(c, null));
});

cas("liens du filtre : gardent les autres paramètres, posent ou retirent `contact`", () => {
  const l = liensFiltreContact("/dashboard", { perimetre: "equipe", contact: "telephone" }, "telephone");
  assert.deepEqual(l.map((x) => x.href), [
    "/dashboard?perimetre=equipe",
    "/dashboard?perimetre=equipe&contact=telephone",
    "/dashboard?perimetre=equipe&contact=sur_place",
  ]);
  assert.deepEqual(l.map((x) => x.actif), [false, true, false]);
  assert.equal(liensFiltreContact("/dashboard", {}, null)[0].href, "/dashboard");
});

// Le compteur — même jeu que la recette SQL de la 049.
type Jeu = {
  semaine: { debut: string; fin: string };
  activites: { author: string; outcome: string | null; canal: string; meeting?: boolean; draft?: boolean; occurred_at: string }[];
  attendu: Record<string, { appels: number; sur_place: number }>;
};
const jeu = JSON.parse(readFileSync(new URL("./surPlace.cas.json", import.meta.url), "utf8")) as Jeu;
const activites = jeu.activites.map((a) => ({
  author_id: a.author,
  outcome: a.outcome,
  canal: a.canal,
  is_draft: a.draft ?? false,
  meeting_id: a.meeting ? "m" : null,
  occurred_at: a.occurred_at,
}));
for (const [u, attendu] of Object.entries(jeu.attendu)) {
  cas(`compteur « Sur place » de ${u} : ${attendu.sur_place}, un « dont » de ses ${attendu.appels} appels`, () => {
    const sp = compterSurPlace(activites, u, jeu.semaine.debut, jeu.semaine.fin);
    const appels = compter({ activites, rdv: [], fiches: [] }, u, jeu.semaine.debut, jeu.semaine.fin).appels;
    assert.equal(sp, attendu.sur_place);
    assert.equal(appels, attendu.appels, "le calcul des appels ne change pas");
    assert.ok(sp <= appels, "jamais plus de sur place que d'appels");
  });
}

console.log(`\n${ok} OK`);
