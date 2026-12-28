const text = (name) => browser.i18n.getMessage(name);
for (const element of document.querySelectorAll("[data-text]")) element.textContent = text(element.dataset.text);

const status = document.getElementById("status");
const selection = document.getElementById("selection");

async function send(message) {
  const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
  return browser.tabs.sendMessage(tab.id, message);
}

async function refresh() {
  try {
    const state = await send({ command: "state" });
    document.querySelector(`input[value="${state.mode}"]`).checked = true;
    selection.hidden = !state.hasSelection;
    const pending = state.counts?.pending ?? 0;
    status.textContent = pending > 0 ? text("working") : "";
    if (state.mode !== "original") setTimeout(refresh, 800);
  } catch {
    status.textContent = text("closed");
    document.getElementById("modes").disabled = true;
  }
}

document.getElementById("modes").addEventListener("change", async (event) => {
  const answer = await send({ command: "mode", mode: event.target.value });
  if (answer.error) status.textContent = answer.error; else refresh();
});

selection.addEventListener("click", async () => {
  await send({ command: "selection" });
  window.close();
});

refresh();
