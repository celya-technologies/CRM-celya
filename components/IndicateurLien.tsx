"use client";

import { useLinkStatus } from "next/link";

/**
 * « Ça charge » — un petit rond qui tourne DANS le lien cliqué tant que la page
 * suivante n'est pas là (10/12). Les squelettes (`loading.tsx`) d'À faire, de
 * Prospects et de l'Agenda sont retirés : avec eux, une navigation vers la
 * même page avec d'autres paramètres restait parfois bloquée pour toujours
 * (défaut Next/React, vercel/next.js#86151 — le bug « Moi ne fait plus rien »).
 * Sans eux, l'écran reste sur l'ancienne page le temps du chargement : ce rond
 * dit que le clic a été pris, pour qu'on ne reclique pas.
 *
 * À poser comme ENFANT d'un `<Link>` (useLinkStatus lit le lien parent).
 * Toujours présent (invisible au repos) : le bouton ne change pas de largeur.
 */
export function IndicateurLien({ className = "" }: { className?: string }) {
  const { pending } = useLinkStatus();
  return (
    <span
      aria-hidden
      data-indicateur-lien={pending ? "charge" : undefined}
      className={`inline-block h-2.5 w-2.5 shrink-0 rounded-full border-2 border-celya-blue/30 border-t-celya-blue ${
        pending ? "animate-spin opacity-100" : "opacity-0"
      } ${className}`}
    />
  );
}
