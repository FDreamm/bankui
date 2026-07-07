// ============================================================
//  scripts/cef-compat.mjs
//  Post-build CSS transform that makes the Next.js static export
//  renderable inside FiveM's CEF (Chromium Embedded Framework).
//
//  FiveM's bundled CEF is older than Chrome 111, so it does NOT
//  understand `oklch()`, `oklab()`, `lab()`, `lch()` or `color-mix()`.
//  Tailwind v4 authors colours in oklch and Next's minifier (Lightning
//  CSS) rewrites them to lab(); every opacity modifier becomes
//  `color-mix(in oklab, var(..) X%, transparent)` guarded by
//  `@supports (color: color-mix(in lab, red, red))`. CEF can parse none
//  of these, so unsupported values collapse to `transparent` and the
//  whole UI rendered see-through over the game.
//
//  This script rewrites every compiled .css file in out/ so that:
//    * @supports(color-mix) guards are unwrapped (rules always apply)
//    * color-mix(in oklab, C P%, transparent) -> rgba(C, P/100)
//    * color-mix(in oklab, A P%, B)           -> blended rgb(a)
//    * lab()/lch()/oklab()/oklch()            -> #rrggbb / rgba(...)
//  After it runs there are no modern colour functions left.
//
//  Runs automatically via `next build && node scripts/cef-compat.mjs`.
// ============================================================

