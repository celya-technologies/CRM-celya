import { test, expect, type Page } from "@playwright/test";
import { contexte } from "./outils";

/**
 * Le périmètre (bug du 10/12/2026) — « après avoir choisi Nathan, Moi et Toute
 * l'équipe ne font plus rien sur À faire ; Nathan reste appliqué sur Prospects
 * et Agenda ».
 *
 * Deux causes, deux vérifications :
 * 1. une navigation « même page, autres paramètres » restait parfois bloquée
 *    pour toujours (défaut Next/React avec un `loading.tsx`, vercel/next.js
 *    #86151 — mesuré en local : 25 à 40 % des bascules perdues sur À faire et
 *    Prospects, 0 sur 72 sans les `loading.tsx` de ces trois écrans) ;
 * 2. le cache du routeur (30 s) resservait `/dashboard` rendu pour l'ancien
 *    choix : les onglets portent désormais le périmètre DANS l'URL.
 *
 * Lecture seule : aucun clic n'écrit. L'admin, sur ordinateur (le sélecteur
 * complet). Chaque bascule attend l'URL ET l'affichage, jusqu'à 20 s.
 */

const MENU = 'select[aria-label="Voir les fiches d\'un commercial"]:visible, select[aria-label="Qui"]:visible';

/** Ce que l'écran affiche comme périmètre : le bouton allumé, sinon le menu. */
async function affiche(page: Page): Promise<string> {
  return page.evaluate((menu) => {
    const vis = (e: Element) => (e as HTMLElement).offsetParent !== null;
    const bouton = [...document.querySelectorAll('a[aria-current="true"]')]
      .filter(vis)
      .map((e) => e.textContent?.trim() ?? "")
      .find((t) => t === "Moi" || t === "Toute l'équipe");
    if (bouton) return bouton;
    const s = document.querySelector<HTMLSelectElement>(menu);
    return s?.options[s.selectedIndex]?.text ?? "";
  }, MENU);
}

/** Choisit « Moi », « Toute l'équipe » ou le premier commercial du menu. */
async function choisir(page: Page, choix: "Moi" | "Toute l'équipe" | "un commercial"): Promise<{ param: string; libelle: string }> {
  if (choix !== "un commercial") {
    const lien = page.locator("a:visible", { hasText: new RegExp(`^${choix}$`) });
    const param = choix === "Moi" ? "perimetre=moi" : "perimetre=equipe";
    if (await lien.count()) await lien.first().click();
    else {
      const menu = page.locator(MENU).first();
      await menu.selectOption({ label: choix });
    }
    return { param, libelle: choix };
  }
  const menu = page.locator(MENU).first();
  const option = await menu.evaluate((s: HTMLSelectElement) => {
    const o = [...s.options].find((x) => x.value.includes("perimetre=") && /[0-9a-f]{8}-/.test(x.value));
    return o ? { value: o.value, text: o.text } : null;
  });
  test.skip(!option, "aucun commercial à proposer dans ce banc");
  await menu.selectOption({ value: option!.value });
  return { param: option!.value.split("?")[1].split("&").find((p) => p.startsWith("perimetre="))!, libelle: option!.text };
}

/** Échappe tous les métacaractères d'une expression régulière (barre oblique inverse comprise). */
function echapperRegExp(texte: string): string {
  return texte.replace(/[\\^$.*+?()[\]{}|\/-]/g, "\\$&");
}

async function bascule(page: Page, choix: "Moi" | "Toute l'équipe" | "un commercial") {
  const { param, libelle } = await choisir(page, choix);
  await expect(page).toHaveURL(new RegExp(echapperRegExp(param)), { timeout: 20_000 });
  await expect.poll(() => affiche(page), { timeout: 20_000 }).toBe(libelle);
  return { param, libelle };
}

for (const ecran of ["/dashboard", "/prospects", "/agenda"]) {
  test(`${ecran} : « Moi », « Toute l'équipe » et un commercial répondent toujours`, async ({ page }, info) => {
    const { role, appareil } = contexte(info);
    test.skip(role !== "admin" || appareil !== "ordinateur", "le sélecteur complet : admin sur ordinateur");
    await page.goto(`${ecran}?perimetre=equipe`);
    await expect.poll(() => affiche(page), { timeout: 20_000 }).toBe("Toute l'équipe");
    for (let tour = 0; tour < 2; tour++) {
      await bascule(page, "un commercial");
      await bascule(page, "Moi");
      await bascule(page, "Toute l'équipe");
      await bascule(page, "un commercial");
      await bascule(page, "Toute l'équipe");
    }
  });
}

test("les onglets emportent le dernier choix — jamais l'ancien, même dans les 30 s du cache", async ({ page }, info) => {
  const { role, appareil } = contexte(info);
  test.skip(role !== "admin" || appareil !== "ordinateur", "admin sur ordinateur");
  await page.goto("/dashboard?perimetre=equipe");
  const commercial = await bascule(page, "un commercial");
  const onglet = (href: string) => page.locator(`aside a[href^="${href}"]`).first();
  for (const h of ["/prospects", "/agenda", "/dashboard"]) {
    await expect(onglet(h)).toHaveAttribute("href", new RegExp(commercial.param));
    await onglet(h).click();
    await expect(page).toHaveURL(new RegExp(`${h}.*${commercial.param}`), { timeout: 20_000 });
    await expect.poll(() => affiche(page), { timeout: 20_000 }).toBe(commercial.libelle);
  }
  // Puis « Moi » sur À faire : les onglets suivent, et la page déjà vue pour
  // le commercial n'est PAS resservie.
  await bascule(page, "Moi");
  for (const h of ["/prospects", "/agenda", "/dashboard"]) {
    await expect(onglet(h)).toHaveAttribute("href", /perimetre=moi/);
    await onglet(h).click();
    await expect(page).toHaveURL(new RegExp(`${h}.*perimetre=moi`), { timeout: 20_000 });
    await expect.poll(() => affiche(page), { timeout: 20_000 }).toBe("Moi");
  }
});
