// Runs the scripts of the Safari extension against a stand-in for Safari and the app.
const { test, before, after } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const ROOT = path.join(__dirname, "../..");
const FOLDER = path.join(ROOT, "Extensions/Safari/Resources");
const read = (name) => fs.readFileSync(path.join(FOLDER, name), "utf8");
const PAGE = fs.readFileSync(path.join(ROOT, "Packages/ScreenLingoCore/Sources/ScreenLingoCore/Resources/page.js"), "utf8");

let browser;
before(async () => { browser = await chromium.launch(); });
after(async () => { await browser.close(); });

async function open(html) {
  const page = await browser.newPage({ viewport: { width: 400, height: 800 } });
  await page.setContent(html);
  await page.evaluate(() => {
    globalThis.asked = [];
    globalThis.browser = {
      runtime: {
        onMessage: { addListener: (listener) => { globalThis.listener = listener; } },
        sendMessage: async (message) => {
          asked.push(message);
          if (message.settings) return { target: "it", mode: "both", images: false };
          if (globalThis.fails) return { error: "No key" };
          return { texts: message.translate.map((text) => text.toUpperCase()) };
        },
      },
    };
    globalThis.tell = (message) => new Promise((resolve) => {
      if (!listener(message, {}, resolve)) setTimeout(resolve, 50);
    });
  });
  await page.addScriptTag({ content: PAGE });
  await page.addScriptTag({ content: read("content.js") });
  return page;
}

test("a page stays as it is until asked, and goes back", async () => {
  const page = await open("<p id=a>The train leaves at noon from platform four.</p>");
  await page.waitForTimeout(150);
  assert.equal(await page.evaluate(() => asked.length), 0);
  await page.evaluate(() => tell({ command: "mode", mode: "both" }));
  await page.waitForTimeout(400);
  assert.match(await page.locator("body").innerText(), /THE TRAIN LEAVES/);
  assert.equal((await page.evaluate(() => tell({ command: "state" }))).mode, "both");
  await page.evaluate(() => tell({ command: "mode", mode: "original" }));
  await page.waitForTimeout(100);
  assert.equal(await page.locator("body").innerText(), "The train leaves at noon from platform four.");
  await page.close();
});

test("a selection is translated next to it, and a problem is shown", async () => {
  const page = await open("<p id=a>Mind the gap</p>");
  const select = () => page.evaluate(() => {
    getSelection().selectAllChildren(document.getElementById("a"));
    return tell({ command: "selection" });
  });
  assert.deepEqual(await select(), { found: true });
  assert.deepEqual(await page.evaluate(() => asked.at(-1)), { translate: ["Mind the gap"] });
  const cards = () => page.evaluate(() => document.documentElement.querySelectorAll(":scope > div").length);
  assert.equal(await cards(), 1);
  await page.mouse.click(300, 700);
  assert.equal(await cards(), 0);
  await page.evaluate(() => { globalThis.fails = true; });
  assert.deepEqual(await select(), { found: true });
  await page.close();
});

test("every language has every text", () => {
  const keys = (language) => Object.keys(JSON.parse(read(`_locales/${language}/messages.json`))).sort();
  for (const language of fs.readdirSync(path.join(FOLDER, "_locales"))) assert.deepEqual(keys(language), keys("en"));
  const used = [...read("popup.html").matchAll(/data-text="(\w+)"/g), ...read("manifest.json").matchAll(/__MSG_(\w+)__/g)];
  for (const [, key] of used) assert.ok(keys("en").includes(key), key);
});
