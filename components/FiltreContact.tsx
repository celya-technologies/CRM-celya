import Link from "next/link";
import { Icone } from "@/components/ui";

/**
 * « Contact : Tous · Téléphone · Sur place » (10/12/2026, migration 049) —
 * le canal du dernier résultat noté de chaque fiche. Sur « À faire » ; la
 * liste des prospects porte le même filtre dans sa ligne de menus et dans sa
 * feuille « Filtres ». Les liens sont construits par `liensFiltreContact`
 * (lib/crm/canal.ts) : composant serveur, sans état — le filtre EST l'URL.
 *
 * Compact, une rangée qui passe à la ligne plutôt que de déborder ; chaque
 * choix fait 44 px au doigt (le filet de globals.css), 34 px à la souris.
 */
export function FiltreContact({
  liens,
}: {
  liens: { href: string; libelle: string; actif: boolean }[];
}) {
  return (
    <nav
      aria-label="Filtrer par contact"
      className="flex min-w-0 max-w-full flex-wrap items-center gap-0.5 rounded-xl bg-white/[0.03] p-1 ring-1 ring-white/10"
    >
      <span className="inline-flex items-center gap-1 px-2 text-xs text-slate-500">
        <Icone nom="boutique" className="h-3 w-3" />
        Contact
      </span>
      {liens.map((l) => (
        <Link
          key={l.href}
          href={l.href}
          prefetch={false}
          aria-current={l.actif ? "true" : undefined}
          className={`inline-flex min-h-[34px] items-center rounded-lg px-3 text-xs font-medium transition-colors ${
            l.actif
              ? "bg-white/[0.09] text-slate-100 ring-1 ring-white/15"
              : "text-slate-400 hover:text-slate-200"
          }`}
        >
          {l.libelle}
        </Link>
      ))}
    </nav>
  );
}
