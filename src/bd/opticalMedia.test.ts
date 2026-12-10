import { deflateSync } from "node:zlib";
import { mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { modulateEfm } from "./efm";
import { modulateEfmPlus } from "./efmPlus";
import { EFM_14, EFM_PLUS_MAIN, EFM_PLUS_SUB } from "./modulationTables";
import { applyDvdScrambler, dvdScramblerKey, dvdScramblerPreset, DVD_DATA_ZONE_PSN, DVD_SCRAMBLER_SEED } from "./dvdScrambler";
import { projectRasterField } from "./imageField";
import { readHolodiscProject } from "./holodiscProject";
import { buildIsoImage, buildBurnCommands, parseIso, windowsQuote } from "./isoWriter";
import {
  CD_CHANNEL_BIT_RATE_HZ,
  CD_REFERENCE_VELOCITY_M_S,
  DVD_NOMINAL_SECTORS,
  fullDiscClusters,
  geometryFor,
  mediaQuality,
  MEDIA,
  visibleRunCount,
} from "./media";
import { mediaCarrierLibrary, solveMediaGrating } from "./mediaGrating";
import { projectMultiviewField, starMesh } from "./multiview";
import { renderDiscPreview } from "./preview";
import { decodeRaster, encodeHdb1 } from "./raster";
import { invertSectorScramblerInto } from "./channel";

function runsOf(bits: Uint8Array): number[] {
  const edges: number[] = [];
  for (let i = 0; i < bits.length; i++) if (bits[i]) edges.push(i);
  const runs: number[] = [];
  for (let i = 1; i < edges.length; i++) runs.push(edges[i] - edges[i - 1]);
  return runs;
}

describe("standards constants", () => {
  it("matches ECMA-130, ECMA-267 and the BD-R reference", () => {
    expect(CD_CHANNEL_BIT_RATE_HZ).toBe(4_321_800);
    expect(MEDIA.cd.channelBitNm).toBeCloseTo((CD_REFERENCE_VELOCITY_M_S / CD_CHANNEL_BIT_RATE_HZ) * 1e9, 6);
    expect(MEDIA.cd.channelBitNm).toBeCloseTo(277.662, 2);
    expect(MEDIA.cd.trackPitchUm).toBe(1.6);
    expect(MEDIA.cd.minRunT).toBe(3);
    expect(MEDIA.cd.maxRunT).toBe(11);
    expect(MEDIA.cd.channelBitsPerSector).toBe(98 * 588);
    expect(MEDIA.cd.innerRadiusMm).toBe(25);
    expect(MEDIA.cd.laserNm).toBe(780);
    expect(MEDIA.cd.numericalAperture).toBe(0.45);
    expect(MEDIA.cd.refractiveIndex).toBe(1.55);

    expect(MEDIA.dvd.trackPitchUm).toBe(0.74);
    expect(MEDIA.dvd.channelBitNm).toBe(133.3);
    expect(MEDIA.dvd.channelBitsPerSector).toBe(26 * 1488);
    expect(MEDIA.dvd.minRunT).toBe(3);
    expect(MEDIA.dvd.maxRunT).toBe(11);
    expect(MEDIA.dvd.syncMaxRunT).toBe(14);
    expect(MEDIA.dvd.laserNm).toBe(650);
    expect(MEDIA.dvd.numericalAperture).toBe(0.6);
    expect(MEDIA.dvd.firstDataPsn).toBe(0x030000);
    expect(DVD_NOMINAL_SECTORS).toBe(2_298_496);
    expect(MEDIA.dvd.innerRadiusMm).toBe(24);

    expect(MEDIA.bd.trackPitchUm).toBe(0.32);
    expect(MEDIA.bd.channelBitNm).toBe(74.5);
    expect(MEDIA.bd.minRunT).toBe(2);
    expect(MEDIA.bd.warning).toBeNull();
  });

  it("keeps a full disc inside the published data zone", () => {
    for (const id of ["bd", "dvd", "cd"] as const) {
      const geometry = geometryFor(id);
      const end = geometry.radiusAtArc(MEDIA[id].fullSectors * geometry.sectorLengthMm).radiusMm;
      expect(end).toBeGreaterThan(MEDIA[id].innerRadiusMm + 10);
      expect(end).toBeLessThanOrEqual(MEDIA[id].outerRadiusMm + (id === "bd" ? 0.05 : 0));
    }
    const nominalEnd = geometryFor("dvd").radiusAtArc(DVD_NOMINAL_SECTORS * geometryFor("dvd").sectorLengthMm).radiusMm;
    expect(nominalEnd).toBeGreaterThan(57.9);
    expect(nominalEnd).toBeLessThan(58.1);
    expect(MEDIA.dvd.fullSectors).toBeLessThanOrEqual(DVD_NOMINAL_SECTORS);
    expect(fullDiscClusters("dvd")).toBe(MEDIA.dvd.fullSectors / 32);
    expect(fullDiscClusters("cd") * 32).toBe(MEDIA.cd.fullSectors);
    expect(MEDIA.cd.fullSectors).toBeGreaterThan(250_000);
  });

  it("reports DVD and CD as lower quality than BD-R", () => {
    const bd = mediaQuality("bd");
    const dvd = mediaQuality("dvd");
    const cd = mediaQuality("cd");
    expect(cd.glareEscapingFraction).toBeGreaterThan(dvd.glareEscapingFraction);
    expect(dvd.glareEscapingFraction).toBeGreaterThan(bd.glareEscapingFraction);
    expect(bd.tracksPerMm).toBeGreaterThan(dvd.tracksPerMm);
    expect(dvd.tracksPerMm).toBeGreaterThan(cd.tracksPerMm);
    expect(cd.minPeriodUm).toBeGreaterThan(dvd.minPeriodUm);
    expect(dvd.minPeriodUm).toBeGreaterThan(bd.minPeriodUm);
    expect(visibleRunCount(bd.profile)).toBeGreaterThan(visibleRunCount(dvd.profile));
    expect(visibleRunCount(dvd.profile)).toBeGreaterThan(visibleRunCount(cd.profile));
    expect(cd.visibleRuns).toBe(0);
    expect(dvd.warning).toMatch(/lower quality than BD-R/);
    expect(cd.warning).toMatch(/lower quality than BD-R/);
    expect(cd.warning).toMatch(/CIRC/);
  });
});

describe("EFM and EFM+", () => {
  it("uses the ECMA-130 code for byte 0 and stays inside 3T–11T", () => {
    expect(EFM_14[0]).toBe(0b01001000100000);
    expect(EFM_14).toHaveLength(256);
    const channel = modulateEfm(Array.from({ length: 64 }, (_, i) => (i * 17) & 255)).channelBits;
    const runs = runsOf(channel);
    expect(runs.every((run) => run >= 3 && run <= 11)).toBe(true);
  });

  it("uses the ECMA-267 state-1 code for byte 0 and stays inside 3T–11T", () => {
    expect(EFM_PLUS_MAIN[0] >>> 3).toBe(0b0010000000001001);
    expect(EFM_PLUS_MAIN[0] & 7).toBe(1);
    expect(EFM_PLUS_SUB[0] >>> 3).toBe(0b0000010010000000);
    expect(EFM_PLUS_MAIN).toHaveLength(1024);
    expect(EFM_PLUS_SUB).toHaveLength(88 * 4);
    const channel = modulateEfmPlus(Array.from({ length: 80 }, (_, i) => i & 255)).channelBits;
    const runs = runsOf(channel);
    expect(runs.every((run) => run >= 3 && run <= 11)).toBe(true);
  });

  it("finds clean DVD and CD carriers and solves a cell on each", () => {
    for (const id of ["dvd", "cd"] as const) {
      const library = mediaCarrierLibrary(id);
      expect(library.length).toBeGreaterThan(8);
      expect(library.every((carrier) => carrier.purity >= (id === "cd" ? 0.65 : 0.9))).toBe(true);
      const cell = solveMediaGrating({ targetPeriodUm: MEDIA[id].preferredCarrierPeriodUm, brilliance: 1 }, id);
      expect(cell.duty).toBe(1);
      expect(cell.carrier.bytes.length).toBeGreaterThan(0);
      const dark = solveMediaGrating({ targetPeriodUm: 1, brilliance: 1, dark: true }, id);
      expect(dark.duty).toBe(0);
    }
  });
});

describe("DVD scrambler", () => {
  it("follows ECMA-267 Table 3 and is an involution", () => {
    expect(dvdScramblerKey(0)[0]).toBe(0x01);
    expect(dvdScramblerKey(1)[0]).toBe(0x00);
    expect(DVD_SCRAMBLER_SEED[0]).toBe(0x0001);
    expect(dvdScramblerPreset(DVD_DATA_ZONE_PSN)).toBe((0x030000 >>> 4) & 0xf);
    expect(dvdScramblerPreset(DVD_DATA_ZONE_PSN)).toBe(dvdScramblerPreset(DVD_DATA_ZONE_PSN + 15));
    expect(dvdScramblerPreset(DVD_DATA_ZONE_PSN + 16)).not.toBe(dvdScramblerPreset(DVD_DATA_ZONE_PSN));
    const user = Uint8Array.from({ length: 2048 }, (_, i) => i & 255);
    const once = applyDvdScrambler(user, 0);
    const twice = applyDvdScrambler(once, 0);
    expect(Array.from(twice)).toEqual(Array.from(user));
    expect(once[0]).not.toBe(user[0]);
  });
});

describe("DVD and CD images", () => {
  it("writes a readable ISO whose hologram bytes follow that medium's carrier", () => {
    for (const optical of ["dvd", "cd"] as const) {
      const field = projectMultiviewField(starMesh(), { views: 4, media: optical, radialBins: 12, angularBins: 16 });
      const image = buildIsoImage({ mode: "hologram", clusters: 2, field, optical });
      const iso = parseIso(image);
      expect(iso.volumeId).toBe("HOLODISC");
      expect(iso.volumeSpaceSize).toBe(64);
      const allowed = new Set([...field.cell.carrier.bytes, ...field.cell.filler.bytes]);
      const lba = 40;
      const sector = image.slice(lba * 2048, (lba + 1) * 2048);
      const onDisc = optical === "dvd" ? applyDvdScrambler(sector, lba) : sector;
      expect(onDisc.every((byte) => allowed.has(byte))).toBe(true);
    }
  });

  it("leaves the BD-R scrambler path in place", () => {
    const target = new Uint8Array(2048).fill(0xaa);
    const out = new Uint8Array(2048);
    invertSectorScramblerInto(target, 0x00100000, out, 0);
    expect(out.some((byte) => byte !== 0xaa)).toBe(true);
  });
});

describe("preview and projects", () => {
  it("shows more glare and less colour on CD than on BD-R", () => {
    const width = 32;
    const height = 16;
    const luminance = new Uint8Array(width * height);
    for (let y = 0; y < height; y++) {
      for (let x = 0; x < width; x++) luminance[y * width + x] = x < width / 2 ? 0 : 255;
    }
    const bd = renderDiscPreview(projectRasterField(luminance, width, height, { views: 1, media: "bd", radialBins: 16, angularBins: 32 }), "bd", 48);
    const cd = renderDiscPreview(projectRasterField(luminance, width, height, { views: 1, media: "cd", radialBins: 16, angularBins: 32 }), "cd", 48);
    expect(cd.darkLuminance).toBeGreaterThan(bd.darkLuminance);
    expect(bd.brightSaturation).toBeGreaterThan(cd.brightSaturation);
  });

  it("reads PNG, PGM and a .holodisc package", () => {
    const png = pngBytes(2, 2, [
      [0, 0, 0],
      [255, 0, 0],
      [0, 255, 0],
      [0, 0, 255],
    ]);
    const decoded = decodeRaster(png);
    expect(decoded.width).toBe(2);
    expect(decoded.luminance[0]).toBe(0);
    expect(decoded.luminance[1]).toBeGreaterThan(40);
    const pgm = new Uint8Array([0x50, 0x35, 0x0a, 0x32, 0x20, 0x31, 0x0a, 0x32, 0x35, 0x35, 0x0a, 10, 200]);
    expect(Array.from(decodeRaster(pgm).luminance)).toEqual([10, 200]);
    const raster = decodeRaster(encodeHdb1({ width: 2, height: 1, luminance: Uint8Array.of(1, 2) }));
    expect(Array.from(raster.luminance)).toEqual([1, 2]);

    const dir = mkdtempSync(join(tmpdir(), "holodisc-"));
    try {
      writeFileSync(join(dir, "picture.hdb1"), encodeHdb1({ width: 2, height: 1, luminance: Uint8Array.of(3, 4) }));
      writeFileSync(
        join(dir, "project.json"),
        JSON.stringify({
          schemaVersion: 1,
          title: "Window",
          views: 8,
          lightElevationDeg: 42,
          layers: [{ name: "Art", kind: "design2D", isVisible: true, bitmap: "picture.hdb1" }],
        }),
      );
      const project = readHolodiscProject(dir);
      expect(project.title).toBe("Window");
      expect(project.views).toBe(8);
      expect(Array.from(project.raster!.luminance)).toEqual([3, 4]);
      expect(project.gaps.join(" ")).toMatch(/Core ML/);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("Windows burn commands", () => {
  it("quotes paths and points at IMAPI2 without changing the POSIX lines", () => {
    expect(windowsQuote("C:\\Disc Images\\holo.iso")).toBe('"C:\\Disc Images\\holo.iso"');
    const win = buildBurnCommands("C:\\holo.iso", "auto", { platform: "win32", optical: "cd" });
    expect(win.findDrive).toBe("HoloDiscBurn.exe list");
    expect(win.xorriso).toContain("--media cd");
    expect(win.xorriso).toContain("HoloDiscBurn.exe");
    expect(win.warnings.join(" ")).toMatch(/lower quality than BD-R/);
    const posix = buildBurnCommands("holodisc.iso", "/dev/sr0");
    expect(posix.xorriso).toBe("xorriso -as cdrecord -v dev=/dev/sr0 -dao holodisc.iso");
  });
});

function pngBytes(width: number, height: number, pixels: Array<[number, number, number]>): Uint8Array {
  const stride = width * 3;
  const raw = Buffer.alloc((stride + 1) * height);
  for (let y = 0; y < height; y++) {
    raw[y * (stride + 1)] = 0;
    for (let x = 0; x < width; x++) {
      const [r, g, b] = pixels[y * width + x];
      const o = y * (stride + 1) + 1 + x * 3;
      raw[o] = r;
      raw[o + 1] = g;
      raw[o + 2] = b;
    }
  }
  const compressed = deflateSync(raw);
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8;
  ihdr[9] = 2;
  const chunks = [chunk("IHDR", ihdr), chunk("IDAT", compressed), chunk("IEND", Buffer.alloc(0))];
  return Uint8Array.from(Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), ...chunks]));
}

function chunk(type: string, data: Buffer): Buffer {
  const out = Buffer.alloc(12 + data.length);
  out.writeUInt32BE(data.length, 0);
  out.write(type, 4, "ascii");
  data.copy(out, 8);
  const crc = crc32(Buffer.concat([Buffer.from(type), data]));
  out.writeInt32BE(crc, 8 + data.length);
  return out;
}

function crc32(data: Buffer): number {
  let crc = ~0;
  for (const byte of data) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) crc = crc & 1 ? (crc >>> 1) ^ 0xedb88320 : crc >>> 1;
  }
  return ~crc;
}
