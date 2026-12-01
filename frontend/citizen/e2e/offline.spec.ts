/** The citizen app served by the real server: report while offline, reopen offline, reconnect,
 * delivered once, then acknowledged by a responder. Needs ./build.sh web and sqlite3. */
import { execFileSync, spawn, type ChildProcess } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "@playwright/test";

const root = new URL("../../../", import.meta.url).pathname;
const secret = "0123456789abcdef0123456789abcdef";
const api = "http://127.0.0.1:4317";       // the server serves the app and the API
let dir = "";
let server: ChildProcess;

const sql = (q: string) => execFileSync("sqlite3", [join(dir, "m.db"), q], { encoding: "utf8" }).trim();
const responderToken = () => execFileSync(join(root, "bin/mina-admin"), ["token", "--sub", "9", "--role", "responder", "--regions", "7"],
  { env: { MINA_SECRET: secret }, encoding: "utf8" }).trim();
async function respond(body: Record<string, unknown>) {
  const reply = await fetch(`${api}/v1/events`, { method: "POST", headers: { authorization: `Bearer ${responderToken()}` }, body: JSON.stringify(body) });
  expect(reply.status).toBe(201);
}

test.beforeAll(async () => {
  dir = mkdtempSync(join(tmpdir(), "mina-e2e-"));
  execFileSync("sqlite3", [join(dir, "m.db")], { input: readFileSync(join(root, "gen/schema.sql")) });
  server = spawn(join(root, "bin/mina-server"), { env: { MINA_DB: join(dir, "m.db"), MINA_SECRET: secret, MINA_PORT: "4317" }, stdio: "ignore" });
  await expect.poll(async () => fetch(`${api}/v1/health`).then((r) => r.ok, () => false)).toBe(true);
  expect((await fetch(api)).status, "the server has no web application: run ./build.sh web").toBe(200);
});
test.afterAll(() => {
  server?.kill();
  rmSync(dir, { recursive: true, force: true });
});

test("a report made offline survives a reload, is delivered once and acknowledged", async ({ page, context }) => {
  const errors: string[] = [];
  page.on("pageerror", (e) => errors.push(e.message));
  page.on("console", (m) => { if (m.text().includes("Content Security Policy")) errors.push(m.text()); });
  await page.goto("/");
  await page.getByLabel("Your area number").fill("7");
  await page.getByRole("button", { name: "Continue" }).click();
  await expect(page.getByRole("status", { name: "Connection" })).toHaveText(/Online/);
  await page.evaluate(() => navigator.serviceWorker.ready);

  await context.setOffline(true);
  await expect(page.getByRole("status", { name: "Connection" })).toHaveText(/Offline/);
  await page.getByRole("button", { name: "Request help" }).click();
  await page.getByRole("radio", { name: "Rescue" }).check();
  await page.getByLabel("What is happening?").fill("Water is at the first floor");
  await page.getByRole("button", { name: "Save and send" }).click();

  const mine = page.getByRole("region", { name: "My reports" });
  await expect(mine).toContainText("Saved on this phone");
  await expect(mine).toContainText("Water is at the first floor");
  await expect(mine).not.toContainText("Delivered");                      // nothing has been sent
  expect(sql("SELECT count(*) FROM events")).toBe("0");

  await page.reload();                                                     // still offline
  await expect(page.getByRole("region", { name: "My reports" })).toContainText("Saved on this phone");

  await context.setOffline(false);
  await expect(mine).toContainText("Delivered to server", { timeout: 30_000 });
  expect(sql("SELECT count(*) FROM events WHERE kind = 1 AND region = 7 AND category = 2 AND body = 'Water is at the first floor'")).toBe("1");

  await respond({ eid: "b".repeat(32), kind: 2, incident: 1 });
  await expect(mine).toContainText("Acknowledged by a responder", { timeout: 30_000 });
  await respond({ eid: "c".repeat(32), kind: 6, region: 7, body: "Boats are coming from the north bridge" });
  await expect(page.getByRole("region", { name: "Alerts for your area" })).toContainText("Boats are coming", { timeout: 30_000 });

  await page.getByRole("button", { name: "I am safe" }).click();
  await expect(mine).toContainText("Safety: I am safe");
  await expect.poll(() => sql("SELECT count(*) FROM events WHERE kind = 5 AND status = 1"), { timeout: 30_000 }).toBe("1");
  await respond({ eid: "d".repeat(32), kind: 4, incident: 1 });
  await expect(mine).toContainText("Resolved", { timeout: 30_000 });
  expect(sql("SELECT count(*) FROM events WHERE kind = 1")).toBe("1");
  expect(errors).toEqual([]);
});

/** Opens the app for an area; the safety buttons and their section. */
async function inArea(page: import("@playwright/test").Page, area: number) {
  await page.goto("/");
  await page.getByLabel("Your area number").fill(String(area));
  await page.getByRole("button", { name: "Continue" }).click();
  return page.getByRole("region", { name: "My safety" });
}
const safetyRow = (area: number) => sql(`SELECT status, lat, lon FROM events WHERE kind = 5 AND region = ${area} ORDER BY seq`);

test("a safety status carries the approximate location and says what became of it", async ({ page, context }) => {
  await context.grantPermissions(["geolocation"]);
  await context.setGeolocation({ latitude: 19.07604, longitude: 72.87766 });
  const safety = await inArea(page, 21);
  await expect(safety.getByRole("checkbox", { name: /approximate location/ })).toBeChecked();
  await safety.getByRole("button", { name: "I need help" }).click();
  await expect(safety.getByRole("status")).toContainText("Safety: I need help");
  await expect(safety.getByRole("status")).toContainText("Delivered to server", { timeout: 30_000 });
  expect(safetyRow(21)).toBe("2|1907600|7287800");                          // about 100 m, no finer
});

