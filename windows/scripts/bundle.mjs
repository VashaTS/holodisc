import { build } from "esbuild";
import { copyFileSync, mkdirSync } from "node:fs";

mkdirSync("dist", { recursive: true });

await build({
  entryPoints: ["src/main.ts"],
  bundle: true,
  platform: "node",
  format: "cjs",
  outfile: "dist/main.js",
  external: ["electron"],
  sourcemap: true,
});

await build({
  entryPoints: ["src/preload.ts"],
  bundle: true,
  platform: "node",
  format: "cjs",
  outfile: "dist/preload.js",
  external: ["electron"],
});

await build({
  entryPoints: ["src/renderer.ts"],
  bundle: true,
  platform: "browser",
  format: "iife",
  outfile: "dist/renderer.js",
});

copyFileSync("src/index.html", "dist/index.html");
