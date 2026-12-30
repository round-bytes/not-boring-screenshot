// The welcome guide.
import { el, invoke, ready, t } from "./common.js";
import { icon } from "./icons.js";

const here = await invoke("about_here");
const settings = await invoke("settings");
const change = (values) => invoke("change_settings", { values });

const takePrintScreen = async () => {
  // Print Screen may belong to the system or another app: then it stays there.
  for (const [action, keys] of [["captureArea", "PrintScreen"], ["captureFullscreen", "Shift+PrintScreen"], ["captureWindow", "Alt+PrintScreen"]]) {
    await invoke("change_shortcut", { action, keys }).catch(() => {});
  }
  await invoke("start_at_login", { on: true });
};
const no = [t("onboarding.default.no")];
const PAGES = [
  { title: t("onboarding.windowTitle"), text: t("onboarding.welcome.message"), buttons: [[t("onboarding.welcome.start"), null, true]] },
  here.wayland
    ? { sign: "shortcuts", title: t("onboarding.login.title"), text: `${t("onboarding.login.message")} ${t("desktop.wayland")}`, buttons: [no, [t("common.yes"), () => invoke("start_at_login", { on: true }), true]] }
    : { sign: "shortcuts", title: t("onboarding.default.title"), text: t("onboarding.default.message"), buttons: [no, [t("common.yes"), takePrintScreen, true]] },
  here.icons && { sign: "fullscreen", title: t("onboarding.desktop.title"), text: t("onboarding.desktop.message"), buttons: [[t("common.no"), () => change({ hideDesktopIconsWhileCapturing: false })], [t("common.yes"), () => change({ hideDesktopIconsWhileCapturing: true }), true]] },
  { sign: "cloud", title: t("onboarding.cloud.title"), text: t("onboarding.cloud.message"), buttons: [[t("common.later")], [t("onboarding.cloud.connectDrive"), () => invoke("run_action", { action: "cloud" }), true]] },
  { sign: "advanced", title: t("onboarding.tweak.title"), text: t("onboarding.tweak.message"), buttons: [[t("onboarding.tweak.gotIt"), null, true]] },
  { title: t("onboarding.ready.title"), text: t("desktop.ready.message"), buttons: [[t("onboarding.ready.done"), async () => (await change({ hasCompletedOnboarding: true }), invoke("close_me")), true]] },
].filter(Boolean);

function show(index) {
  const page = PAGES[index];
  const next = (run) => async () => {
    await run?.();
    if (index + 1 < PAGES.length) show(index + 1);
  };
  document.body.replaceChildren(
    el("section.page", {}, page.sign ? el("div.sign", {}, icon(page.sign, 50)) : el("img", { src: "icon.png", alt: "" }), el("h1", {}, page.title), el("p", {}, page.text)),
    el("footer", {}, page.buttons.map(([text, run, isMain]) => el(`button.pill${isMain ? ".main" : ""}`, { onclick: next(run) }, text))));
  document.querySelector("footer .main").focus({ focusVisible: false });
}
show(0);
ready(true);
