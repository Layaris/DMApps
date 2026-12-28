// Runs the page translator in a real browser: node --test Tests/web
const { test, before, after } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const RESOURCES = path.join(__dirname, "../../Packages/ScreenLingoCore/Sources/ScreenLingoCore/Resources");
const SCRIPT = fs.readFileSync(path.join(RESOURCES, "page.js"), "utf8");

let browser;
before(async () => { browser = await chromium.launch(); });
after(async () => { await browser.close(); });

/** Opens a page whose "translation" is the text in capitals, with the tags kept. */
async function open(html, settings = {}) {
  const page = await browser.newPage({ viewport: { width: 400, height: 800 } });
  await page.setContent(html);
  await page.addScriptTag({ content: SCRIPT });
  await page.evaluate((settings) => {
    globalThis.asked = [];
    globalThis.fails = false;
    ScreenLingo.start({
      translate: async (texts) => {
        if (globalThis.fails) throw new Error("offline");
        asked.push(...texts);
        return texts.map((text) => (text === "SAME" ? null : text.toUpperCase()));
      },
      image: async () => ({ blocks: [{ x: 0.1, y: 0.1, width: 0.5, height: 0.2, text: "CIAO", background: "#fff", ink: "#000" }] }),
    }, { mode: "both", target: "it", ...settings });
  }, settings);
  await page.waitForTimeout(200);
  return page;
}

const visibleText = (page, selector) => page.locator(selector).innerText();

/** The text that takes up room; originals hidden by a font size of zero do not. */
const drawnText = (page, selector) => page.locator(selector).evaluate((element) => {
  const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
  let text = "";
  while (walker.nextNode()) {
    const range = document.createRange();
    range.selectNode(walker.currentNode);
    if (range.getBoundingClientRect().width > 0) text += walker.currentNode.nodeValue;
  }
  return text;
});

test("keeps the original and adds the translation, with its links", async () => {
  const page = await open(`<p id="a">Read <a href="/x">the guide</a> before you start with this.</p>`);
  assert.equal(await visibleText(page, "#a"), "Read the guide before you start with this.\nREAD THE GUIDE BEFORE YOU START WITH THIS.");
  assert.equal(await page.locator("#a .screenlingo-t a").getAttribute("href"), "/x");
  assert.deepEqual(await page.evaluate(() => asked), ["Read <1>the guide</1> before you start with this."]);
});

test("translation only, and back to the untouched page", async () => {
  const html = `<div><h1 id="h"><a href="/y">A long enough headline for a page</a></h1><p id="b">One <b>two</b> three.</p></div>`;
  const page = await open(html, { mode: "only" });
  assert.equal(await drawnText(page, "#h"), "A LONG ENOUGH HEADLINE FOR A PAGE");
  assert.equal(await page.locator("#h > a").getAttribute("href"), "/y");
  assert.equal(await drawnText(page, "#b"), "ONE TWO THREE.");
  const height = await page.locator("#b").evaluate((element) => element.offsetHeight);
  assert.ok(height > 10 && height < 40, `one line, not ${height}px`);
  await page.evaluate(() => ScreenLingo.stop());
  assert.equal(await page.evaluate(() => document.body.innerHTML.replace(/ class=""/g, "")), html);
});

test("short labels are replaced, code and inputs are left alone", async () => {
  const page = await open(`<nav><a id="n" href="#">Home</a></nav><pre id="c">let a = b</pre><p translate="no" id="d">Brand name</p>`);
  assert.equal(await drawnText(page, "#n"), "HOME");
  assert.deepEqual(await page.evaluate(() => asked), ["Home"]);
});

test("follows a page that changes", async () => {
  const page = await open(`<div id="list"><p>First item of the list</p></div>`);
  await page.evaluate(() => {
    const item = document.createElement("p");
    item.textContent = "Second item of the list";
    list.append(item);
    list.firstElementChild.firstChild.nodeValue = "Edited item of the list";
  });
  await page.waitForTimeout(200);
  assert.equal(await visibleText(page, "#list"),
    "Edited item of the list\nEDITED ITEM OF THE LIST\n\nSecond item of the list\nSECOND ITEM OF THE LIST");
});

