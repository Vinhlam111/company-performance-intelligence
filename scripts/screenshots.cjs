// Captures the README screenshots from a running dashboard.  node scripts/screenshots.cjs [url]
const { chromium } = require("playwright");
const base = process.argv[2] ?? "http://localhost:4173";
const shots = [
  ["01-company-overview", "/?company=AAPL", 1360, {}],
  ["02-quarterly-view", "/?company=WMT&basis=quarterly", 1360, {}],
  ["03-company-comparison", "/?tab=compare&tickers=AMZN-GOOGL-META-MSFT-NVDA", 1360, {}],
  ["04-sql-library", "/?tab=sql&query=05_margin_bridge", 1360, {}],
  ["05-data-quality", "/?tab=data", 1360, {}],
  ["06-dark-mode", "/?company=MSFT", 1360, { colorScheme: "dark" }],
  ["07-mobile", "/?company=MSFT", 390, {}],
  ["08-segments", "/?company=AMZN", 1360, { section: "segments" }],
  ["09-quarterly-segments", "/?company=GOOGL&basis=quarterly", 1360, { section: "segments" }],
];
(async () => {
  const browser = await chromium.launch();
  let failed = false;
  await Promise.all(shots.map(async ([name, path, width, { section, ...opts }]) => {
    const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: 2, ...opts });
    page.on("console", (m) => { if (m.type() === "error") { failed = true; console.log(name, m.text()); } });
    page.on("pageerror", (e) => { failed = true; console.log(name, e.message); });
    await page.goto(base + path, { waitUntil: "networkidle" });
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    if (overflow > 0) { failed = true; console.log(name, `overflows by ${overflow}px`); }
    const target = section ? page.locator(`section[aria-labelledby=${section}]`) : page;
    await target.screenshot({ path: `docs/screenshots/${name}.png`, ...(section ? {} : { fullPage: true }) });
  }));
  await browser.close();
  process.exit(failed ? 1 : 0);
})();