test("without the tick no location is sent, also after a reload", async ({ page, context }) => {
  await context.grantPermissions(["geolocation"]);
  await context.setGeolocation({ latitude: 19.07604, longitude: 72.87766 });
  const safety = await inArea(page, 22);
  await safety.getByRole("checkbox", { name: /approximate location/ }).uncheck();
  await page.reload();
  await expect(safety.getByRole("checkbox", { name: /approximate location/ })).not.toBeChecked();
  await safety.getByRole("button", { name: "I am safe" }).click();
  await expect(safety.getByRole("status")).toContainText("Delivered to server", { timeout: 30_000 });
  expect(safetyRow(22)).toBe("1||");
});

test("an unanswered location question does not hold back a call for help", async ({ page }) => {
  await page.addInitScript(() => { navigator.geolocation.getCurrentPosition = () => {}; });   // never answers
  const safety = await inArea(page, 23);
  await safety.getByRole("button", { name: "I need help" }).click();
  await expect(safety.getByRole("status")).toContainText("Getting your location");
  await expect(safety.getByRole("status")).toContainText("Delivered to server", { timeout: 30_000 });
  await expect(safety.getByRole("status")).toContainText("without a location");
  expect(safetyRow(23)).toBe("2||");
});

test("buttons answer the pointer", async ({ browser, baseURL }) => {
  // a mouse: the project's phone settings would otherwise apply here too
  const desktop = await browser.newContext({ baseURL: baseURL!, hasTouch: false, isMobile: false, viewport: { width: 1200, height: 800 } });
  const page = await desktop.newPage();
  const safety = await inArea(page, 24);
  for (const button of [safety.getByRole("button", { name: "I am safe" }), safety.getByRole("button", { name: "I need help" }),
    page.getByRole("button", { name: "Request help" })]) {
    const colour = () => button.evaluate((b) => getComputedStyle(b).backgroundColor);
    await page.mouse.move(0, 0);
    const before = await colour();
    await button.hover();
    await expect.poll(colour).not.toBe(before);
  }
  await desktop.close();
});

test("speaks Hindi and Marathi, keeps the choice and works offline in it", async ({ page, context }) => {
  await page.goto("/");
  await page.getByRole("combobox", { name: /Language/ }).selectOption("hi");
  await expect(page.locator("html")).toHaveAttribute("lang", "hi");
  await page.getByLabel("आपके इलाके का नंबर").fill("8");
  await page.getByRole("button", { name: "आगे बढ़ें" }).click();
  await expect(page.getByRole("button", { name: "मदद माँगें" })).toBeVisible();
  await page.evaluate(() => navigator.serviceWorker.ready);

  await context.setOffline(true);
  await page.reload();
  await page.getByRole("button", { name: "मदद माँगें" }).click();
  await page.getByRole("button", { name: "सहेजें और भेजें" }).click();
  await expect(page.getByRole("alert")).toHaveText("चुनें कि आपको किस तरह की मदद चाहिए।");
  await page.getByRole("radio", { name: "पानी" }).check();
  await page.getByRole("button", { name: "सहेजें और भेजें" }).click();
  await expect(page.getByRole("region", { name: "मेरी रिपोर्ट" })).toContainText("मदद: पानी");
  await expect(page.getByRole("region", { name: "मेरी रिपोर्ट" })).toContainText("अभी भेजी नहीं गई");

  await page.getByRole("combobox", { name: /Language/ }).selectOption("mr");
  await expect(page.locator("html")).toHaveAttribute("lang", "mr");
  await expect(page.getByRole("region", { name: "माझे अहवाल" })).toContainText("अजून पाठवलेले नाही");
  await expect(page.getByRole("button", { name: "मदत मागा" })).toBeVisible();
});

test.describe("on a phone set to Marathi", () => {
  test.use({ locale: "mr-IN" });
  test("starts in Marathi", async ({ page }) => {
    await page.goto("/");
    await expect(page.getByLabel("तुमच्या विभागाचा क्रमांक")).toBeVisible();
  });
});

test("leaves the other applications of the server alone", async ({ page }) => {
  await page.goto("/");
  await page.evaluate(() => navigator.serviceWorker.ready);
  await page.reload();                                      // now controlled by the service worker
  await page.goto("/command/");
  await expect(page.getByLabel("Access token")).toBeVisible();
});

test("ships the notices of the code inside it", async ({ request }) => {
  const reply = await request.get("/THIRD-PARTY-LICENSES.txt");
  expect(reply.status()).toBe(200);
  const text = await reply.text();
  for (const part of ["react 19", "react-dom 19", "scheduler 0", "dexie 4", "tailwindcss 4", "Meta Platforms", "Apache License", "Dexie.js",
    "github.com/atharhive/Mina"]) expect(text).toContain(part);
  const ours = text.split("The web applications contain code")[0]!;           // MINA's own licence, above the packages'
  for (const part of ["MIT License", "Copyright (c) 2026 the MINA authors", "Permission is hereby granted"]) expect(ours).toContain(part);
});

test("says plainly that it is not an emergency service", async ({ page }) => {
  await page.goto("/");
  await expect(page.getByText("not a replacement for official emergency services")).toBeVisible();
});
