// Chromium Playwright smoke check for built Recollect.jl docs (dist/).
// Usage: node docs/smoke_check.mjs [dist_dir]
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const DIST_DIR = path.resolve(process.argv[2] || path.join(HERE, "dist"));
const BASE_PREFIX = "/Recollect.jl";

const candidates = [
  process.env.PLAYWRIGHT_NODE_MODULES,
  path.join(HERE, "..", "node_modules/"),
  path.join(HERE, "..", "..", "Therapy.jl", "node_modules/"),
].filter(Boolean);

let chromium = null;
for (const c of candidates) {
  try {
    chromium = createRequire(c.endsWith("/") ? c : c + "/")("playwright").chromium;
    break;
  } catch { }
}
if (!chromium) {
  console.error("playwright not found (tried: " + candidates.join(", ") + ")");
  process.exit(2);
}

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".mjs": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".wasm": "application/wasm",
  ".svg": "image/svg+xml",
  ".json": "application/json; charset=utf-8",
  ".png": "image/png",
};

const server = http.createServer((req, res) => {
  const urlPath = (req.url || "/").split("?")[0];
  let rel = urlPath;
  if (rel.startsWith(BASE_PREFIX + "/")) rel = rel.slice(BASE_PREFIX.length);
  else if (rel === BASE_PREFIX) rel = "/";

  let target = path.join(DIST_DIR, rel);
  if (fs.existsSync(target) && fs.statSync(target).isDirectory()) {
    target = path.join(target, "index.html");
  }
  if (!target.startsWith(DIST_DIR) || !fs.existsSync(target) || fs.statSync(target).isDirectory()) {
    res.writeHead(404);
    res.end("Not found: " + urlPath);
    return;
  }
  const ext = path.extname(target).toLowerCase();
  res.writeHead(200, { "Content-Type": MIME[ext] || "application/octet-stream" });
  fs.createReadStream(target).pipe(res);
});

await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const { port } = server.address();
const origin = `http://127.0.0.1:${port}`;

const browser = await chromium.launch();
try {
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  const errors = [];
  page.on("pageerror", (e) => errors.push(`pageerror: ${e.message}`));
  page.on("console", (msg) => {
    if (msg.type() === "error") {
      const txt = msg.text();
      if (!txt.includes("fonts.googleapis.com")) {
        errors.push(`console.error: ${txt}`);
      }
    }
  });

  // 1. Landing page: SyncPlayground WasmGC island hydrates and updates reactive counts
  await page.goto(`${origin}${BASE_PREFIX}/`, { waitUntil: "networkidle" });
  await page.waitForSelector("[data-sync-playground]");
  await page.click("[data-btn-insert]");
  await page.waitForFunction(() => {
    const total = document.querySelector("[data-total-tasks]");
    const open = document.querySelector("[data-open-tasks]");
    return total && open && total.textContent.trim() === "4" && open.textContent.trim() === "3";
  }, { timeout: 10000 });
  await page.click("[data-btn-occ]");
  await page.waitForFunction(() => {
    const occ = document.querySelector("[data-occ-retries]");
    return occ && occ.textContent.trim() === "1";
  }, { timeout: 10000 });

  // 2. DarkModeToggle WasmGC island toggles .dark class
  await page.click('button[aria-label="Toggle color theme"]');
  const isDark = await page.evaluate(() => document.documentElement.classList.contains("dark"));
  if (!isDark) throw new Error("DarkModeToggle did not activate .dark");

  // 3. Soft SPA navigation across all docs routes
  for (const route of ["/getting-started/", "/guide/", "/backends/", "/api/"]) {
    await page.click(`nav[aria-label="Main navigation"] a[href="${BASE_PREFIX}${route}"]`);
    await page.waitForURL(`**${BASE_PREFIX}${route}`, { timeout: 10000 });
    const h1 = await page.locator("h1").textContent();
    if (!h1 || !h1.trim()) throw new Error(`Missing h1 on ${route}`);
  }

  console.log("RECOLLECT DOCS SMOKE OK: SyncPlayground + DarkModeToggle + all 5 routes verified");
  if (errors.length > 0) {
    throw new Error("Recollect docs smoke errors:\n" + errors.join("\n"));
  }
} finally {
  await browser.close();
  server.close();
}
