"use client";

import { Icone } from "@/components/ui";
import { CANAL_ICON, CASE_SUR_PLACE, CHAMP_SUR_PLACE } from "@/lib/crm/canal";

/**
 * La case « Sur place » (10/12/2026, Bora) — UN composant, partout où l'on
 * enregistre un résultat : la carte PROCHAINE ACTION, le « Résultat » d'une
 * ligne de « À faire », le débrief d'un RDV, l'ajout rapide (＋).
 *
 * Décochée par défaut. Cochée, le contact s'est fait EN PERSONNE, pas au
 * téléphone : les résultats et leurs règles ne changent pas, seul le canal
 * s'écrit (`activities.canal`, migration 049 — lib/crm/canal.ts).
 *
 * Au doigt : toute la pastille répond (44 px de haut). Aucun contour noir au
 * tap — le vrai champ est caché (`sr-only`), et seul le clavier fait
 * apparaître l'anneau bleu (`has-[:focus-visible]`).
 */
export function CaseSurPlace({
  coche,
  onChange,
  disabled = false,
  className = "",
}: {
  coche: boolean;
  onChange: (coche: boolean) => void;
  disabled?: boolean;
  className?: string;
}) {
  return (
    <label
      data-case-sur-place
      className={`inline-flex min-h-[44px] max-w-full cursor-pointer select-none items-center gap-2 rounded-xl px-3 py-1.5 text-xs ring-1 transition-colors duration-150 has-[:disabled]:cursor-default has-[:disabled]:opacity-60 has-[:focus-visible]:ring-2 has-[:focus-visible]:ring-celya-blue ${
        coche
          ? "bg-celya-blue/15 text-slate-100 ring-celya-blue/40"
          : "bg-white/[0.03] text-slate-300 ring-white/10 hover:bg-white/[0.07]"
      } ${className}`}
    >
      <input
        type="checkbox"
        name={CHAMP_SUR_PLACE}
        checked={coche}
        disabled={disabled}
        onChange={(e) => onChange(e.target.checked)}
        className="sr-only"
      />
      <span
        aria-hidden
        className={`flex h-4 w-4 shrink-0 items-center justify-center rounded ring-1 ${
          coche ? "bg-celya-blue text-white ring-celya-blue" : "ring-slate-500"
        }`}
      >
        {coche && <Icone nom="coche" className="h-3 w-3" />}
      </span>
      <Icone nom={CANAL_ICON.sur_place} />
      <span className="min-w-0">
        <span className="font-medium">{CASE_SUR_PLACE.libelle}</span>{" "}
        <span className="text-slate-400">— {CASE_SUR_PLACE.aide}</span>
      </span>
    </label>
  );
}
