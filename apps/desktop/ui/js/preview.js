// A capture large, until a click or a key.
import { el, invoke, picture, query, ready } from "./common.js";

const id = query.get("id");
const { item } = await invoke("item_state", { id });
const shown = item.ending === "mp4" ? "thumbnail" : "item";
const image = el("img", { src: picture(`${shown}/${id}`), alt: item.name });
document.body.append(image);
const close = () => invoke("close_me");
for (const event of ["click", "keydown", "blur"]) addEventListener(event, close);
await image.decode().catch(() => {});
ready(true);
