/**
 * Translates a web page in place. Runs in ScreenLingo's browser and in the Safari extension; each of
 * them provides a bridge:
 *
 *   translate(texts: string[]) → Promise<(string | null)[]>   null keeps the original
 *   image(source: {url, width, height}) → Promise<{blocks: Block[]} | null>
 *   status({translated, pending, failed})                     optional
 *
 * The page's own nodes are never moved or edited. Translations are added next to them and the
 * originals are hidden with CSS, so scripts that manage the page keep working and everything can
 * be taken back.
 */
(() => {
  "use strict";
  if (globalThis.ScreenLingo) return;

  const SKIPPED = new Set([
    "SCRIPT", "STYLE", "NOSCRIPT", "TEXTAREA", "INPUT", "SELECT", "CODE", "PRE", "KBD", "SAMP",
    "SVG", "MATH", "CANVAS", "IFRAME", "OBJECT", "TEMPLATE", "AUDIO", "VIDEO", "RT", "RP",
  ]);
  const LETTER = /\p{L}/u;
  const BATCH_ITEMS = 40;
  const BATCH_CHARACTERS = 3000;
  const PARALLEL_REQUESTS = 3;

  const STYLE = `
    .screenlingo-t { all: unset; font: inherit; color: inherit; unicode-bidi: isolate; }
    .screenlingo-t.screenlingo-below { display: block; margin-top: .3em; }
    .screenlingo-both > .screenlingo-t.screenlingo-below { opacity: .92; border-inline-start: .18em solid #ffd60a; padding-inline-start: .5em; }
    .screenlingo-only { font-size: 0 !important; letter-spacing: 0 !important; }
    .screenlingo-only > :not(.screenlingo-t) { display: none !important; }
    .screenlingo-wait { background: linear-gradient(90deg, transparent, rgba(255, 214, 10, .28), transparent) 0 0 / 60% 100% no-repeat !important; animation: screenlingo-wait 1.1s linear infinite; }
    @keyframes screenlingo-wait { from { background-position: -150% 0 } to { background-position: 250% 0 } }
    @media (prefers-reduced-motion: reduce) { .screenlingo-wait { animation: none; background: rgba(255, 214, 10, .12) !important } }
    .screenlingo-page { position: absolute; pointer-events: none; z-index: 2147483000; overflow: hidden; }
    .screenlingo-bubble { position: absolute; display: flex; align-items: center; justify-content: center; text-align: center;
      font: 600 12px/1.18 -apple-system, system-ui, sans-serif; border-radius: 6px; padding: 1px 3px; box-sizing: border-box;
      overflow: hidden; overflow-wrap: anywhere; hyphens: auto; }
    .screenlingo-captions { position: absolute; left: 4%; right: 4%; bottom: 9%; z-index: 2147483001; text-align: center; pointer-events: none;
      font: 600 clamp(15px, 2.6vw, 30px)/1.3 -apple-system, system-ui, sans-serif; color: #fff; }
    .screenlingo-captions span { background: rgba(0, 0, 0, .78); border-radius: .25em; padding: .08em .4em; box-decoration-break: clone; -webkit-box-decoration-break: clone; }
    .screenlingo-captions .screenlingo-original { display: block; font-size: .74em; font-weight: 500; opacity: .85; margin-bottom: .2em; }
  `;

  let bridge = null;
  let options = { mode: "both", target: "en", images: false, captions: true };
  let run = null;

  // --- Finding the text -------------------------------------------------------------------------

  const isInline = (element) => {
    const display = getComputedStyle(element).display;
    return display.startsWith("inline") || display === "contents" || display.startsWith("ruby");
  };

  const isSkipped = (element) =>
    SKIPPED.has(element.tagName.toUpperCase()) || element.isContentEditable ||
    element.translate === false || element.classList.contains("notranslate") ||
    element.classList.contains("screenlingo-t") || element.classList.contains("screenlingo-page") ||
    element.classList.contains("screenlingo-captions");

  const hasText = (node) => LETTER.test(node.nodeValue);

  /** Calls `found` with every element whose content is a single run of text. */
  function findUnits(root, found) {
    if (root.nodeType !== Node.ELEMENT_NODE || isSkipped(root)) return;
    if (root.shadowRoot) for (const child of root.shadowRoot.children) findUnits(child, found);
    let direct = false;
    const blocks = [];
    for (const child of root.childNodes) {
      if (child.nodeType === Node.TEXT_NODE) direct ||= hasText(child);
      else if (child.nodeType === Node.ELEMENT_NODE && !isSkipped(child)) {
        if (isInline(child) && !containsBlock(child)) direct ||= LETTER.test(child.textContent);
        else blocks.push(child);
      }
    }
    if (direct && blocks.length === 0) { found(narrowest(root)); return; }
    for (const child of blocks) findUnits(child, found);
    // Text next to blocks has no element of its own; its inline neighbours still do.
    if (direct) {
      for (const child of root.childNodes) {
        if (child.nodeType === Node.ELEMENT_NODE && !blocks.includes(child) && !isSkipped(child) &&
            LETTER.test(child.textContent)) found(narrowest(child));
      }
    }
  }

  function containsBlock(element) {
    for (const child of element.children) {
      if (isSkipped(child)) continue;
      if (!isInline(child) || containsBlock(child)) return true;
    }
    return false;
  }

  /** Goes down while a single child holds all the text, so that a link around a title survives. */
  function narrowest(element) {
    for (;;) {
      const parts = [...element.childNodes].filter((node) =>
        node.nodeType === Node.TEXT_NODE ? node.nodeValue.trim() !== ""
          : node.nodeType === Node.ELEMENT_NODE && !isSkipped(node) && node.textContent.trim() !== "");
      if (parts.length !== 1 || parts[0].nodeType !== Node.ELEMENT_NODE) return element;
      element = parts[0];
    }
  }

  // --- Keeping links and emphasis ---------------------------------------------------------------

  /** Writes the content as text with numbered tags: `Read <1>the guide</1> first`. */
  function serialize(element) {
    const inline = [];
    const write = (node) => {
      let text = "";
      for (const child of node.childNodes) {
        if (child.nodeType === Node.TEXT_NODE) text += child.nodeValue.replace(/\s+/g, " ").replace(/[<>]/g, " ");
        else if (child.nodeType === Node.ELEMENT_NODE && !isSkipped(child)) {
          if (child.tagName === "BR") { text += " "; continue; }
          const inner = write(child);
          if (inner.trim() === "") continue;
          if (child.tagName === "RUBY" || child.tagName === "RB") { text += inner; continue; }
          inline.push(child);
          const number = inline.length;
          const nested = inner.replace(/^\s+|\s+$/g, "");
          text += `${/^\s/.test(inner) ? " " : ""}<${number}>${nested}</${number}>${/\s$/.test(inner) ? " " : ""}`;
        }
      }
      return text;
    };
    return { text: write(element).trim(), inline };
  }

  /** Builds nodes from a translation with numbered tags. Tags that got lost leave plain text. */
  function deserialize(text, inline) {
    const root = document.createDocumentFragment();
    const stack = [{ node: root, number: 0 }];
    for (const piece of text.split(/(<\/?\d+>)/)) {
      const tag = /^<(\/?)(\d+)>$/.exec(piece);
      const top = stack[stack.length - 1];
      if (!tag) {
        if (piece) top.node.append(piece);
      } else if (tag[1]) {
        if (stack.length > 1 && top.number === Number(tag[2])) stack.pop();
      } else if (inline[Number(tag[2]) - 1]) {
        const copy = inline[Number(tag[2]) - 1].cloneNode(false);
        copy.removeAttribute("id");
        top.node.append(copy);
        stack.push({ node: copy, number: Number(tag[2]) });
      }
    }
    return root;
  }

  // --- A running translation --------------------------------------------------------------------

  class Run {
    constructor() {
      this.units = new Map();
      this.queue = [];
      this.active = 0;
      this.counts = { translated: 0, pending: 0, failed: 0 };
      this.stopped = false;
      this.memory = new Map();
      this.seen = new IntersectionObserver((entries) => this.appear(entries), { rootMargin: "600px 0px" });
      this.changes = new MutationObserver((records) => this.change(records));
    }

    start() {
      this.style = document.createElement("style");
      this.style.className = "screenlingo-style";
      this.style.textContent = STYLE;
      (document.head ?? document.documentElement).append(this.style);
      this.scan(document.body);
      this.changes.observe(document.body, { childList: true, subtree: true, characterData: true });
      if (options.images) this.pages = new ImagePages(this);
      if (options.captions) this.captions = new VideoCaptions(this);
    }

    stop() {
      this.stopped = true;
      this.seen.disconnect();
      this.changes.disconnect();
      this.pages?.stop();
      this.captions?.stop();
      clearTimeout(this.timer);
      for (const element of this.units.keys()) this.restore(element);
      this.style.remove();
    }

    scan(root) {
      findUnits(root, (element) => {
        if (this.units.has(element)) return;
        const { text, inline } = serialize(element);
        if (text.length < 2 || !LETTER.test(text)) return;
        this.units.set(element, { text, inline, state: "idle" });
        this.seen.observe(element);
      });
    }

    appear(entries) {
      for (const { target, isIntersecting } of entries) {
        const unit = this.units.get(target);
        if (!isIntersecting || !unit || unit.state !== "idle") continue;
        this.seen.unobserve(target);
        unit.state = "queued";
        this.queue.push(target);
      }
      this.flushSoon();
    }

    change(records) {
      const roots = new Set();
      for (const record of records) {
        const element = record.target.nodeType === Node.ELEMENT_NODE ? record.target : record.target.parentElement;
        if (!element || element.closest(".screenlingo-t, .screenlingo-page, .screenlingo-captions")) continue;
        if ([...record.addedNodes, ...record.removedNodes].some((node) => node.classList?.contains("screenlingo-t"))) continue;
        let owner = element;
        while (owner && !this.units.has(owner)) owner = owner.parentElement;
        if (owner) {
          if (serialize(owner).text === this.units.get(owner).text) continue;
          this.restore(owner);
          this.units.delete(owner);
          roots.add(owner);
        } else {
          for (const node of record.addedNodes) if (node.nodeType === Node.ELEMENT_NODE) roots.add(node);
          if (record.type === "characterData") roots.add(element);
        }
      }
      if (roots.size === 0) return;
      for (const element of this.units.keys()) if (!element.isConnected) this.units.delete(element);
      for (const root of roots) if (root.isConnected) this.scan(root);
    }

    flushSoon() {
      clearTimeout(this.timer);
      this.timer = setTimeout(() => this.flush(), 40);
    }

    flush() {
      while (!this.stopped && this.queue.length > 0 && this.active < PARALLEL_REQUESTS) {
        const batch = [];
        let size = 0;
        while (this.queue.length > 0 && batch.length < BATCH_ITEMS) {
          const unit = this.units.get(this.queue[0]);
          if (unit && batch.length > 0 && size + unit.text.length > BATCH_CHARACTERS) break;
          const element = this.queue.shift();
          if (!unit) continue;
          size += unit.text.length;
          batch.push(element);
        }
        if (batch.length > 0) this.send(batch);
      }
    }

    async send(batch) {
      this.active += 1;
      this.count("pending", batch.length);
      const units = batch.map((element) => this.units.get(element));
      batch.forEach((element) => element.classList.add("screenlingo-wait"));
      let answers = null;
      try {
        answers = await this.translate(units.map((unit) => unit.text));
      } catch { /* Counted below; the page keeps its original text. */ }
      this.active -= 1;
      this.count("pending", -batch.length);
      batch.forEach((element, index) => {
        element.classList.remove("screenlingo-wait");
        const unit = this.units.get(element);
        if (this.stopped || unit !== units[index]) return;
        if (!answers) {
          unit.state = "idle";
          this.count("failed", 1);
          return;
        }
        unit.state = "done";
        unit.translation = answers[index];
        this.count("translated", 1);
        this.show(element, unit);
      });
      this.flush();
    }

    /** Asks only for texts not translated before on this page. */
    async translate(texts) {
      const missing = [...new Set(texts.filter((text) => !this.memory.has(text)))];
      if (missing.length > 0) {
        const answers = await bridge.translate(missing);
        missing.forEach((text, index) => this.memory.set(text, answers[index] ?? null));
      }
      return texts.map((text) => this.memory.get(text));
    }

    show(element, unit) {
      this.restore(element);
      const text = unit.translation;
      if (!text || text.trim() === unit.text.trim()) return;
      // A menu entry or a button has no room for two languages.
      const isLabel = unit.text.length <= 24 &&
        (element.closest("nav, button, [role=button], [role=tab], menu") !== null || isInline(element));
      const only = options.mode === "only" || isLabel;
      const holder = document.createElement("font");
      holder.className = only ? "screenlingo-t" : "screenlingo-t screenlingo-below";
      holder.lang = options.target;
      holder.dir = "auto";
      holder.append(deserialize(text, unit.inline));
      if (only) {
        const style = getComputedStyle(element);
        holder.style.setProperty("font-size", style.fontSize, "important");
        holder.style.letterSpacing = "normal";
        if (isLabel) holder.title = unit.text.replace(/<\/?\d+>/g, "");
      }
      element.classList.add(only ? "screenlingo-only" : "screenlingo-both");
      element.append(holder);
    }

    restore(element) {
      element.classList.remove("screenlingo-only", "screenlingo-both", "screenlingo-wait");
      if (element.classList.length === 0) element.removeAttribute("class");
      for (const child of [...element.children]) if (child.classList.contains("screenlingo-t")) child.remove();
    }

    refresh() {
      for (const [element, unit] of this.units) if (unit.state === "done") this.show(element, unit);
    }

    retry() {
      this.counts.failed = 0;
      for (const [element, unit] of this.units) if (unit.state === "idle") this.seen.observe(element);
    }

    count(name, change) {
      this.counts[name] += change;
      bridge.status?.({ ...this.counts });
    }
  }

  // --- Pictures: comics and webtoons ------------------------------------------------------------

  class ImagePages {
    constructor(run) {
      this.run = run;
      this.pages = new Map();
      this.waiting = [];
      this.isBusy = false;
      this.seen = new IntersectionObserver((entries) => {
        for (const { target, isIntersecting } of entries) {
          if (!isIntersecting || this.pages.has(target)) continue;
          this.pages.set(target, null);
          this.waiting.push(target);
        }
        this.next();
      }, { rootMargin: "1200px 0px" });
      this.resizes = new ResizeObserver(() => this.place());
      this.resizes.observe(document.documentElement);
      this.timer = setInterval(() => this.look(), 1000);
      this.look();
    }

    look() {
      for (const image of document.images) {
        if (image.dataset.screenlingo || !image.complete || image.naturalWidth < 300 || image.naturalHeight < 300 ||
            image.clientWidth < 200) continue;
        image.dataset.screenlingo = "1";
        this.seen.observe(image);
      }
    }

    async next() {
      if (this.isBusy) return;
      this.isBusy = true;
      while (this.waiting.length > 0 && !this.run.stopped) {
        const image = this.waiting.shift();
        try {
          const answer = await bridge.image({
            url: image.currentSrc || image.src, width: image.naturalWidth, height: image.naturalHeight,
          });
          if (answer?.blocks.length > 0 && !this.run.stopped) this.draw(image, answer.blocks);
        } catch { /* The page stays readable in the original. */ }
      }
      this.isBusy = false;
    }

    /** Blocks come with positions as shares of the picture. */
    draw(image, blocks) {
      const page = document.createElement("div");
      page.className = "screenlingo-page";
      for (const block of blocks) {
        const bubble = document.createElement("div");
        bubble.className = "screenlingo-bubble";
        bubble.textContent = block.text;
        bubble.lang = options.target;
        Object.assign(bubble.style, {
          left: `${block.x * 100}%`, top: `${block.y * 100}%`,
          width: `${block.width * 100}%`, height: `${block.height * 100}%`,
          background: block.background, color: block.ink,
        });
        page.append(bubble);
      }
      document.body.append(page);
      this.pages.set(image, page);
      this.place();
    }

    place() {
      for (const [image, page] of this.pages) {
        if (!page) continue;
        const box = image.getBoundingClientRect();
        page.hidden = !image.isConnected || box.width === 0;
        Object.assign(page.style, {
          left: `${box.left + scrollX}px`, top: `${box.top + scrollY}px`,
          width: `${box.width}px`, height: `${box.height}px`,
        });
        for (const bubble of page.children) fit(bubble);
      }
    }

    stop() {
      clearInterval(this.timer);
      this.seen.disconnect();
      this.resizes.disconnect();
      for (const [image, page] of this.pages) {
        delete image.dataset.screenlingo;
        page?.remove();
      }
      for (const image of document.images) delete image.dataset.screenlingo;
    }
  }

  /** The largest size at which the text fits its bubble. */
  function fit(element) {
    let low = 7, high = Math.max(8, Math.min(40, element.clientHeight));
    while (high - low > 0.5) {
      const middle = (low + high) / 2;
      element.style.fontSize = `${middle}px`;
      const fits = element.scrollHeight <= element.clientHeight + 1 && element.scrollWidth <= element.clientWidth + 1;
      if (fits) low = middle; else high = middle;
    }
    element.style.fontSize = `${low}px`;
  }

  // --- Video subtitles in two languages ---------------------------------------------------------

  const CAPTION_LINES = [
    ".ytp-caption-window-container .caption-visual-line", ".player-timedtext-text-container",
    ".vjs-text-track-cue", ".shaka-text-container span", ".jw-text-track-cue", ".plyr__caption",
  ].join(", ");

  class VideoCaptions {
    constructor(run) {
      this.run = run;
      this.tracks = new Map();
      this.shown = "";
      this.timer = setInterval(() => this.look(), 250);
    }

    look() {
      const videos = [...document.querySelectorAll("video")].filter((video) => video.clientWidth > 150);
      for (const video of videos) {
        for (const track of video.textTracks) {
          if (track.mode === "disabled" || !["subtitles", "captions"].includes(track.kind)) continue;
          if (!this.tracks.has(track)) this.tracks.set(track, video);
          // ScreenLingo draws both lines itself; the browser's own would cover them.
          if (track.mode === "showing") track.mode = "hidden";
          this.prepare(track, video);
          this.display(video, [...(track.activeCues ?? [])].map((cue) => plain(cue)).join("\n"));
          return;
        }
      }
      const lines = [...document.querySelectorAll(CAPTION_LINES)].filter((line) => line.getClientRects().length > 0);
      if (videos.length > 0) this.display(videos[0], lines.map((line) => line.textContent.trim()).join("\n"), true);
    }

    /** Translates the next minute ahead of time, so the subtitle is there when it is spoken. */
    prepare(track, video) {
      if (this.isPreparing) return;
      const now = video.currentTime;
      const texts = [...(track.cues ?? [])]
        .filter((cue) => cue.endTime > now - 1 && cue.startTime < now + 60).map(plain)
        .filter((text) => LETTER.test(text) && !this.run.memory.has(text)).slice(0, BATCH_ITEMS);
      if (texts.length === 0) return;
      this.isPreparing = true;
      this.run.translate(texts).catch(() => {}).finally(() => { this.isPreparing = false; });
    }

    async display(video, text, keepsOriginal = false) {
      if (text === this.shown) return;
      this.shown = text;
      if (!LETTER.test(text)) { this.box?.remove(); this.box = null; return; }
      let translation = null;
      try { [translation] = await this.run.translate([text]); } catch { /* Shown in the original only. */ }
      if (this.shown !== text || this.run.stopped) return;
      this.box ??= document.createElement("div");
      this.box.className = "screenlingo-captions";
      this.box.replaceChildren();
      if (!keepsOriginal) this.box.append(captionLine(text, "screenlingo-original"));
      if (translation) this.box.append(captionLine(translation, ""));
      const host = video.parentElement;
      if (getComputedStyle(host).position === "static") host.style.position = "relative";
      if (this.box.parentElement !== host) host.append(this.box);
    }

    stop() {
      clearInterval(this.timer);
      this.box?.remove();
      for (const track of this.tracks.keys()) track.mode = "showing";
    }
  }

  const plain = (cue) => cue.text.replace(/<[^>]+>/g, "").trim();

  function captionLine(text, className) {
    const line = document.createElement("div");
    line.className = className;
    const span = document.createElement("span");
    span.textContent = text;
    line.append(span);
    return line;
  }

  // --- Reading a page as a chapter --------------------------------------------------------------

  const NEXT = /^(next( chapter| page)?|successivo|avanti|prossimo( capitolo)?|次(の話|へ|の章)?|下一(章|页|頁)|다음(화| 화)?|siguiente|suivant|weiter|nächstes kapitel)(?![a-z])/iu;

  function article() {
    const scores = new Map();
    for (const paragraph of document.querySelectorAll("p, br")) {
      const holder = paragraph.parentElement;
      if (!holder || holder.closest("nav, footer, aside, header")) continue;
      const length = paragraph.tagName === "BR" ? 20 : paragraph.textContent.trim().length;
      scores.set(holder, (scores.get(holder) ?? 0) + length);
    }
    const [best, score] = [...scores].sort((a, b) => b[1] - a[1])[0] ?? [document.body, 0];
    const paragraphs = score < 200 ? [] : best.innerText.split(/\n+/).map((line) => line.trim()).filter(Boolean);
    const links = [...document.querySelectorAll("a[href]")];
    const next = document.querySelector("link[rel~=next], a[rel~=next]") ??
      links.find((link) => NEXT.test(link.textContent.trim().replace(/^[\s»›→]+/, "")));
    return {
      title: (document.querySelector("h1")?.innerText ?? document.title).trim(),
      language: document.documentElement.lang, paragraphs, next: next?.href ?? null,
    };
  }

  globalThis.ScreenLingo = {
    /** @param settings {mode: "both" | "only", target, images, captions} */
    start(newBridge, settings) {
      run?.stop();
      bridge = newBridge;
      options = { ...options, ...settings };
      run = new Run();
      run.start();
    },
    stop() { run?.stop(); run = null; },
    setMode(mode) { options.mode = mode; run?.refresh(); },
    retry() { run?.retry(); },
    get isRunning() { return run !== null; },
    get counts() { return run ? { ...run.counts } : null; },
    selection: () => getSelection()?.toString().trim() ?? "",
    article,
  };
})();
