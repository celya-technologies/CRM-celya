"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";

/**
 * Le menu déroulant « un commercial » du sélecteur de périmètre. Neuf noms
 * en ligne débordaient (18/10, quatre comptes à zéro fiche compris) : les deux
 * choix fréquents restent des boutons, les personnes passent dans un menu.
 *
 * Reçoit des CHAÎNES seulement (liens déjà construits par le serveur) : aucune
 * fonction ne traverse la frontière serveur → client (test:frontiere).
 */
export function ChoixMembrePerimetre({
  options,
}: {
  options: { href: string; label: string; actif: boolean }[];
}) {
  const router = useRouter();
  const [charge, demarrer] = useTransition();
  const [demande, setDemande] = useState<string | null>(null);
  const actif = options.find((o) => o.actif);
  return (
    <span className="inline-flex items-center gap-1.5">
      <select
        aria-label="Voir les fiches d'un commercial"
        value={(charge && demande) || actif?.href || ""}
        onChange={(e) => {
          const href = e.target.value;
          if (!href) return;
          setDemande(href);
          demarrer(() => router.push(href));
        }}
        aria-busy={charge || undefined}
        className={`min-h-[34px] rounded-lg bg-transparent px-2 text-xs font-medium outline-none ring-1 transition focus:ring-celya-blue/60 ${
          actif
            ? "bg-white/[0.09] text-slate-100 ring-white/15"
            : "text-slate-400 ring-transparent hover:text-slate-200"
        }`}
      >
        <option value="" disabled>
          Un commercial…
        </option>
        {options.map((o) => (
          <option key={o.href} value={o.href} className="bg-slate-900 text-slate-100">
            {o.label}
          </option>
        ))}
      </select>
      {/* « Ça charge » : le choix est pris, la page suit (10/12). */}
      <span
        aria-hidden
        className={`inline-block h-2.5 w-2.5 shrink-0 rounded-full border-2 border-celya-blue/30 border-t-celya-blue ${
          charge ? "animate-spin opacity-100" : "opacity-0"
        }`}
      />
    </span>
  );
}
