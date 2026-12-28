/** Runs in every page. It does nothing until the page is asked to be translated. */
(() => {
  "use strict";
  if (window.top !== window || !globalThis.ScreenLingo) return;

  const ask = async (message) => {
    const answer = await browser.runtime.sendMessage(message);
    if (!answer || answer.error) throw new Error(answer?.error ?? "No answer");
    return answer;
  };

  const bridge = {
    translate: async (texts) => (await ask({ translate: texts })).texts,
    image: (source) => ask({ image: source.url, page: location.href }),
  };

  let mode = "original";

  /** What the reader decided for this site: `always` holds a mode, `images` whether pictures are translated. */
  const site = `site:${location.hostname}`;
  let known = null;
  const settings = () => { known ??= ask({ settings: true }).catch((error) => { known = null; throw error; }); return known; };
  const choices = async () => (await browser.storage.local.get(site))[site] ?? {};

  async function setMode(next) {
    if (next === "original") ScreenLingo.stop();
    else if (ScreenLingo.isRunning) ScreenLingo.setMode(next);
    else {
      const [{ target, images }, chosen] = await Promise.all([settings(), choices()]);
      ScreenLingo.start(bridge, { mode: next, target, images: chosen.images ?? images, captions: true });
    }
    mode = next;
  }

  /** Remembers a choice for this site and applies it to the page that is open. */
  async function choose(change) {
    const chosen = { ...await choices(), ...change };
    await browser.storage.local.set({ [site]: chosen });
    if ("images" in change && ScreenLingo.isRunning) {
      ScreenLingo.stop();
      await setMode(mode);
    } else if (chosen.always && mode === "original") await setMode(chosen.always);
    return state();
  }

  async function state() {
    const chosen = await choices();
    const images = chosen.images ?? (await settings()).images;
    return {
      mode, counts: ScreenLingo.counts, hasSelection: ScreenLingo.selection() !== "",
      site: location.hostname, always: Boolean(chosen.always), images: Boolean(images),
    };
  }

  // --- The translation of a selection, next to it ------------------------------------------------

  let card = null;

  async function translateSelection() {
    const selection = getSelection();
    const text = ScreenLingo.selection();
    if (!text || selection.rangeCount === 0) return false;
    const box = selection.getRangeAt(0).getBoundingClientRect();
    show(box, "…");
    try {
      const [translation] = await bridge.translate([text]);
      show(box, translation ?? text);
    } catch (error) {
      show(box, error.message);
    }
    return true;
  }

  function show(box, text) {
    card?.remove();
    card = document.createElement("div");
    // A closed shadow root keeps the style of the page out, and the page itself too.
    const root = card.attachShadow({ mode: "closed" });
    const style = document.createElement("style");
    style.textContent = `
      :host { all: initial; position: absolute; z-index: 2147483647; }
      p { margin: 0; box-sizing: border-box; max-width: min(420px, 100vw - 24px); max-height: 50vh; overflow: auto;
        padding: 12px 14px; border-radius: 14px; border: .5px solid rgba(128, 128, 128, .4); white-space: pre-wrap;
        font: 500 17px/1.4 -apple-system, system-ui, sans-serif; color: #111; background: #fff;
        box-shadow: 0 8px 30px rgba(0, 0, 0, .22); }
      @media (prefers-color-scheme: dark) { p { color: #f5f5f5; background: #1c1c1e } }`;
    const paragraph = document.createElement("p");
    paragraph.textContent = text;
    paragraph.dir = "auto";
    root.append(style, paragraph);
    document.documentElement.append(card);
    const left = Math.max(12, Math.min(box.left, innerWidth - card.offsetWidth - 12));
    Object.assign(card.style, { left: `${left + scrollX}px`, top: `${box.bottom + scrollY + 10}px` });
  }

  addEventListener("pointerdown", (event) => {
    if (card && event.target !== card) { card.remove(); card = null; }
  }, true);

  /** A site that is always translated keeps the mode that was used on it last. */
  async function change(next) {
    await setMode(next);
    if (next !== "original" && (await choices()).always) await choose({ always: next });
  }

  choices().then((chosen) => { if (chosen.always) return setMode(chosen.always); }).catch(() => {});

  browser.runtime.onMessage.addListener((message, _sender, reply) => {
    switch (message.command) {
      case "state": state().then(reply, (error) => reply({ error: error.message })); return true;
      case "mode": change(message.mode).then(() => reply({ mode }), (error) => reply({ error: error.message })); return true;
      case "choose": choose(message.change).then(reply, (error) => reply({ error: error.message })); return true;
      case "selection": translateSelection().then((found) => reply({ found })); return true;
      default: return false;
    }
  });
})();
