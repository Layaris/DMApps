// Draws the pictures the tests of the interface open: node Tests/ui/fixtures.js
const { chromium } = require("playwright");
const { join } = require("node:path");
const { writeFileSync } = require("node:fs");
const { execFileSync } = require("node:child_process");
const { mkdtempSync } = require("node:fs");
const { tmpdir } = require("node:os");

const font = "font-family: IPAPGothic, 'Hiragino Sans', sans-serif";
const PICTURES = {
  "notice.png": [900, 1200, `<body style="margin:0;padding:80px 70px;background:#fbfaf7;color:#1d2a38;${font}">
    <h1 style="font-size:58px;margin:0 0 60px;border-bottom:4px solid #1d2a38;padding-bottom:36px">臨時休館のお知らせ</h1>
    <p style="font-size:40px;line-height:1.9">設備点検のため、1月12日は終日休館いたします。</p>
    <p style="font-size:40px;line-height:1.9">ご予約のお客様には個別にご連絡いたします。</p>
    <p style="font-size:44px;margin-top:80px">開館時間</p><p style="font-size:40px">9:00 - 17:30</p></body>`],
  "menu.png": [900, 1200, `<body style="margin:0;padding:70px;background:#23201d;color:#f4ede0;${font}">
    <h1 style="font-size:50px">焼き物</h1>${row("焼き鳥盛り合わせ", 980)}${row("鮭の塩焼き", 850)}
    <h1 style="font-size:50px;margin-top:80px">ご飯・汁物</h1>${row("親子丼", 920)}${row("味噌汁", 180)}</body>`],
  "chat.png": [1206, 2622, chat("Yuki", [
    ["明日の集合場所、変わりました！", 0], ["え、どこになったの？", 1], ["7時に駅の正面入口で会いましょう。", 0],
    ["雨が降ったら中で待っててね", 0], ["了解！傘を持っていきます", 1],
  ])],
};
const bubble = (x, y, text) => `<div style="position:absolute;left:${x}px;top:${y}px;padding:44px 34px;border:5px solid #000;border-radius:50%;background:#fff;writing-mode:vertical-rl;font-size:44px;line-height:1.35">${text}</div>`;
const comic = (one, two, shade) => `<body style="margin:0;${font}"><div style="position:relative;height:1400px;background:repeating-linear-gradient(${shade}deg,#fff 0 14px,#dcdcdc 14px 18px)">
  ${bubble(660, 90, one)}${bubble(110, 760, two)}</div></body>`;

function row(name, price) {
  return `<p style="font-size:40px;display:flex;justify-content:space-between"><span>${name}</span><span>${price}円</span></p>`;
}

/** The screen of a messaging app, in the size of an iPhone's screen. */
function chat(name, messages) {
  const line = ([text, mine]) => `<div style="align-self:${mine ? "flex-end" : "flex-start"};max-width:860px;padding:30px 40px;
    border-radius:52px;font-size:50px;line-height:1.45;background:${mine ? "#2f6fde;color:#fff" : "#fff;color:#111"}">${text}</div>`;
  return `<body style="margin:0;background:#e9edf2;${font}"><div style="height:2622px;display:flex;flex-direction:column">
    <div style="background:#fff;padding:190px 60px 44px;font-size:58px;font-weight:bold;text-align:center">${name}</div>
    <div style="display:flex;flex-direction:column;gap:34px;padding:70px 44px">${messages.map(line).join("")}</div></div></body>`;
}

(async () => {
  const browser = await chromium.launch();
  const draw = async (width, height, html, path) => {
    const page = await browser.newPage({ viewport: { width, height } });
    await page.setContent(`<meta charset="utf-8">${html}`);
    await page.screenshot({ path });
    await page.close();
  };
  const folder = join(__dirname, "Fixtures");
  for (const [name, [width, height, html]] of Object.entries(PICTURES)) await draw(width, height, html, join(folder, name));
  // The page of the diner as an iPhone shows it.
  const diner = await browser.newPage({ viewport: { width: 402, height: 874 }, deviceScaleFactor: 3 });
  await diner.goto(`file://${join(__dirname, "Pages", "diner.html")}`);
  await diner.screenshot({ path: join(folder, "diner.png") });
  await diner.close();
  const work = mkdtempSync(join(tmpdir(), "comic"));
  await draw(1000, 1400, comic("もう帰る<br>時間だよ", "あと少し<br>だけ待って", 45), join(work, "01.png"));
  await draw(1000, 1400, comic("雨が降って<br>きたね", "傘を<br>忘れた", 135), join(work, "02.png"));
  execFileSync("python3", ["-c", "import sys, zipfile\nwith zipfile.ZipFile(sys.argv[1], 'w') as z:\n  for n in ('01.png', '02.png'): z.write(sys.argv[2] + '/' + n, n)", join(folder, "Rain.cbz"), work]);
  await browser.close();
  writeFileSync(join(folder, "Meeting.srt"), [
    ["00:00:01,000", "00:00:04,000", "Good morning, everyone."],
    ["00:00:04,500", "00:00:08,000", "The new office opens on the third of March."],
    ["00:00:08,500", "00:00:12,000", "Anna will book the room before Friday."],
  ].map(([from, to, text], index) => `${index + 1}\n${from} --> ${to}\n${text}\n`).join("\n"));
  writeFileSync(join(folder, "Harbour.txt"), "Chapter 1\n\nThe harbour was silent.\n\nMira counted the boats twice, because one of them had not been there the evening before.\n\nNobody in Grey Harbour bought a boat in winter.\n\nChapter 2\n\nThe owner came at noon.\n");
})();
