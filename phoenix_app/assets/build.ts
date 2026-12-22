// Bundles the TypeScript (PixiJS) client and copies static files into priv/static.
// The prediction Wasm (priv/static/wasm/predictor*) is built separately by ../../build_predictor.sh.
// Usage: bun run build.ts [--minify]
import { cp, mkdir, rm } from "node:fs/promises";

const out = new URL("../priv/static/", import.meta.url).pathname;
const minify = process.argv.includes("--minify");

await mkdir(`${out}assets`, { recursive: true });
const result = await Bun.build({
  entrypoints: ["./src/main.ts"],
  outdir: `${out}assets`,
  target: "browser",
  format: "esm",
  minify,
  sourcemap: minify ? "none" : "linked",
  naming: "app.js",
});
if (!result.success) {
  for (const m of result.logs) console.error(m);
  process.exit(1);
}
await cp("./app.css", `${out}assets/app.css`);
await cp("./index.html", `${out}index.html`);
await rm(`${out}sprites`, { recursive: true, force: true });
await cp("./sprites", `${out}sprites`, { recursive: true });
console.log(`client built into ${out}`);
