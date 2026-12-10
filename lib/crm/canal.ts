/**
 * Le CANAL d'un contact — au téléphone ou SUR PLACE (10/12/2026, Bora).
 *
 * Les étudiants ne font pas que des appels : une partie de leurs contacts se
 * fait en personne, dans le commerce. Les résultats restent exactement les
 * mêmes (mêmes valeurs, mêmes règles) ; seul le canal s'ajoute, porté par
 * `activities.canal` (migration 049, 'telephone' par défaut pour tout
 * l'historique).
 *
 * UN SEUL module pour tout ce qui en parle : la valeur à écrire (la case
 * « Sur place »), les libellés et le pictogramme (journal, « Dernier
 * résultat »), le libellé du résultat (« Pas décroché » devient « Patron
 * absent » sur place — même valeur en base), et le filtre « Contact : Tous /
 * Téléphone / Sur place » (Prospects, À faire, connecteur MCP).
 *
 * Module NEUTRE et pur (ni "use client", ni code serveur) : imports relatifs
 * avec extension, exécuté tel quel sous node (`npm run test:canal`).
 */

import type { IconeNom } from "../../components/ui.tsx";
import { OUTCOME_LABEL, OUTCOME_PRECISION } from "../constants.ts";
import type { CallOutcome } from "../types.ts";

export type Canal = "telephone" | "sur_place";

/** Les deux valeurs admises en base (`activities_canal_connu`). */
export const CANAUX: readonly Canal[] = ["telephone", "sur_place"];

/** Le canal quand rien n'est dit — celui de tout l'historique. */
export const CANAL_DEFAUT: Canal = "telephone";

export function estCanal(raw: unknown): raw is Canal {
  return typeof raw === "string" && (CANAUX as readonly string[]).includes(raw);
}

/**
 * Le canal à ÉCRIRE, depuis n'importe quelle entrée : la valeur elle-même
 * (« sur_place »), la case cochée d'un formulaire (« on », « 1 », « true »,
 * true). Tout le reste — absent, vide, inconnu — vaut « telephone » : on
 * n'invente jamais une visite.
 */
export function lireCanal(raw: unknown): Canal {
  if (raw === true) return "sur_place";
  if (typeof raw !== "string") return CANAL_DEFAUT;
  const v = raw.trim().toLowerCase();
  if (v === "sur_place" || v === "sur place" || v === "on" || v === "1" || v === "true") return "sur_place";
  return CANAL_DEFAUT;
}

/** Le nom du champ de formulaire de la case — le même partout. */
export const CHAMP_SUR_PLACE = "sur_place";

/** La case : son libellé et ce qu'elle veut dire, en une ligne. */
export const CASE_SUR_PLACE = {
  libelle: "Sur place",
  aide: "rencontré en personne, pas au téléphone",
} as const;

/** « Téléphone » / « Sur place ». */
export const CANAL_LABEL: Record<Canal, string> = {
  telephone: "Téléphone",
  sur_place: "Sur place",
};

/** Le pictogramme — il ne porte jamais seul, le libellé l'accompagne. */
export const CANAL_ICON: Record<Canal, IconeNom> = {
  telephone: "telephone",
  sur_place: "boutique",
};

/**
 * Faut-il SIGNALER le canal ? Seulement une visite : l'historique entier est
 * au téléphone, un « Téléphone » sur chaque ligne ne dirait rien.
 */
export function estSurPlace(canal: unknown): boolean {
  return canal === "sur_place";
}

// ---------------------------------------------------------------------------
// Le libellé du résultat — « Pas décroché » devient « Patron absent »
// ---------------------------------------------------------------------------

/** Ce qui change de libellé sur place (même valeur en base). */
const LIBELLE_SUR_PLACE: Partial<Record<CallOutcome, string>> = {
  sans_reponse: "Patron absent",
};

const PRECISION_SUR_PLACE: Partial<Record<CallOutcome, string>> = {
  sans_reponse: "personne pour décider · fermé",
  rappeler: "on m'a dit de repasser ou rappeler",
};

/** Le libellé d'un résultat, selon le canal. */
export function libelleResultat(outcome: CallOutcome, canal: unknown): string {
  if (estSurPlace(canal)) return LIBELLE_SUR_PLACE[outcome] ?? OUTCOME_LABEL[outcome];
  return OUTCOME_LABEL[outcome];
}

/** La précision sous le bouton, selon le canal (absente = aucune). */
export function precisionResultat(outcome: CallOutcome, canal: unknown): string | undefined {
  if (estSurPlace(canal)) return PRECISION_SUR_PLACE[outcome] ?? OUTCOME_PRECISION[outcome];
  return OUTCOME_PRECISION[outcome];
}

// ---------------------------------------------------------------------------
// Le filtre « Contact : Tous / Téléphone / Sur place »
// ---------------------------------------------------------------------------

/** Le paramètre d'URL du filtre — Prospects et À faire. */
export const PARAM_CONTACT = "contact";

/**
 * Lit `?contact=` : « telephone » ou « sur_place », sinon null (« Tous »).
 * Une valeur inconnue est IGNORÉE, jamais recopiée (comme `statutConnu`).
 */
export function lireFiltreContact(raw: unknown): Canal | null {
  const v = Array.isArray(raw) ? raw[0] : raw;
  return estCanal(v) ? v : null;
}

/** Les trois choix, dans l'ordre affiché. */
export const OPTIONS_CONTACT: readonly { valeur: Canal | null; libelle: string }[] = [
  { valeur: null, libelle: "Tous" },
  { valeur: "telephone", libelle: "Téléphone" },
  { valeur: "sur_place", libelle: "Sur place" },
];

/** La puce d'un filtre posé : « Contact : sur place ». */
export function libelleFiltreContact(filtre: Canal): string {
  return `Contact : ${CANAL_LABEL[filtre].toLowerCase()}`;
}

/**
 * La fiche passe-t-elle le filtre ? On lit le canal du DERNIER RÉSULTAT noté
 * (`prospect_action_state.last_contact_canal`). Une fiche sans aucun résultat
 * n'a pas de « dernier contact » : elle ne passe que « Tous ».
 */
export function passeFiltreContact(dernierCanal: string | null | undefined, filtre: Canal | null): boolean {
  if (filtre === null) return true;
  return dernierCanal === filtre;
}

/**
 * Les trois liens du filtre sur une page qui n'a que lui et le périmètre
 * (« À faire ») : les autres paramètres sont CONSERVÉS (le périmètre en
 * tête), `contact` est posé ou retiré. Des chaînes seulement — un composant
 * serveur les rend (aucune fonction ne traverse vers le client).
 */
export function liensFiltreContact(
  chemin: string,
  params: Record<string, string | string[] | undefined>,
  actif: Canal | null
): { href: string; libelle: string; actif: boolean }[] {
  return OPTIONS_CONTACT.map((o) => {
    const sp = new URLSearchParams();
    for (const [k, v] of Object.entries(params)) {
      if (k === PARAM_CONTACT || v === undefined) continue;
      const valeur = Array.isArray(v) ? v[0] : v;
      if (valeur) sp.set(k, valeur);
    }
    if (o.valeur) sp.set(PARAM_CONTACT, o.valeur);
    const qs = sp.toString();
    return { href: `${chemin}${qs ? `?${qs}` : ""}`, libelle: o.libelle, actif: actif === o.valeur };
  });
}
