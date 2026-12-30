// What is around an area that is being recorded or scrolled.
import { el, query, ready } from "./common.js";

const k = devicePixelRatio;
const px = (name) => `${Number(query.get(name)) / k}px`;
document.body.append(el(`div.hole.${query.get("look")}`, { style: { left: px("x"), top: px("y"), width: px("w"), height: px("h") } }));
ready();
