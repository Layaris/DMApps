/** Passes messages between the pages and the app, which has the engines and the keys. */
const APP = "app.screenlingo.ios";

browser.runtime.onMessage.addListener((message) => browser.runtime.sendNativeMessage(APP, message));

browser.runtime.onInstalled.addListener(() => {
  browser.contextMenus?.create({ id: "selection", title: browser.i18n.getMessage("selection"), contexts: ["selection"] });
});

browser.contextMenus?.onClicked.addListener((info, tab) => {
  if (info.menuItemId === "selection" && tab?.id) browser.tabs.sendMessage(tab.id, { command: "selection" });
});
