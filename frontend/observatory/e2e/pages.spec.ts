/** The static copy for GitHub Pages: the recorded results, with no server behind it. */
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { createServer, type Server } from "node:http";
import { extname, join } from "node:path";
import { expect, test } from "@playwright/test";

const app = new URL("../", import.meta.url).pathname;
const types: Record<string, string> = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".txt": "text/plain" };
let server: Server;

test.beforeAll(async () => {
  execFileSync("pnpm", ["--silent", "build:pages"], { cwd: app, stdio: "pipe" });
  // under a sub-path, as on <user>.github.io/<repo>/: a root-absolute URL would miss
  server = createServer((req, res) => {
    const path = new URL(req.url!, "http://127.0.0.1").pathname;
    const file = path.startsWith("/Mina/") ? join(app, "dist", path.slice(6) || "index.html") : "";
    if (!file || !existsSync(file)) { res.writeHead(404).end(); return; }
    res.writeHead(200, { "content-type": types[extname(file)] ?? "application/octet-stream" }).end(readFileSync(file));
  });
  await new Promise<void>((ready) => server.listen(4320, "127.0.0.1", ready));
});
test.afterAll(() => { server?.close(); });

// mina.shipped.live served the citizen app before, and its service worker is still in those browsers
test("replaces the old server's saved app for a returning visitor", async ({ page }) => {
  execFileSync("pnpm", ["--silent", "build"], { cwd: join(app, "../citizen"), stdio: "pipe" });
  let site = join(app, "../citizen/dist");
  const domain = createServer((req, res) => {
    const path = new URL(req.url!, "http://127.0.0.1").pathname;
    const file = join(site, path === "/" ? "index.html" : path);
    if (!existsSync(file)) { res.writeHead(404).end(); return; }
    res.writeHead(200, { "content-type": types[extname(file)] ?? "application/octet-stream" }).end(readFileSync(file));
  });
  await new Promise<void>((ready) => domain.listen(4322, "127.0.0.1", ready));
  try {
    await page.goto("http://127.0.0.1:4322/");
    await page.evaluate(() => navigator.serviceWorker.ready.then(() => {}));
    await page.reload();                                                      // now served by the old worker
    expect(await page.evaluate(() => !!navigator.serviceWorker.controller)).toBe(true);

    site = join(app, "dist");                                                 // the domain moves to the static page
    await page.reload();
    await expect(page).toHaveTitle("MINA Observatory", { timeout: 20_000 });
    await expect(page.getByRole("region", { name: "About" })).toBeVisible();
    expect(await page.evaluate(async () => (await navigator.serviceWorker.getRegistrations()).length)).toBe(0);
  } finally {
    domain.closeAllConnections();
    domain.close();
  }
});

test("shows the experiment and its recorded results without a server", async ({ page }) => {
  const problems: string[] = [];
  page.on("pageerror", (e) => problems.push(e.message));
  page.on("response", (r) => { if (!r.ok()) problems.push(`${r.status()} ${r.url()}`); });
  await page.goto("http://127.0.0.1:4320/Mina/");

  const about = page.getByRole("region", { name: "About" });
  await expect(about).toContainText("experiment");
  await expect(about).toContainText("No server is running");
  await expect(about).toContainText("not a replacement for official emergency services");
  await expect(about.getByRole("link", { name: /GitHub/ })).toHaveAttribute("href", "https://github.com/atharhive/Mina");
  await expect(page.getByLabel("Admin token")).toHaveCount(0);
  await expect(page.getByRole("table", { name: "On AWS" })).toContainText("250,000");
  await expect(page.getByRole("region", { name: "Proved in Lean" })).toContainText("syncPlan_eq");

  // the look of the banner: logo, red tagline, the three steps, and figures with their conditions
  await expect(page.getByRole("img", { name: "MINA logo" })).toBeVisible();
  await expect(about.getByText("Infrastructure for when infrastructure fails.")).toHaveCSS("color", "rgb(168, 32, 26)");
  await expect(about.getByRole("list", { name: "How it works" }).getByRole("listitem")).toHaveCount(3);
  const figures = about.getByRole("list", { name: "Measured" });
  await expect(figures).toContainText("250,000");
  await expect(figures).toContainText("not every write synced");
  await expect(figures).toContainText("200,000");
  await expect(figures).toContainText("every write synced");
  await expect(page.getByRole("contentinfo")).toContainText("Athar");

  const icon = await page.locator('link[rel="icon"]').evaluate((link: HTMLLinkElement) => link.href);
  expect((await page.request.get(icon)).status(), icon).toBe(200);
  expect((await page.request.get("http://127.0.0.1:4320/Mina/THIRD-PARTY-LICENSES.txt")).status()).toBe(200);
  expect(problems).toEqual([]);
});
