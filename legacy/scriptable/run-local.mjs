// =====================================================================
// Lokální spouštěč Scriptable widgetů — node run-local.mjs [soubor.js]
// =====================================================================
// Nasimuluje Scriptable API (ListWidget, Request, Font, …), spustí
// widget skript proti živému Google Health API a vyrenderuje výsledek
// do preview.html (rozměry medium widgetu, 2× zvětšeno).
//
// Použití:
//   node run-local.mjs                      # widget-readiness.js
//   node run-local.mjs widget.js            # kroky
//   open preview.html
// =====================================================================

import { readFileSync, writeFileSync, existsSync, mkdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import os from "node:os";

const HERE = dirname(fileURLToPath(import.meta.url));
const SCRIPT = process.argv[2] ?? "widget-readiness.js";
const CACHE_DIR = join(os.tmpdir(), "scriptable-local-cache");
mkdirSync(CACHE_DIR, { recursive: true });

// ------------------------------------------------------ shim: základ

class Color {
  constructor(css) { this.css = css; }
}

class Font {
  constructor(size, weight) { this.size = size; this.weight = weight; }
  static systemFont(s) { return new Font(s, 400); }
  static mediumSystemFont(s) { return new Font(s, 500); }
  static semiboldSystemFont(s) { return new Font(s, 600); }
  static boldSystemFont(s) { return new Font(s, 700); }
  static heavySystemFont(s) { return new Font(s, 800); }
}

class Point { constructor(x, y) { this.x = x; this.y = y; } }
class Size { constructor(w, h) { this.width = w; this.height = h; } }

class LinearGradient {
  constructor() { this.colors = []; this.locations = []; this.startPoint = null; this.endPoint = null; }
}

class DateFormatter {
  string(d) {
    // widgety používají jen "HH:mm"
    return this.dateFormat
      .replace("HH", String(d.getHours()).padStart(2, "0"))
      .replace("mm", String(d.getMinutes()).padStart(2, "0"));
  }
}

class Request {
  constructor(url) { this.url = url; this.method = "GET"; this.headers = {}; this.body = null; }
  async loadJSON() {
    const res = await fetch(this.url, {
      method: this.method,
      headers: this.headers,
      body: this.body ?? undefined,
    });
    return res.json();
  }
}

const FileManager = {
  local: () => ({
    documentsDirectory: () => CACHE_DIR,
    joinPath: (a, b) => join(a, b),
    fileExists: (p) => existsSync(p),
    readString: (p) => readFileSync(p, "utf8"),
    writeString: (p, s) => writeFileSync(p, s),
  }),
};

// --------------------------------------------- shim: strom widgetu

class WidgetText {
  constructor(text) {
    this.kind = "text"; this.text = text;
    this.font = Font.systemFont(12); this.textColor = new Color("#000");
    this.lineLimit = 0; this.minimumScaleFactor = 1;
  }
}

class WidgetSpacer {
  constructor(length) { this.kind = "spacer"; this.length = length ?? null; }
}

class WidgetStack {
  constructor() {
    this.kind = "stack"; this.children = [];
    this.vertical = false; this.align = "top"; this.spacing = 0;
    this.size = null; this.backgroundColor = null; this.cornerRadius = 0;
    this.url = null;
  }
  layoutVertically() { this.vertical = true; }
  layoutHorizontally() { this.vertical = false; }
  centerAlignContent() { this.align = "center"; }
  bottomAlignContent() { this.align = "bottom"; }
  addStack() { const s = new WidgetStack(); this.children.push(s); return s; }
  addText(t) { const e = new WidgetText(t); this.children.push(e); return e; }
  addSpacer(l) { const e = new WidgetSpacer(l); this.children.push(e); return e; }
}

let presented = null;

class ListWidget extends WidgetStack {
  constructor() {
    super();
    this.vertical = true;
    this.padding = { top: 16, left: 16, bottom: 16, right: 16 };
    this.backgroundGradient = null;
    this.refreshAfterDate = null;
  }
  setPadding(t, l, b, r) { this.padding = { top: t, left: l, bottom: b, right: r }; }
  async presentMedium() { presented = this; }
  async presentSmall() { presented = this; }
  async presentLarge() { presented = this; }
}

const Script = {
  setWidget(w) { presented = w; },
  complete() {},
};

const config = { runsInWidget: false, widgetFamily: "medium" };

// ------------------------------------------------------ render: HTML

const FONT_STACK = `-apple-system, 'SF Pro Text', 'Helvetica Neue', sans-serif`;

function styleOf(el, parentVertical) {
  const s = [];
  if (el.kind === "spacer") {
    if (el.length == null) s.push("flex: 1 1 0");
    else s.push(`flex: 0 0 ${el.length}px`, parentVertical ? `height: ${el.length}px` : `width: ${el.length}px`);
    return s.join("; ");
  }
  if (el.kind === "text") {
    s.push(`font-size: ${el.font.size}px`, `font-weight: ${el.font.weight}`,
      `color: ${el.textColor.css}`, "white-space: pre", "line-height: 1.2");
    return s.join("; ");
  }
  // stack
  s.push("display: flex", `flex-direction: ${el.vertical ? "column" : "row"}`);
  s.push(el.align === "center" ? "align-items: center" : el.align === "bottom" ? "align-items: flex-end" : "align-items: flex-start");
  if (el.spacing) s.push(`gap: ${el.spacing}px`);
  if (el.size) {
    if (el.size.width) s.push(`width: ${el.size.width}px`);
    if (el.size.height) s.push(`height: ${el.size.height}px`);
    s.push("flex: 0 0 auto");
  }
  if (el.backgroundColor) s.push(`background: ${el.backgroundColor.css}`);
  if (el.cornerRadius) s.push(`border-radius: ${el.cornerRadius}px`);
  return s.join("; ");
}

function esc(t) {
  return t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function renderEl(el, parentVertical) {
  const style = styleOf(el, parentVertical);
  if (el.kind === "spacer") return `<div style="${style}"></div>`;
  if (el.kind === "text") return `<span style="${style}">${esc(el.text)}</span>`;
  return `<div style="${style}">${el.children.map(c => renderEl(c, el.vertical)).join("")}</div>`;
}

function renderWidget(w) {
  const grad = w.backgroundGradient;
  const bg = grad
    ? `linear-gradient(to bottom, ${grad.colors.map((c, i) => `${c.css} ${Math.round((grad.locations[i] ?? i) * 100)}%`).join(", ")})`
    : "#000";
  const p = w.padding;
  const body = w.children.map(c => renderEl(c, true)).join("");
  return `<!doctype html>
<meta charset="utf-8">
<title>${SCRIPT} — local preview</title>
<body style="margin:0; padding:40px; background:#1c1c1e; display:flex; justify-content:center; font-family:${FONT_STACK};">
<div style="zoom:2; width:329px; height:155px; box-sizing:border-box; border-radius:22px; overflow:hidden;
  padding:${p.top}px ${p.right}px ${p.bottom}px ${p.left}px;
  background:${bg}; display:flex; flex-direction:column; align-items:stretch;">
${body}
</div>
</body>`;
}

// ---------------------------------------------------------------- run

const src = readFileSync(join(HERE, SCRIPT), "utf8");
const shims = {
  Request, FileManager, ListWidget, LinearGradient, Color, Point, Size,
  Font, DateFormatter, Script, config,
};
const run = new Function(...Object.keys(shims), `return (async () => {\n${src}\n})();`);
await run(...Object.values(shims));

if (!presented) { console.error("skript žádný widget nevytvořil"); process.exit(1); }
const out = join(HERE, "preview.html");
writeFileSync(out, renderWidget(presented));
console.log("OK →", out);
