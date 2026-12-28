// Draws the icon into the asset catalogues: node Design/render.js
const { chromium } = require("playwright");
const { join } = require("path");
const { mkdirSync, writeFileSync } = require("fs");

const root = join(__dirname, "..");
const icons = join(root, "App/Resources/Assets.xcassets/AppIcon.appiconset");
const json = (folder, content) => {
  mkdirSync(folder, { recursive: true });
  writeFileSync(join(folder, "Contents.json"), JSON.stringify({ ...content, info: { author: "xcode", version: 1 } }, null, 2) + "\n");
};

(async () => {
  const browser = await chromium.launch();
  const draw = async (look, size, path) => {
    const page = await browser.newPage({ viewport: { width: size, height: size } });
    await page.goto("file://" + join(__dirname, "icon.html"));
    await page.evaluate(async (look) => { document.body.className = look; await document.fonts.ready; }, look);
    await page.screenshot({ path });
    await page.close();
  };
  json(join(root, "App/Resources/Assets.xcassets"), {});
  const image = (name, appearance) => ({
    filename: name, idiom: "universal", platform: "ios", size: "1024x1024",
    ...(appearance && { appearances: [{ appearance: "luminosity", value: appearance }] }),
  });
  json(icons, { images: [image("light.png"), image("dark.png", "dark"), image("tinted.png", "tinted")] });
  for (const look of ["light", "dark", "tinted"]) await draw(look, 1024, join(icons, `${look}.png`));
  await draw("light", 128, join(root, "Extensions/Safari/Resources/icon-128.png"));
  await browser.close();
})();