import { readFileSync, writeFileSync, readdirSync, statSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const OUT_DIR = join(__dirname, "..", "web", "dist");

// ---------- colour math ----------
const clamp = (x, a, b) => Math.min(b, Math.max(a, x));

function lin2srgb(c) {
  c = clamp(c, 0, 1);
  return c <= 0.0031308 ? 12.92 * c : 1.055 * Math.pow(c, 1 / 2.4) - 0.055;
}

function linToRgba(r, g, b, a) {
  return {
    r: Math.round(clamp(lin2srgb(r), 0, 1) * 255),
    g: Math.round(clamp(lin2srgb(g), 0, 1) * 255),
    b: Math.round(clamp(lin2srgb(b), 0, 1) * 255),
    a,
  };
}

// --- oklab / oklch ---
function oklabToRgba(L, oa, ob, a = 1) {
  let l_ = L + 0.3963377774 * oa + 0.2158037573 * ob;
  let m_ = L - 0.1055613458 * oa - 0.0638541728 * ob;
  let s_ = L - 0.0894841775 * oa - 1.291485548 * ob;
  l_ = l_ ** 3;
  m_ = m_ ** 3;
  s_ = s_ ** 3;
  const r = +4.0767416621 * l_ - 3.3077115913 * m_ + 0.2309699292 * s_;
  const g = -1.2684380046 * l_ + 2.6097574011 * m_ - 0.3413193965 * s_;
  const b = -0.0041960863 * l_ - 0.7034186147 * m_ + 1.707614701 * s_;
  return linToRgba(r, g, b, a);
}
function oklchToRgba(L, C, H, a = 1) {
  const hr = (H * Math.PI) / 180;
  return oklabToRgba(L, C * Math.cos(hr), C * Math.sin(hr), a);
}

// --- CIE lab / lch (D50, as emitted by Lightning CSS) ---
function labToRgba(L, A, B, alpha = 1) {
  const k = 24389 / 27;
  const e = 216 / 24389;
  const fy = (L + 16) / 116;
  const fx = fy + A / 500;
  const fz = fy - B / 200;
  const fx3 = fx ** 3;
  const fz3 = fz ** 3;
  const xr = fx3 > e ? fx3 : (116 * fx - 16) / k;
  const yr = L > k * e ? ((L + 16) / 116) ** 3 : L / k;
  const zr = fz3 > e ? fz3 : (116 * fz - 16) / k;
  // D50 reference white
  let X = xr * 0.9642956764295677;
  let Y = yr * 1.0;
  let Z = zr * 0.8251046025104602;
  // Bradford-adapt D50 -> D65
  const X65 = 0.9554734527042182 * X - 0.023098536874261423 * Y + 0.0632593086610217 * Z;
  const Y65 = -0.028369706963208136 * X + 1.0099954580058226 * Y + 0.021041398966943008 * Z;
  const Z65 = 0.012314001688319899 * X - 0.020507696433477912 * Y + 1.3303659366080753 * Z;
  // XYZ(D65) -> linear sRGB
  const r = 3.2409699419045226 * X65 - 1.537383177570094 * Y65 - 0.4986107602930034 * Z65;
  const g = -0.9692436362808796 * X65 + 1.8759675015077202 * Y65 + 0.04155505740717559 * Z65;
  const b = 0.05563007969699366 * X65 - 0.20397695888897652 * Y65 + 1.0569715142428786 * Z65;
  return linToRgba(r, g, b, alpha);
}
function lchToRgba(L, C, H, alpha = 1) {
  const hr = (H * Math.PI) / 180;
  return labToRgba(L, C * Math.cos(hr), C * Math.sin(hr), alpha);
}

function rgbaToCss({ r, g, b, a }) {
  if (a >= 0.999) {
    const h = (n) => clamp(n, 0, 255).toString(16).padStart(2, "0");
    return `#${h(r)}${h(g)}${h(b)}`;
  }
  return `rgba(${r}, ${g}, ${b}, ${+a.toFixed(4)})`;
}

// ---------- parsing modern colour functions ----------
const isPct = (tok) => typeof tok === "string" && tok.trim().endsWith("%");
const numOf = (tok) => {
  const n = parseFloat(tok);
  return Number.isNaN(n) ? 0 : n; // CSS `none` -> 0
};

function parseComponents(body) {
  // "C1 C2 C3" or "C1 C2 C3 / A" — keep raw tokens so the caller can detect %.
  let main = body;
  let alphaRaw = null;
  const slash = body.indexOf("/");
  if (slash !== -1) {
    main = body.slice(0, slash);
    alphaRaw = body.slice(slash + 1).trim();
  }
  const toks = main.trim().split(/\s+/).filter(Boolean);
  if (toks.length < 3) return null;
  let alpha = 1;
  if (alphaRaw != null) {
    alpha = numOf(alphaRaw);
    if (isPct(alphaRaw)) alpha /= 100;
  }
  return { toks, alpha };
}

// IMPORTANT: esbuild (Vite's CSS minifier) emits oklch lightness as a PERCENTAGE,
// e.g. `oklch(0.12 0.02 280)` -> `oklch(12% .02 280)`. oklab/oklch L is on a 0..1
// scale, so a "%" lightness must be divided by 100 (12% -> 0.12). Lightning CSS
// (the old Next path) emitted lab() whose L is already 0..100, so a "%" there is
// used as-is. Getting this wrong sends every dark surface to white (#ffffff).
function colorFuncToRgba(fn, body) {
  const c = parseComponents(body);
  if (!c) return null;
  const [t0, t1, t2] = c.toks;
  const alpha = c.alpha;
  switch (fn) {
    case "oklch": {
      let L = numOf(t0); if (isPct(t0)) L /= 100;        // 0..1
      let C = numOf(t1); if (isPct(t1)) C = (C / 100) * 0.4; // 100% = 0.4
      const H = numOf(t2);
      return oklchToRgba(L, C, H, alpha);
    }
    case "oklab": {
      let L = numOf(t0); if (isPct(t0)) L /= 100;
      let A = numOf(t1); if (isPct(t1)) A = (A / 100) * 0.4;
      let B = numOf(t2); if (isPct(t2)) B = (B / 100) * 0.4;
      return oklabToRgba(L, A, B, alpha);
    }
    case "lch": {
      const L = numOf(t0);                                 // 0..100 (% used as-is)
      let C = numOf(t1); if (isPct(t1)) C = (C / 100) * 150; // 100% = 150
      const H = numOf(t2);
      return lchToRgba(L, C, H, alpha);
    }
    case "lab": {
      const L = numOf(t0);                                 // 0..100 (% used as-is)
      let A = numOf(t1); if (isPct(t1)) A = (A / 100) * 125; // 100% = 125
      let B = numOf(t2); if (isPct(t2)) B = (B / 100) * 125;
      return labToRgba(L, A, B, alpha);
    }
    default:
      return null;
  }
}

function parseHex(h) {
  h = h.slice(1);
  if (h.length === 3) h = h.split("").map((c) => c + c).join("");
  const r = parseInt(h.slice(0, 2), 16);
  const g = parseInt(h.slice(2, 4), 16);
  const b = parseInt(h.slice(4, 6), 16);
  const a = h.length === 8 ? parseInt(h.slice(6, 8), 16) / 255 : 1;
  return { r, g, b, a };
}
function parseRgb(s) {
  const nums = s
    .replace(/rgba?\(/, "")
    .replace(")", "")
    .split(/[,\s/]+/)
    .filter(Boolean)
    .map(parseFloat);
  if (nums.length < 3) return null;
  return { r: nums[0], g: nums[1], b: nums[2], a: nums[3] == null ? 1 : nums[3] };
}

// ---------- balanced-paren helpers ----------
function replaceFunc(css, name, fn) {
  let out = "";
  let i = 0;
  const needle = name + "(";
  while (i < css.length) {
    const idx = css.indexOf(needle, i);
    if (idx === -1) {
      out += css.slice(i);
      break;
    }
    out += css.slice(i, idx);
    let depth = 0;
    let j = idx + needle.length - 1;
    for (; j < css.length; j++) {
      const ch = css[j];
      if (ch === "(") depth++;
      else if (ch === ")") {
        depth--;
        if (depth === 0) break;
      }
    }
    const inner = css.slice(idx + needle.length, j);
    out += fn(inner);
    i = j + 1;
  }
  return out;
}

function splitTop(s) {
  const parts = [];
  let depth = 0;
  let cur = "";
  for (const ch of s) {
    if (ch === "(") depth++;
    if (ch === ")") depth--;
    if (ch === "," && depth === 0) {
      parts.push(cur.trim());
      cur = "";
    } else cur += ch;
  }
  if (cur.trim()) parts.push(cur.trim());
  return parts;
}

// ---------- var resolution ----------
function buildVarMap(css) {
  const raw = {};
  const re = /(--[\w-]+)\s*:\s*([^;{}]+);/g;
  let m;
  while ((m = re.exec(css)) !== null) raw[m[1]] = m[2].trim();
  return raw;
}

const colorCache = new Map();
function resolveColor(token, raw, seen = new Set()) {
  token = (token || "").trim();
  if (!token) return null;
  if (token === "transparent") return { r: 0, g: 0, b: 0, a: 0 };
  // currentColor can't be resolved statically; only matters inside color-mix
  // (e.g. placeholder text). Map it to a neutral grey so it stays visible.
  if (token.toLowerCase() === "currentcolor") return { r: 148, g: 148, b: 160, a: 1 };
  const cacheKey = token;
  if (colorCache.has(cacheKey)) return colorCache.get(cacheKey);

  let result = null;
  if (token.startsWith("var(")) {
    const name = token.slice(4, -1).split(",")[0].trim();
    if (!seen.has(name) && raw[name] != null) {
      seen.add(name);
      result = resolveColor(raw[name], raw, seen);
    }
  } else {
    const fm = token.match(/^(oklch|oklab|lch|lab)\(([\s\S]*)\)$/);
    if (fm) result = colorFuncToRgba(fm[1], fm[2]);
    else if (token.startsWith("#")) result = parseHex(token);
    else if (token.startsWith("rgb")) result = parseRgb(token);
  }
  colorCache.set(cacheKey, result);
  return result;
}

// ---------- color-mix flattening ----------
function flattenColorMix(inner, raw) {
  const args = splitTop(inner);
  if (args.length < 2) return null;
  const colorArgs = args.slice(1); // drop "in oklab"/"in srgb"

  const parsed = colorArgs.map((a) => {
    const mPct = a.match(/\s(\d+(?:\.\d+)?)%\s*$/);
    let pct = null;
    let colorStr = a;
    if (mPct) {
      pct = parseFloat(mPct[1]);
      colorStr = a.slice(0, mPct.index).trim();
    }
    return { color: resolveColor(colorStr, raw), pct };
  });
  if (parsed.length < 2 || parsed.some((p) => p.color == null)) return null;

  let p0 = parsed[0].pct;
  let p1 = parsed[1].pct;
  if (p0 == null && p1 == null) {
    p0 = 50;
    p1 = 50;
  } else if (p0 == null) p0 = 100 - p1;
  else if (p1 == null) p1 = 100 - p0;
  const sum = p0 + p1 || 100;
  const w0 = p0 / sum;
  const w1 = p1 / sum;

  const A = parsed[0].color;
  const B = parsed[1].color;
  const a = A.a * w0 + B.a * w1;
  const mix = (ca, cb) => Math.round(clamp(ca * w0 + cb * w1, 0, 255));

  let r, g, b;
  if (B.a === 0) {
    r = A.r; g = A.g; b = A.b;
  } else if (A.a === 0) {
    r = B.r; g = B.g; b = B.b;
  } else {
    r = mix(A.r, B.r); g = mix(A.g, B.g); b = mix(A.b, B.b);
  }
  return rgbaToCss({ r, g, b, a });
}

// ---------- unwrap @supports(color-mix) guards ----------
// Tailwind guards opacity utilities with `@supports (color: color-mix(...)) { }`.
// CEF reports false, dropping the rules. We hoist the body so the (now
// CEF-valid, flattened) rules apply unconditionally — this preserves opacity.
function unwrapColorMixSupports(css) {
  let out = "";
  let i = 0;
  while (i < css.length) {
    const idx = css.indexOf("@supports", i);
    if (idx === -1) {
      out += css.slice(i);
      break;
    }
    // find the condition up to the opening brace of the block
    const braceOpen = css.indexOf("{", idx);
    if (braceOpen === -1) {
      out += css.slice(i);
      break;
    }
    const condition = css.slice(idx + 9, braceOpen);
    if (!condition.includes("color-mix")) {
      // not ours — copy through the "@supports" token and continue scanning
      out += css.slice(i, idx + 9);
      i = idx + 9;
      continue;
    }
    // find matching close brace for this @supports block
    let depth = 0;
    let j = braceOpen;
    for (; j < css.length; j++) {
      const ch = css[j];
      if (ch === "{") depth++;
      else if (ch === "}") {
        depth--;
        if (depth === 0) break;
      }
    }
    const body = css.slice(braceOpen + 1, j);
    out += css.slice(i, idx); // text before @supports
    out += body; // hoisted body, wrapper removed
    i = j + 1;
  }
  return out;
}

// ---------- per-file transform ----------
function transform(css) {
  const raw = buildVarMap(css);

  // 1) hoist @supports(color-mix) bodies so the opacity rules apply
  css = unwrapColorMixSupports(css);

  // 2) color-mix(...) -> rgba(...)
  css = replaceFunc(css, "color-mix", (inner) => {
    const res = flattenColorMix(inner, raw);
    return res != null ? res : `color-mix(${inner})`;
  });

  // 3) remaining modern colour fns -> hex/rgba. Order matters: oklch/oklab
  //    before lch/lab because "oklab(" contains "lab(" as a substring.
  for (const fn of ["oklch", "oklab", "lch", "lab"]) {
    css = replaceFunc(css, fn, (inner) => {
      const res = colorFuncToRgba(fn, inner);
      return res != null ? rgbaToCss(res) : `${fn}(${inner})`;
    });
  }

  return css;
}

// ---------- walk out/ for .css files ----------
function walk(dir, acc) {
  for (const entry of readdirSync(dir)) {
    const full = join(dir, entry);
    if (statSync(full).isDirectory()) walk(full, acc);
    else if (entry.endsWith(".css")) acc.push(full);
  }
  return acc;
}

const files = walk(OUT_DIR, []);
let changed = 0;
const MODERN = /(oklch|oklab|lch|lab|color-mix)\(/;
for (const file of files) {
  const before = readFileSync(file, "utf8");
  if (!MODERN.test(before)) continue;
  const after = transform(before);
  writeFileSync(file, after, "utf8");
  changed++;
  const left = (after.match(/(oklch|oklab|lch|lab|color-mix)\(/g) || []).length;
  console.log(`  patched ${file.replace(OUT_DIR, "web/dist")}  (modern-colour tokens left: ${left})`);
}
console.log(`cef-compat: processed ${files.length} css file(s), patched ${changed}.`);
