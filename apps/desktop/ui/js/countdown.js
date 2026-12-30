// The red countdown. A click stops it: the app sees that the window is gone.
import { el, invoke, query, ready, t } from "./common.js";
import { icon } from "./icons.js";

let left = Number(query.get("seconds"));
const number = el("span.digits", {}, String(left));
document.body.append(el("button.count", { title: t("timer.cancelHint"), onclick: () => invoke("close_me") }, icon("timer", 28), number));
setInterval(() => (number.textContent = String(Math.max(1, --left))), 1000);
ready();
