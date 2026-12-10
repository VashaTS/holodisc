#!/usr/bin/env node
/**
 * HoloDisc CLI — `npx tsx src/cli/holodisc.ts <spectrum|calibrate|encode>`.
 */
import { closeSync, openSync, readdirSync, readFileSync, readSync, statSync, writeSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { analyzeBytePattern, parseHexBytes } from "../bd/channel";
import { projectRasterField } from "../bd/imageField";
import { readHolodiscProject } from "../bd/holodiscProject";
import { fullDiscClusters, mediaQuality, parseMediaId, type MediaId } from "../bd/media";
import { compareBdVsDvdTir, spectrumToCieXyzSrgb, transitionsToUm } from "../bd/optics";
import { modelMesh, parseObjMesh, projectMultiviewField, type ModelId } from "../bd/multiview";
import { decodeRaster } from "../bd/raster";
import {
  autoFitClusters,
  buildBurnCommands,
  generateIsoClustersAsync,
  parseIso,
  planIso,
  type IsoBuildOptions,
  type IsoPlan,
  type MediaFileInput,
  type MediaPosition,
} from "../bd/isoWriter";
import { CHANNEL_BIT_LENGTH_NM, PAYLOAD_BYTES_PER_CLUSTER } from "../bd/params";

type Flags = Record<string, string | boolean | string[]>;
const REPEATABLE = new Set(["media"]);
const DISC_WORDS = new Set(["bd", "bd-r", "bdr", "bluray", "blu-ray", "dvd", "dvd+r", "dvd-r", "dvdr", "cd", "cd-r", "cdr"]);

function parseArgs(argv: string[]): { command: string; flags: Flags } {
  const [command = "help", ...rest] = argv;
  const flags: Flags = {};
  for (let i = 0; i < rest.length; i++) {
    const token = rest[i];
    if (!token.startsWith("--")) throw new Error(`unexpected argument: ${token}`);
    const key = token.slice(2);
    const next = rest[i + 1];
    if (next === undefined || next.startsWith("--")) {
      if (REPEATABLE.has(key)) throw new Error(`--${key} needs a path`);
      flags[key] = true;
    } else if (key === "media" && DISC_WORDS.has(next.toLowerCase()) && !next.includes("/") && !next.includes("\\")) {
      flags.optical = next.toLowerCase();
      i++;
    } else if (REPEATABLE.has(key)) {
      flags[key] = [...((flags[key] as string[] | undefined) ?? []), next];
      i++;
    } else {
      flags[key] = next;
      i++;
    }
  }
  return { command, flags };
}

function str(flags: Flags, key: string, fallback: string): string {
  const v = flags[key];
  return typeof v === "string" ? v : fallback;
}

function int(flags: Flags, key: string, fallback: number): number {
  const v = flags[key];
  if (typeof v !== "string") return fallback;
  const n = Number(v);
  if (!Number.isInteger(n) || n <= 0) throw new Error(`--${key} must be a positive integer`);
  return n;
}

const pct = (v: number) => `${(v * 100).toFixed(2)}%`;
const hex = (n: number, w = 2) => `0x${n.toString(16).toUpperCase().padStart(w, "0")}`;

function bar(value: number, max: number, width = 32): string {
  const n = max > 0 ? Math.round((value / max) * width) : 0;
  return "█".repeat(n) + "·".repeat(width - n);
}

function spectrum(flags: Flags): void {
  const bytes = typeof flags.hex === "string" ? parseHexBytes(flags.hex) : parseHexBytes(str(flags, "byte", "0xAA"));
  const { waveform, dcBits, rmtrSubstitutions } = analyzeBytePattern(bytes, { frames: 2 });
  const label = bytes.map((b) => hex(b)).join(" ");
  console.log(`HoloDisc 1-7PP spectrum — Q carrier ${label}`);
  console.log(`  ${waveform.channelBits.length} channel bits · 2 recording frames · ${dcBits.length} DC-control bits · ${rmtrSubstitutions} RMTR substitutions`);
  console.log("  Run-length histogram:");
  const max = Math.max(...waveform.histogram.counts.slice(2, 9));
  for (let t = 2; t <= 8; t++) {
    const c = waveform.histogram.counts[t];
    console.log(`    ${t}T  ${bar(c, max)} ${String(c).padStart(5)}  ${pct(waveform.histogram.total ? c / waveform.histogram.total : 0)}`);
  }
  console.log(`  RLL(1,7): ${waveform.rllOk ? "OK" : "VIOLATION"} (runs ${waveform.minRun}T–${waveform.maxRun}T)`);
  console.log(`  Transition density: ${pct(waveform.transitionDensity)}  ·  dominant ${waveform.dominantRun}T  ·  period ${waveform.dominantPeriodUm.toFixed(3)} µm`);
  const lenUm = (waveform.channelBits.length * CHANNEL_BIT_LENGTH_NM) / 1000;
  const color = spectrumToCieXyzSrgb(transitionsToUm(waveform.transitions), lenUm);
  const cmp = compareBdVsDvdTir(waveform.transitions, waveform.channelBits.length);
  console.log(`  First-order colour @Δu=0.6: ${color.hex} (linear RGB ${color.linearRgb.map((c) => c.toFixed(3)).join(", ")})  peak ${color.peakWavelengthNm.toFixed(0)} nm`);
  console.log(`  Pattern energy: escaping ${pct(color.escapingFraction)} · TIR waveguide ${pct(color.tirFraction)} · evanescent ${pct(color.evanescentFraction)}`);
  console.log(`  Track glare: BD-R escaping ${pct(cmp.bd.escapingFraction)} vs DVD ${pct(cmp.dvd.escapingFraction)}  (×${cmp.glareRatio.toFixed(1)})`);
  console.log(`  BD TIR fraction ${pct(cmp.bd.tirFraction)} vs DVD ${pct(cmp.dvd.tirFraction)}; BD escapes only beyond ${cmp.bd.firstEscapeIncidenceDeg}° incidence`);
  if (cmp.pattern) console.log(`  Same carrier on DVD: escaping ${pct(cmp.pattern.dvd.escapingFraction)} (${cmp.pattern.dvd.hex})`);
}

async function writeIso(options: IsoBuildOptions, out: string): Promise<{ bytes: number; ms: number }> {
  const t0 = performance.now();
  const fd = openSync(out, "w");
  let bytes = 0;
  try {
    for await (const chunk of generateIsoClustersAsync(options)) {
      writeSync(fd, chunk.bytes);
      bytes += chunk.bytes.length;
    }
  } finally {
    closeSync(fd);
  }
  return { bytes, ms: performance.now() - t0 };
}

/** Re-read only the metadata clusters (PVD/SVD, path tables, directories). */
function verifyIso(out: string, metadataClusters = 1): void {
  const head = new Uint8Array(metadataClusters * PAYLOAD_BYTES_PER_CLUSTER);
  const fd = openSync(out, "r");
  try {
    readSync(fd, head, 0, head.length, 0);
  } finally {
    closeSync(fd);
  }
  const iso = parseIso(head);
  const list = iso.jolietFiles
    ? `${iso.jolietFiles.length} Joliet file(s): ${iso.jolietFiles.slice(0, 8).map((f) => `${f.path}@LBA${f.lba}`).join(", ")}${iso.jolietFiles.length > 8 ? ", …" : ""}`
    : `${iso.files.length} file(s): ${iso.files.map((f) => `${f.name}@LBA${f.lba}`).join(", ")}`;
  console.log(`  ISO-9660${iso.jolietFiles ? " + Joliet" : ""} verified: volume "${iso.jolietVolumeId ?? iso.volumeId}", ${iso.volumeSpaceSize} sectors × ${iso.logicalBlockSize} B, ${list}`);
}

/* ------------------------------------------------------------- media --- */

const SLICE_BYTES = 64 * 1024;

/** Expand `--media` paths: files mount at the root, folders keep their name. */
function collectMedia(paths: string[]): MediaFileInput[] {
  const found: { disc: string; abs: string; size: number; mtime: Date }[] = [];
  const walk = (abs: string, disc: string) => {
    const st = statSync(abs);
    if (st.isDirectory()) {
      for (const name of readdirSync(abs).sort()) {
        if (name === ".DS_Store" || name === "Thumbs.db" || name === "desktop.ini") continue;
        walk(join(abs, name), `${disc}/${name}`);
      }
    } else if (st.isFile()) {
      found.push({ disc, abs, size: st.size, mtime: st.mtime });
    }
  };
  for (const p of paths) {
    const abs = resolve(p);
    walk(abs, basename(abs));
  }
  // One cached descriptor: reads arrive sequentially, file by file.
  let open: { abs: string; fd: number } | null = null;
  const fdFor = (abs: string) => {
    if (open?.abs === abs) return open.fd;
    if (open) closeSync(open.fd);
    open = { abs, fd: openSync(abs, "r") };
    return open.fd;
  };
  process.once("exit", () => open && closeSync(open.fd));
  return found.map((f) => ({
    path: f.disc,
    sizeBytes: f.size,
    mtime: f.mtime,
    readSlice(offset: number, length: number) {
      const buf = new Uint8Array(length);
      const fd = fdFor(f.abs);
      for (let done = 0; done < length; ) {
        const n = readSync(fd, buf, done, Math.min(SLICE_BYTES, length - done), offset + done);
        if (n <= 0) throw new Error(`${f.abs} shrank while reading (offset ${offset + done})`);
        done += n;
      }
      return buf;
    },
  }));
}

const mib = (n: number) => `${(n / 1048576).toFixed(2)} MiB`;

function printBands(plan: IsoPlan): void {
  const m = plan.mediaRegion;
  const h = plan.hologramRegion;
  if (m) {
    console.log(
      `  Media band (${plan.mediaPosition}): r ${m.rStartMm.toFixed(4)}–${m.rEndMm.toFixed(4)} mm · ${plan.mediaFiles.length} file(s) · ${plan.mediaBytes.toLocaleString()} B (${mib(plan.mediaBytes)}) · clusters ${m.firstCluster}–${m.firstCluster + m.clusterCount - 1} · PSN ${hex(m.psnStart, 8)}–${hex(m.psnEnd, 8)}`,
    );
  }
  console.log(`  Metadata: ${plan.metadataClusters} cluster(s) · PVD 16${m ? " · Joliet SVD 17 · terminator 18" : " · terminator 17"}`);
  console.log(
    `  Hologram band: r ${h.rStartMm.toFixed(4)}–${h.rEndMm.toFixed(4)} mm · clusters ${h.firstCluster}–${h.firstCluster + h.clusterCount - 1} · PSN ${hex(h.psnStart, 8)}–${hex(h.psnEnd, 8)}`,
  );
}

function opticalOf(flags: Flags): MediaId {
  return parseMediaId(typeof flags.optical === "string" ? flags.optical : "bd");
}

function defaultDrive(): string {
  return process.platform === "win32" ? "auto" : "/dev/sr0";
}

function printMedia(id: MediaId): void {
  const quality = mediaQuality(id);
  const profile = quality.profile;
  console.log(`  Medium: ${profile.label} — ${profile.standard}`);
  console.log(
    `  Pitch ${profile.trackPitchUm} µm · channel bit ${profile.channelBitNm.toFixed(2)} nm · ${profile.modulation}`,
  );
  console.log(
    `  Laser ${profile.laserNm} nm NA ${profile.numericalAperture} · cover ${profile.coverThicknessMm} mm · n ${profile.refractiveIndex}`,
  );
  console.log(
    `  Minimum mark ${quality.minMarkUm.toFixed(3)} µm · grating period ${quality.minPeriodUm.toFixed(3)}–${quality.maxPeriodUm.toFixed(3)} µm · ${quality.tracksPerMm.toFixed(0)} tracks/mm`,
  );
  console.log(
    `  Track glare (light that escapes) ${pct(quality.glareEscapingFraction)} · hues in a 25°–55° cone: ${quality.visibleRuns}`,
  );
  console.log(`  ${profile.channelControl}`);
  if (quality.warning) console.log(`  WARNING: ${quality.warning}`);
}

function printBurn(out: string, drive: string, optical: MediaId): void {
  const burn = buildBurnCommands(out, drive, { platform: process.platform, optical });
  const where =
    process.platform === "win32"
      ? "Burn with HoloDisc for Windows (IMAPI2)"
      : "Burn (HoloDisc for macOS via native IOKit SCSI, or Linux xorriso / cdrskin)";
  console.log(`  ${where}:`);
  console.log(`    ${burn.findDrive}`);
  console.log(`    ${burn.xorriso}`);
  if (process.platform !== "win32") console.log(`    ${burn.cdrskin}`);
  for (const w of burn.warnings) console.log(`    ! ${w}`);
}

async function calibrate(flags: Flags): Promise<void> {
  const optical = opticalOf(flags);
  const clusters = flags["full-disc"] ? fullDiscClusters(optical) : int(flags, "clusters", 64);
  const out = resolve(str(flags, "out", "holodisc-calibration.iso"));
  printMedia(optical);
  const plan = planIso({ mode: "calibration", clusters, optical });
  const { bytes, ms } = await writeIso({ mode: "calibration", clusters, optical }, out);
  console.log(`HoloDisc calibration disc → ${out}`);
  console.log(`  ${clusters} clusters · ${plan.totalSectors} sectors · ${(bytes / 1048576).toFixed(2)} MiB in ${ms.toFixed(0)} ms`);
  console.log(`  PSN ${hex(plan.psnStart, 8)}–${hex(plan.psnEnd, 8)} · r ${plan.coveredRadiusMm[0].toFixed(4)}–${plan.coveredRadiusMm[1].toFixed(4)} mm`);
  console.log("  Ring   Pattern          Clusters   PSN start    PSN end      r start    r end");
  for (const b of plan.bands) {
    console.log(
      `  ${String(plan.bands.indexOf(b) + 1).padEnd(6)} ${b.pattern.label.padEnd(16)} ${String(b.clusterCount).padStart(8)}   ${hex(b.psnStart, 8)}   ${hex(b.psnEnd, 8)}   ${b.rStartMm.toFixed(4)}    ${b.rEndMm.toFixed(4)}`,
    );
  }
  verifyIso(out);
  printBurn(out, str(flags, "drive", defaultDrive()), optical);
}

async function encode(flags: Flags): Promise<void> {
  const optical = opticalOf(flags);
  const profile = mediaQuality(optical).profile;
  const views = int(flags, "views", 16);
  const media = collectMedia(Array.isArray(flags.media) ? flags.media : []);
  const mediaPosition = str(flags, "media-position", "inner") as MediaPosition;
  if (mediaPosition !== "inner" && mediaPosition !== "outer") throw new Error("--media-position must be inner|outer");
  if (flags["full-disc"] && typeof flags.clusters === "string") throw new Error("use either --clusters or --full-disc");
  const clusters = flags["full-disc"]
    ? fullDiscClusters(optical)
    : typeof flags.clusters === "string"
      ? int(flags, "clusters", 64)
      : media.length
        ? autoFitClusters(media, optical)
        : 64;
  const volumeId = typeof flags.volume === "string" ? flags.volume : undefined;
  const createdAt = new Date();
  const out = resolve(str(flags, "out", "holodisc.iso"));
  printMedia(optical);
  const rMin = Number(str(flags, "rmin", String(profile.innerRadiusMm)));
  const rMax = Number(str(flags, "rmax", String(profile.outerRadiusMm)));
  const elevation = Number(str(flags, "elevation", "35"));
  let meshName = str(flags, "model", "star");
  let triangles = 0;
  let field;
  if (typeof flags.project === "string") {
    const project = readHolodiscProject(resolve(flags.project));
    for (const gap of project.gaps) console.log(`  Project gap: ${gap}`);
    if (project.raster) {
      const depth = typeof flags.depth === "string" ? decodeRaster(readFileSync(flags.depth)).luminance : undefined;
      field = projectRasterField(project.raster.luminance, project.raster.width, project.raster.height, {
        views: project.views,
        media: optical,
        depth,
        rMinMm: rMin,
        rMaxMm: rMax,
        lightElevationDeg: project.lightElevationDeg,
      });
      meshName = project.title;
    } else if (project.mesh) {
      field = projectMultiviewField(project.mesh, { views: project.views, media: optical, rMinMm: rMin, rMaxMm: rMax, lightElevationDeg: project.lightElevationDeg });
      meshName = project.mesh.name;
      triangles = project.mesh.indices.length / 3;
    } else throw new Error("project has no bitmap or mesh to encode");
  } else if (typeof flags.image === "string") {
    const raster = decodeRaster(readFileSync(flags.image));
    const depth = typeof flags.depth === "string" ? decodeRaster(readFileSync(flags.depth)).luminance : undefined;
    if (depth && depth.length !== raster.luminance.length) throw new Error("--depth must match the image size");
    field = projectRasterField(raster.luminance, raster.width, raster.height, {
      views,
      media: optical,
      depth,
      rMinMm: rMin,
      rMaxMm: rMax,
      lightElevationDeg: elevation,
    });
    meshName = basename(flags.image);
  } else {
    const mesh = typeof flags.obj === "string" ? parseObjMesh(readFileSync(flags.obj, "utf8"), basename(flags.obj)) : modelMesh(str(flags, "model", "star") as ModelId);
    if (!["star", "crystal", "torus"].includes(str(flags, "model", "star")) && typeof flags.obj !== "string") throw new Error("--model must be star|crystal|torus");
    field = projectMultiviewField(mesh, { views, media: optical, rMinMm: rMin, rMaxMm: rMax, lightElevationDeg: elevation });
    meshName = mesh.name;
    triangles = mesh.indices.length / 3;
  }
  const iso: IsoBuildOptions = { mode: "hologram", clusters, field, media, mediaPosition, volumeId, createdAt, optical };
  const plan = planIso(iso);
  const { bytes, ms } = await writeIso(iso, out);
  const deg = (v: number | null) => (v === null ? "trapped (TIR)" : `${v.toFixed(2)}°`);
  console.log(`HoloDisc hologram → ${out}`);
  console.log(`  Source "${meshName}" · ${triangles} triangles · ${field.views} views · field ${field.radialBins}×${field.angularBins} (r×θ) over ${field.rMinMm}–${field.rMaxMm} mm`);
  console.log(`  Carrier ${field.cell.carrier.label} (Λt ${field.cell.carrier.periodUm.toFixed(3)} µm) · dark field ${field.cell.filler.label}`);
  console.log(`  +1 lobe ${deg(field.lobes.plusOneDeg)} · −1 lobe ${deg(field.lobes.minusOneDeg)} · twin separation ${field.lobes.twinSeparationDeg === null ? "n/a" : field.lobes.twinSeparationDeg.toFixed(2) + "°"} · conjugate across hub (+180°)`);
  console.log(`  Optical angular spread (400–700 nm, +1): ${field.lobes.plusOneDispersionDeg.toFixed(2)}° · glint wedge ${field.glintWedgeDeg.toFixed(2)}° vs view slot ${field.viewSlotDeg.toFixed(2)}° (crosstalk ×${field.crosstalk.toFixed(2)})${field.blurWarning ? " ⚠ angular blur" : ""}`);
  console.log(`  TIR black dark-field ratio ${pct(field.darkFieldRatio)} · carrier escaping ${pct(field.cell.carrier.escapingFraction)} vs dark ${pct(field.cell.filler.escapingFraction)}`);
  console.log(`  ${clusters} clusters · ${(bytes / 1048576).toFixed(2)} MiB in ${ms.toFixed(0)} ms · PSN ${hex(plan.psnStart, 8)}–${hex(plan.psnEnd, 8)} · r ${plan.coveredRadiusMm[0].toFixed(4)}–${plan.coveredRadiusMm[1].toFixed(4)} mm`);
  console.log(`  Cluster = ${PAYLOAD_BYTES_PER_CLUSTER} B payload; design radius compressed onto the ${media.length ? "hologram" : "covered"} band`);
  printBands(plan);
  verifyIso(out, plan.metadataClusters);
  printBurn(out, str(flags, "drive", defaultDrive()), optical);
}

const HELP = `HoloDisc — diffraction holograms for BD-R, DVD±R and CD-R

Usage:
  holodisc spectrum  [--byte 0xAA | --hex 0B72]
  holodisc media     [--media bd|dvd|cd]
  holodisc calibrate [--media bd|dvd|cd] [--clusters N] [--out path.iso] [--drive PATH]
  holodisc encode    [--media bd|dvd|cd]
                     [--model star|crystal|torus | --obj file.obj | --image file.png | --project dir.holodisc]
                     [--depth depth.png] [--views N]
                     [--clusters N | --full-disc] [--rmin MM] [--rmax MM] [--elevation 35]
                     [--media <file|folder>]… [--media-position inner|outer] [--volume NAME]
                     [--out path.iso] [--drive PATH]

  --media bd, --media dvd or --media cd selects the blank. DVD and CD holograms
  are lower quality than BD-R (coarser grooves, longer minimum marks).
  --media with a path is repeatable and mounts that file or folder.
  A file named exactly bd, dvd or cd must be passed as ./bd so it is not read
  as a disc type. --image accepts PNG, binary PGM or HDB1. --depth is a matching
  greyscale map used for parallax (Windows stand-in for Core ML depth).
  --project reads a macOS .holodisc folder (project.json plus HDB1/HDM1 assets).
  --full-disc fills one layer of the selected medium. On Windows --drive defaults
  to auto (first IMAPI2 recorder) and the burn line calls HoloDiscBurn.exe.
`;

async function main(): Promise<void> {
  const { command, flags } = parseArgs(process.argv.slice(2));
  if (command === "spectrum") spectrum(flags);
  else if (command === "media") {
    const ids: MediaId[] = typeof flags.optical === "string" ? [opticalOf(flags)] : ["bd", "dvd", "cd"];
    for (const id of ids) printMedia(id);
  } else if (command === "calibrate") await calibrate(flags);
  else if (command === "encode") await encode(flags);
  else {
    console.log(HELP);
    if (command !== "help" && command !== "--help") process.exitCode = 1;
  }
}

main().catch((error: unknown) => {
  console.error(`holodisc: ${(error as Error).message}`);
  process.exitCode = 1;
});