test("translates what is near the screen, once per text", async () => {
  const items = Array.from({ length: 200 }, (_, n) => `<p style="height:60px">Row number ${n % 100} here</p>`).join("");
  const page = await open(items);
  const count = await page.evaluate(() => asked.length);
  assert.ok(count > 10 && count < 60, `asked for ${count}`);
  await page.evaluate(() => scrollTo(0, document.body.scrollHeight));
  await page.waitForTimeout(300);
  const all = await page.evaluate(() => asked);
  assert.equal(new Set(all).size, all.length);
});

test("a failure leaves the page readable and can be retried", async () => {
  const page = await open(`<p id="e">Something to translate</p>`);
  await page.evaluate(() => { fails = true; });
  await page.evaluate(() => { const p = document.createElement("p"); p.id = "f"; p.textContent = "Another line to translate"; document.body.append(p); });
  await page.waitForTimeout(200);
  assert.equal(await visibleText(page, "#f"), "Another line to translate");
  assert.equal(await page.evaluate(() => ScreenLingo.counts.failed), 1);
  await page.evaluate(() => { fails = false; ScreenLingo.retry(); });
  await page.waitForTimeout(200);
  assert.match(await visibleText(page, "#f"), /ANOTHER LINE/);
});

test("draws translations over the pictures of a comic", async () => {
  const picture = `data:image/svg+xml,${encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="600" height="800"/>')}`;
  const page = await open(`<img id="p" style="width:300px" src="${picture}">`, { images: true });
  await page.waitForTimeout(300);
  const [image, bubble] = await page.evaluate(() => [p, document.querySelector(".screenlingo-bubble")].map((node) => node.getBoundingClientRect().toJSON()));
  assert.ok(Math.abs(bubble.left - image.left - 30) < 1 && Math.abs(bubble.width - 150) < 1);
  const size = await page.evaluate(() => parseFloat(document.querySelector(".screenlingo-bubble").style.fontSize));
  assert.ok(size > 25, `the text fills its bubble: ${size}px`);
});

test("shows video subtitles in two languages", async () => {
  const page = await open(`<div><video id="v" style="width:320px;height:180px"></video></div>`);
  await page.evaluate(() => {
    const track = v.addTextTrack("subtitles", "English", "en");
    track.mode = "showing";
    track.addCue(new VTTCue(0, 5, "Hello <i>there</i>"));
    Object.defineProperty(track, "activeCues", { value: track.cues });
  });
  await page.waitForTimeout(700);
  assert.equal(await visibleText(page, ".screenlingo-captions"), "Hello there\nHELLO THERE");
});

test("reads a page as a chapter", async () => {
  const paragraphs = Array.from({ length: 12 }, (_, n) => `<p>This is paragraph ${n} of the chapter.</p>`).join("");
  const page = await open(`<h1>Chapter 3</h1><nav><p>Menu</p></nav><article>${paragraphs}</article><a href="https://a.b/4">Next chapter »</a>`);
  await page.evaluate(() => ScreenLingo.stop());
  const article = await page.evaluate(() => ScreenLingo.article());
  assert.equal(article.title, "Chapter 3");
  assert.equal(article.paragraphs.length, 12);
  assert.equal(article.next, "https://a.b/4");
});

test("the local network page follows the lines", async () => {
  const page = await browser.newPage();
  await page.addInitScript(() => { globalThis.EventSource = class { constructor() { globalThis.feed = this; } }; });
  await page.route("http://screenlingo.test/**", (route) =>
    route.fulfill({ contentType: "text/html", body: fs.readFileSync(path.join(RESOURCES, "lan.html"), "utf8") }));
  await page.goto("http://screenlingo.test/?c=1");
  const send = (lines) => page.evaluate((lines) => feed.onmessage({ data: JSON.stringify({ lines }) }), lines);
  await send([{ id: 1, source: "一", translation: "Uno" }, { id: 2, source: "二" }]);
  await send([{ id: 2, source: "二", translation: "Due <b>" }, { id: 3, source: "三", translation: "Tre" }]);
  assert.equal(await visibleText(page, "#lines"), "二\nDue <b>\n三\nTre");
});
