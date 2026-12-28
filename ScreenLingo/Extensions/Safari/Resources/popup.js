const text = (name) => browser.i18n.getMessage(name);
for (const element of document.querySelectorAll("[data-text]")) element.textContent = text(element.dataset.text);

const status = document.getElementById("status");
const selection = document.getElementById("selection");
const site = document.getElementById("site");
const always = site.querySelector("[name=always]");
const images = site.querySelector("[name=images]");

async function send(message) {
  const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
  return browser.tabs.sendMessage(tab.id, message);
}

async function refresh() {
  try {
    const state = await send({ command: "state" });
    if (state.error) throw new Error(state.error);
    site.querySelector("legend").textContent = state.site;
    always.checked = state.always;
    images.checked = state.images;
    document.querySelector(`input[value="${state.mode}"]`).checked = true;
    selection.hidden = !state.hasSelection;
    const pending = state.counts?.pending ?? 0;
    status.textContent = pending > 0 ? text("working") : "";
    if (state.mode !== "original") setTimeout(refresh, 800);
  } catch {
    status.textContent = text("closed");
    document.getElementById("modes").disabled = true;
    site.hidden = true;
  }
}

document.getElementById("modes").addEventListener("change", async (event) => {
  const answer = await send({ command: "mode", mode: event.target.value });
  if (answer.error) status.textContent = answer.error; else refresh();
});

site.addEventListener("change", async ({ target }) => {
  // Ticked on a page still in the original, it starts with both texts.
  const mode = document.querySelector("input[name=mode]:checked")?.value;
  const wanted = mode && mode !== "original" ? mode : "both";
  const change = target === always ? { always: always.checked ? wanted : null } : { images: images.checked };
  const answer = await send({ command: "choose", change });
  if (answer.error) status.textContent = answer.error; else refresh();
});

selection.addEventListener("click", async () => {
  await send({ command: "selection" });
  window.close();
});

refresh();
