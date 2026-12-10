/**
 * ISO-9660 writer for scrambler-inverted BD-R hologram and calibration images,
 * optionally hybridised with real media files (ISO-9660 + Joliet).
 *
 * Hologram-only layout (2048-byte logical sectors, LBA n → PSN 0x00100000 + n
 * on an unformatted single-layer BD-R written without defect management):
 *   LBA 0–15   system area      → pattern sectors (free for content)
 *   LBA 16     primary volume descriptor
 *   LBA 17     volume descriptor set terminator
 *   LBA 18/19  L/M path tables
 *   LBA 20     root directory
 *   LBA 21–31  pattern sectors (rest of cluster 0)
 *   LBA 32…    HOLO0000.BIN… pattern files, 64 KiB-cluster aligned
 *
 * Hybrid media layout (`media` non-empty), all bands 64 KiB-cluster aligned:
 *   LBA 16 PVD · 17 Joliet SVD (escape %/E) · 18 terminator · 19… path
 *   tables + directories → `metadataClusters`; then (inner) real media and the
 *   hologram band, or (outer) the hologram band and real media at the rim.
 *   Only the user's files are listed; hologram sectors stay unreferenced but
 *   inside `volumeSpaceSize`, so the whole disc image is one sequential burn.
 */
import { invertSectorScramblerInto, PRESET_BYTE_PATTERNS, type BytePattern } from "./channel";
import { invertDvdScramblerInto } from "./dvdScrambler";
import type { GratingCell } from "./gratingSolver";
import { mediaPresetPatterns } from "./mediaGrating";
import { fullDiscClusters, geometryFor, getMedia, type MediaId } from "./media";
import {
  assignFileLbas,
  both16,
  both32,
  decDate,
  dirRecord,
  JOLIET_ESCAPE,
  layoutFilesystem,
  readDirectoryTree,
  serializeFilesystem,
  writeText,
  type IsoFilesystem,
} from "./isoFs";
import { sampleField, type MultiviewField } from "./multiview";
import {
  BYTES_PER_SECTOR,
  CLUSTERS_PER_LAYER,
  FIRST_LAYER0_PSN,
  PAYLOAD_BYTES_PER_CLUSTER,
  SECTORS_PER_CLUSTER,
} from "./params";

export { MAX_EXTENT_BYTES, normalizeMediaPath } from "./isoFs";

export const PVD_LBA = 16;
export const TERMINATOR_LBA = 17;
export const L_PATH_LBA = 18;
export const M_PATH_LBA = 19;
export const ROOT_DIR_LBA = 20;
export const DATA_START_LBA = 32;
/** 65 535 clusters keeps each file below the 32-bit ISO-9660 size field. */
export const MAX_FILE_SECTORS = 65_535 * SECTORS_PER_CLUSTER;
const METADATA_LBAS = new Set([PVD_LBA, TERMINATOR_LBA, L_PATH_LBA, M_PATH_LBA, ROOT_DIR_LBA]);
/** A full 25 GB single-layer BD-R. */
export const FULL_DISC_CLUSTERS = CLUSTERS_PER_LAYER;
/** Auto-fit keeps at least this many hologram clusters (128 MiB). */
export const AUTO_FIT_MIN_HOLOGRAM_CLUSTERS = 2048;
/** Browser Blob downloads are capped; larger images stream or use the CLI. */
export const BLOB_DOWNLOAD_LIMIT_BYTES = 256 * 1024 * 1024;

export type IsoMode = "calibration" | "hologram";
export type MediaPosition = "inner" | "outer";

export interface MediaFileInput {
  /** POSIX path on the disc, e.g. `BDMV/STREAM/00000.m2ts`. */
  path: string;
  sizeBytes: number;
  mtime?: Date;
  readSlice(offset: number, length: number): Uint8Array | Promise<Uint8Array>;
}

export function mediaFromBytes(path: string, bytes: Uint8Array, mtime?: Date): MediaFileInput {
  return { path, sizeBytes: bytes.length, mtime, readSlice: (offset, length) => bytes.subarray(offset, offset + length) };
}

export interface IsoSizePreset {
  id: string;
  label: string;
  clusters: number;
}

export const ISO_SIZE_PRESETS: readonly IsoSizePreset[] = [
  { id: "lab", label: "64 Clusters (4 MB Lab Sample)", clusters: 64 },
  { id: "band", label: "1024 Clusters (64 MB Band)", clusters: 1024 },
  { id: "track", label: "2048 Clusters (128 MB Track)", clusters: 2048 },
];

export interface CalibrationBand {
  pattern: BytePattern;
  firstCluster: number;
  clusterCount: number;
  firstLba: number;
  psnStart: number;
  psnEnd: number;
  rStartMm: number;
  rEndMm: number;
}

export interface IsoFileEntry {
  name: string;
  lba: number;
  sectors: number;
  sizeBytes: number;
}

export interface DiscRegion {
  kind: "metadata" | "media" | "hologram";
  firstCluster: number;
  clusterCount: number;
  firstLba: number;
  psnStart: number;
  psnEnd: number;
  rStartMm: number;
  rEndMm: number;
}

export interface PlannedMediaFile {
  path: string;
  isoName: string;
  lba: number;
  sizeBytes: number;
  sectors: number;
  mtime: Date;
}

export interface IsoPlan {
  mode: IsoMode;
  clusters: number;
  totalSectors: number;
  totalBytes: number;
  psnStart: number;
  psnEnd: number;
  coveredRadiusMm: [number, number];
  /** Synthetic `HOLO*.BIN` pattern files (hologram-only images). */
  files: IsoFileEntry[];
  bands: CalibrationBand[];
  volumeId: string;
  jolietVolumeId: string;
  mediaPosition: MediaPosition;
  metadataClusters: number;
  metadataRegion: DiscRegion;
  mediaRegion?: DiscRegion;
  hologramRegion: DiscRegion;
  mediaFiles: PlannedMediaFile[];
  mediaBytes: number;
  /** Blank the image is aimed at. Omitted in older callers; treated as BD-R. */
  optical?: MediaId;
}

export interface IsoBuildOptions {
  mode: IsoMode;
  clusters: number;
  /** Required for hologram mode. */
  field?: MultiviewField;
  /**
   * `compressed` squeezes the field's rMin–rMax design onto the band this
   * image actually covers (the hologram region when media is present);
   * `physical` uses true radii.
   */
  radialMapping?: "compressed" | "physical";
  volumeId?: string;
  createdAt?: Date;
  media?: readonly MediaFileInput[];
  mediaPosition?: MediaPosition;
  /** Blank disc. Defaults to BD-R, which keeps the historical image layout. */
  optical?: MediaId;
}

export type IsoPlanOptions = Pick<IsoBuildOptions, "mode" | "clusters" | "volumeId" | "media" | "mediaPosition" | "createdAt" | "optical">;

export function calibrationBands(
  clusters: number,
  firstCluster = 0,
  patterns: readonly BytePattern[] = PRESET_BYTE_PATTERNS,
  optical: MediaId = "bd",
): CalibrationBand[] {
  const geometry = geometryFor(optical);
  const n = patterns.length;
  return patterns.map((pattern, b) => {
    const start = firstCluster + Math.floor((b * clusters) / n);
    const end = firstCluster + Math.floor(((b + 1) * clusters) / n);
    const firstLba = start * SECTORS_PER_CLUSTER;
    return {
      pattern,
      firstCluster: start,
      clusterCount: end - start,
      firstLba,
      psnStart: geometry.firstPsn + firstLba,
      psnEnd: geometry.firstPsn + end * SECTORS_PER_CLUSTER - 1,
      rStartMm: geometry.radiusAfterClusters(start),
      rEndMm: geometry.radiusAfterClusters(end),
    };
  });
}

export function discRegion(kind: DiscRegion["kind"], firstCluster: number, clusterCount: number, optical: MediaId = "bd"): DiscRegion {
  const geometry = geometryFor(optical);
  const firstLba = firstCluster * SECTORS_PER_CLUSTER;
  return {
    kind,
    firstCluster,
    clusterCount,
    firstLba,
    psnStart: geometry.firstPsn + firstLba,
    psnEnd: geometry.firstPsn + (firstCluster + clusterCount) * SECTORS_PER_CLUSTER - 1,
    rStartMm: geometry.radiusAfterClusters(firstCluster),
    rEndMm: geometry.radiusAfterClusters(firstCluster + clusterCount),
  };
}

function sanitizeVolumeId(id: string): string {
  return id.toUpperCase().replace(/[^A-Z0-9_]/g, "_").slice(0, 32);
}

function jolietVolumeName(id: string): string {
  // eslint-disable-next-line no-control-regex
  return id.normalize("NFC").replace(/[*/:;?\\\u0000-\u001f]/g, "_").slice(0, 16);
}

interface MediaLayout {
  fs: IsoFilesystem;
  metadataClusters: number;
  mediaClusters: number;
}

function layoutMedia(media: readonly MediaFileInput[], createdAt: Date): MediaLayout {
  const fs = layoutFilesystem(
    media.map((m, sourceIndex) => ({ path: m.path, sizeBytes: m.sizeBytes, mtime: m.mtime ?? createdAt, sourceIndex })),
  );
  return {
    fs,
    metadataClusters: Math.ceil(fs.metadataEndLba / SECTORS_PER_CLUSTER),
    mediaClusters: Math.ceil(fs.mediaSectors / SECTORS_PER_CLUSTER),
  };
}

/** Planned image plus the private filesystem layout the generator needs. */
interface FullPlan {
  plan: IsoPlan;
  layout: MediaLayout | null;
}

function planFull(options: IsoPlanOptions): FullPlan {
  const optical = options.optical ?? "bd";
  const profile = getMedia(optical);
  const geometry = geometryFor(optical);
  const maxClusters = fullDiscClusters(optical);
  const clusters = Math.floor(options.clusters);
  if (!(clusters >= 2) || clusters > maxClusters) {
    throw new RangeError(
      optical === "bd" ? `clusters must be within 2..${CLUSTERS_PER_LAYER}` : `clusters must be within 2..${maxClusters} for ${profile.label}`,
    );
  }
  const mediaPosition = options.mediaPosition ?? "inner";
  if (mediaPosition !== "inner" && mediaPosition !== "outer") throw new Error(`mediaPosition must be "inner" or "outer"`);
  const totalSectors = clusters * SECTORS_PER_CLUSTER;
  const rawId = options.volumeId ?? (options.mode === "calibration" ? "HOLODISC_CAL" : "HOLODISC");
  const base = {
    mode: options.mode,
    optical,
    clusters,
    totalSectors,
    totalBytes: totalSectors * BYTES_PER_SECTOR,
    psnStart: geometry.firstPsn,
    psnEnd: geometry.firstPsn + totalSectors - 1,
    coveredRadiusMm: [profile.innerRadiusMm, geometry.radiusAfterClusters(clusters)] as [number, number],
    volumeId: sanitizeVolumeId(rawId),
    jolietVolumeId: jolietVolumeName(rawId),
    mediaPosition,
  };
  const media = options.media ?? [];

  if (media.length === 0) {
    const files: IsoFileEntry[] = [];
    for (let lba = DATA_START_LBA, i = 0; lba < totalSectors; i++) {
      const sectors = Math.min(MAX_FILE_SECTORS, totalSectors - lba);
      files.push({ name: `HOLO${String(i).padStart(4, "0")}.BIN;1`, lba, sectors, sizeBytes: sectors * BYTES_PER_SECTOR });
      lba += sectors;
    }
    return {
      plan: {
        ...base,
        files,
        bands: options.mode === "calibration" ? calibrationBands(clusters, 0, optical === "bd" ? PRESET_BYTE_PATTERNS : mediaPresetPatterns(optical), optical) : [],
        metadataClusters: 1,
        metadataRegion: discRegion("metadata", 0, 1, optical),
        hologramRegion: discRegion("hologram", 1, clusters - 1, optical),
        mediaFiles: [],
        mediaBytes: 0,
      },
      layout: null,
    };
  }

  const layout = layoutMedia(media, options.createdAt ?? new Date(0));
  const { metadataClusters, mediaClusters } = layout;
  const hologramClusters = clusters - metadataClusters - mediaClusters;
  const capacityName = optical === "bd" ? "single-layer BD-R" : profile.label;
  if (metadataClusters + mediaClusters + 1 > maxClusters) {
    throw new RangeError(
      `media does not fit on a ${capacityName}: ${metadataClusters} metadata + ${mediaClusters} media clusters leave no room for a hologram band (max ${maxClusters} clusters)`,
    );
  }
  if (hologramClusters < 1) {
    throw new RangeError(
      `${clusters} clusters cannot hold ${metadataClusters} metadata + ${mediaClusters} media clusters plus a hologram band — use at least ${metadataClusters + mediaClusters + 1} clusters`,
    );
  }
  const mediaFirst = mediaPosition === "inner" ? metadataClusters : clusters - mediaClusters;
  const hologramFirst = mediaPosition === "inner" ? metadataClusters + mediaClusters : metadataClusters;
  assignFileLbas(layout.fs, mediaFirst * SECTORS_PER_CLUSTER);
  const primaryNames = new Map<string, string>();
  for (const d of layout.fs.primary.dirs) {
    for (const e of d.entries) if (e.node.kind === "file") primaryNames.set(e.node.path, e.idText);
  }
  const mediaFiles = layout.fs.files.map((f) => ({
    path: f.path,
    isoName: primaryNames.get(f.path) ?? f.name,
    lba: f.lba,
    sizeBytes: f.spec.sizeBytes,
    sectors: f.sectors,
    mtime: f.spec.mtime,
  }));
  return {
    plan: {
      ...base,
      files: [],
      bands: options.mode === "calibration" ? calibrationBands(hologramClusters, hologramFirst, optical === "bd" ? PRESET_BYTE_PATTERNS : mediaPresetPatterns(optical), optical) : [],
      metadataClusters,
      metadataRegion: discRegion("metadata", 0, metadataClusters, optical),
      mediaRegion: discRegion("media", mediaFirst, mediaClusters, optical),
      hologramRegion: discRegion("hologram", hologramFirst, hologramClusters, optical),
      mediaFiles,
      mediaBytes: mediaFiles.reduce((s, f) => s + f.sizeBytes, 0),
    },
    layout,
  };
}

export function planIso(options: IsoPlanOptions): IsoPlan {
  return planFull(options).plan;
}

/**
 * Smallest image that holds the metadata, every media file and a generous
 * hologram band (≥ 2048 clusters and at least as large as the data bands),
 * capped at a full single-layer disc.
 */
export function autoFitClusters(media: readonly MediaFileInput[] = [], optical: MediaId = "bd"): number {
  const maxClusters = fullDiscClusters(optical);
  if (media.length === 0) return Math.min(maxClusters, ISO_SIZE_PRESETS[0].clusters);
  const { metadataClusters, mediaClusters } = layoutMedia(media, new Date(0));
  const data = metadataClusters + mediaClusters;
  if (data + 1 > maxClusters) {
    const name = optical === "bd" ? `a single-layer BD-R (${CLUSTERS_PER_LAYER})` : `${getMedia(optical).label} (${maxClusters} clusters)`;
    throw new RangeError(`media needs ${data} clusters — more than ${name} can hold with a hologram band`);
  }
  return Math.min(maxClusters, data + Math.max(AUTO_FIT_MIN_HOLOGRAM_CLUSTERS, data));
}

/* ------------------------------------------------- ISO-9660 records ---- */

const ascii = (s: string) => Uint8Array.from(s, (c) => c.charCodeAt(0));

export function buildPrimaryVolumeDescriptor(plan: IsoPlan, date: Date): Uint8Array {
  const s = new Uint8Array(BYTES_PER_SECTOR);
  s[0] = 1;
  writeText(s, 1, 5, "CD001");
  s[6] = 1;
  writeText(s, 8, 32, "MACOS");
  writeText(s, 40, 32, plan.volumeId);
  both32(s, 80, plan.totalSectors);
  both16(s, 120, 1);
  both16(s, 124, 1);
  both16(s, 128, BYTES_PER_SECTOR);
  both32(s, 132, 10);
  new DataView(s.buffer).setUint32(140, L_PATH_LBA, true);
  new DataView(s.buffer).setUint32(148, M_PATH_LBA, false);
  s.set(dirRecord(Uint8Array.of(0), ROOT_DIR_LBA, BYTES_PER_SECTOR, 2, date), 156);
  writeText(s, 190, 128, "HOLODISC");
  writeText(s, 318, 128, "HOLODISC");
  const optical = plan.optical ?? "bd";
  writeText(s, 446, 128, optical === "bd" ? "HOLODISC BD-R HOLOGRAM FORGE" : `HOLODISC ${getMedia(optical).label} HOLOGRAM`);
  writeText(s, 574, 128, optical === "bd" ? "HOLODISC 0.1 ISO/IEC 30190 SCRAMBLER-INVERTED" : `HOLODISC ${getMedia(optical).standard}`.slice(0, 128));
  writeText(s, 702, 37, "");
  writeText(s, 739, 37, "");
  writeText(s, 776, 37, "");
  decDate(s, 813, date);
  decDate(s, 830, date);
  decDate(s, 847, null);
  decDate(s, 864, null);
  s[881] = 1;
  return s;
}

export function buildTerminator(): Uint8Array {
  const s = new Uint8Array(BYTES_PER_SECTOR);
  s[0] = 255;
  writeText(s, 1, 5, "CD001");
  s[6] = 1;
  return s;
}

export function buildPathTable(littleEndian: boolean): Uint8Array {
  const s = new Uint8Array(BYTES_PER_SECTOR);
  s[0] = 1;
  const dv = new DataView(s.buffer);
  dv.setUint32(2, ROOT_DIR_LBA, littleEndian);
  dv.setUint16(6, 1, littleEndian);
  return s;
}

export function buildRootDirectory(plan: IsoPlan, date: Date): Uint8Array {
  const s = new Uint8Array(BYTES_PER_SECTOR);
  let o = 0;
  for (const rec of [
    dirRecord(Uint8Array.of(0), ROOT_DIR_LBA, BYTES_PER_SECTOR, 2, date),
    dirRecord(Uint8Array.of(1), ROOT_DIR_LBA, BYTES_PER_SECTOR, 2, date),
    ...plan.files.map((f) => dirRecord(ascii(f.name), f.lba, f.sizeBytes, 0, date)),
  ]) {
    if (o + rec.length > BYTES_PER_SECTOR) throw new RangeError("root directory overflow");
    s.set(rec, o);
    o += rec.length;
  }
  return s;
}

/* --------------------------------------------------- Pattern streams -- */

interface PatternCursor {
  bytes: number[];
  phase: number;
}

function fillPattern(target: Uint8Array, start: number, count: number, cursor: PatternCursor): void {
  const { bytes } = cursor;
  for (let i = 0; i < count; i++) {
    target[start + i] = bytes[cursor.phase];
    cursor.phase = (cursor.phase + 1) % bytes.length;
  }
}

export type ClusterKind = DiscRegion["kind"];

export interface ClusterChunk {
  clusterIndex: number;
  /** First LBA of the cluster. */
  lba: number;
  /** First PSN of the cluster. */
  psn: number;
  kind: ClusterKind;
  /** 65 536 bytes: 32 logical sectors ready for the image. */
  bytes: Uint8Array;
}

interface MediaRead {
  source: MediaFileInput;
  fileOffset: number;
  length: number;
  outOffset: number;
}

interface ClusterJob {
  chunk: ClusterChunk;
  reads: MediaRead[];
}

const CHUNK_BYTES = 64;

/**
 * Core cluster producer: metadata and pattern sectors are filled in place;
 * media sectors are returned as read requests so the sync and async
 * front-ends can satisfy them their own way.
 */
function commitPattern(optical: MediaId, target: Uint8Array, lba: number, out: Uint8Array, offset: number): void {
  if (optical === "dvd") invertDvdScramblerInto(target, lba, out, offset);
  else if (optical === "cd") out.set(target.subarray(0, BYTES_PER_SECTOR), offset);
  else invertSectorScramblerInto(target, FIRST_LAYER0_PSN + lba, out, offset);
}

function* clusterJobs(options: IsoBuildOptions): Generator<ClusterJob, void, unknown> {
  const date = options.createdAt ?? new Date();
  const { plan, layout } = planFull({ ...options, createdAt: date });
  const optical = plan.optical ?? "bd";
  const geometry = geometryFor(optical);
  if (options.mode === "hologram" && !options.field) throw new Error("hologram mode requires a multi-view field");
  const media = options.media ?? [];
  const metadata: Map<number, Uint8Array> = layout
    ? serializeFilesystem(layout.fs, {
        totalSectors: plan.totalSectors,
        volumeId: plan.volumeId,
        jolietVolumeId: plan.jolietVolumeId,
        date,
        applicationId: optical === "bd" ? undefined : `HOLODISC ${getMedia(optical).label} HOLOGRAM`,
      })
    : new Map<number, Uint8Array>([
        [PVD_LBA, buildPrimaryVolumeDescriptor(plan, date)],
        [TERMINATOR_LBA, buildTerminator()],
        [L_PATH_LBA, buildPathTable(true)],
        [M_PATH_LBA, buildPathTable(false)],
        [ROOT_DIR_LBA, buildRootDirectory(plan, date)],
      ]);
  const target = new Uint8Array(BYTES_PER_SECTOR);
  const bandOf = (cluster: number) => {
    const bands = plan.bands;
    for (let b = bands.length - 1; b >= 0; b--) if (cluster >= bands[b].firstCluster) return bands[b];
    return bands[0];
  };
  const field = options.field;
  const cell: GratingCell | undefined = field?.cell;
  const carrier: PatternCursor = { bytes: cell ? cell.carrier.bytes : [0xaa], phase: 0 };
  const filler: PatternCursor = { bytes: cell ? cell.filler.bytes : [0xaa], phase: 0 };
  const calCursor: PatternCursor = { bytes: [0xaa], phase: 0 };
  const holo = plan.hologramRegion;
  const [rCov0, rCov1] = layout ? [holo.rStartMm, holo.rEndMm] : plan.coveredRadiusMm;
  const compressed = (options.radialMapping ?? "compressed") === "compressed";
  const mediaRegion = plan.mediaRegion;
  const files = layout?.fs.files ?? [];
  let fileCursor = 0;
  let error = 0;

  for (let c = 0; c < plan.clusters; c++) {
    const out = new Uint8Array(PAYLOAD_BYTES_PER_CLUSTER);
    const clusterLba = c * SECTORS_PER_CLUSTER;
    const inMedia = !!mediaRegion && c >= mediaRegion.firstCluster && c < mediaRegion.firstCluster + mediaRegion.clusterCount;
    const chunk: ClusterChunk = {
      clusterIndex: c,
      lba: clusterLba,
      psn: geometry.firstPsn + clusterLba,
      kind: c < plan.metadataClusters ? "metadata" : inMedia ? "media" : "hologram",
      bytes: out,
    };

    if (inMedia) {
      // Real user data: raw bytes, zero-padded; the burner scrambles it and
      // every drive descrambles it on read, so no inversion here.
      const reads: MediaRead[] = [];
      const endLba = clusterLba + SECTORS_PER_CLUSTER;
      while (fileCursor < files.length && files[fileCursor].lba + files[fileCursor].sectors <= clusterLba) fileCursor++;
      for (let i = fileCursor; i < files.length && files[i].lba < endLba; i++) {
        const f = files[i];
        if (f.sectors === 0) continue;
        const startByte = Math.max(clusterLba - f.lba, 0) * BYTES_PER_SECTOR;
        const stopByte = Math.min(f.spec.sizeBytes, (endLba - f.lba) * BYTES_PER_SECTOR);
        if (stopByte <= startByte) continue;
        reads.push({
          source: media[f.spec.sourceIndex],
          fileOffset: startByte,
          length: stopByte - startByte,
          outOffset: (f.lba - clusterLba) * BYTES_PER_SECTOR + startByte,
        });
      }
      yield { chunk, reads };
      continue;
    }

    if (options.mode === "calibration") {
      const band = bandOf(c);
      if (calCursor.bytes !== band.pattern.bytes) {
        calCursor.bytes = [...band.pattern.bytes];
        calCursor.phase = 0;
      }
    }
    const inHologram = !layout || (c >= holo.firstCluster && c < holo.firstCluster + holo.clusterCount);
    for (let s = 0; s < SECTORS_PER_CLUSTER; s++) {
      const lba = clusterLba + s;
      const off = s * BYTES_PER_SECTOR;
      const meta = metadata.get(lba);
      if (meta) {
        out.set(meta, off);
        continue;
      }
      if (options.mode === "calibration") {
        fillPattern(target, 0, BYTES_PER_SECTOR, calCursor);
      } else if (field && !inHologram) {
        // Metadata-cluster tail around the filesystem: TIR dark field.
        fillPattern(target, 0, BYTES_PER_SECTOR, filler);
      } else if (field) {
        const loc = geometry.locateSector(lba);
        const rDesign = compressed
          ? field.rMinMm + ((loc.radiusMm - rCov0) / Math.max(rCov1 - rCov0, 1e-9)) * (field.rMaxMm - field.rMinMm)
          : loc.radiusMm;
        const rSample = layout ? Math.max(field.rMinMm, Math.min(rDesign, field.rMaxMm - 1e-9)) : Math.min(rDesign, field.rMaxMm - 1e-9);
        for (let k = 0; k < BYTES_PER_SECTOR; k += CHUNK_BYTES) {
          const arcMm = (k / BYTES_PER_SECTOR) * geometry.sectorLengthMm;
          const theta = loc.thetaRad + arcMm / loc.radiusMm;
          const brightness = sampleField(field, rSample, theta);
          error += brightness;
          if (error >= 0.5) {
            error -= 1;
            fillPattern(target, k, CHUNK_BYTES, carrier);
          } else {
            fillPattern(target, k, CHUNK_BYTES, filler);
          }
        }
      }
      commitPattern(optical, target, lba, out, off);
    }
    yield { chunk, reads: [] };
  }
}

function applyRead(read: MediaRead, data: Uint8Array, out: Uint8Array): void {
  if (!(data instanceof Uint8Array) || data.length !== read.length) {
    throw new Error(`media file "${read.source.path}" returned ${data?.length ?? 0} bytes at offset ${read.fileOffset}; expected ${read.length}`);
  }
  out.set(data, read.outOffset);
}

const isThenable = (v: unknown): v is PromiseLike<unknown> => typeof (v as PromiseLike<unknown> | null)?.then === "function";

/**
 * Stream the image one 64 KiB cluster at a time so full-layer images never
 * need to be resident in memory. Media sources must read synchronously here;
 * use `generateIsoClustersAsync` for Promise-based sources (browser `File`).
 */
export function* generateIsoClusters(options: IsoBuildOptions): Generator<ClusterChunk, void, unknown> {
  for (const job of clusterJobs(options)) {
    for (const read of job.reads) {
      const data = read.source.readSlice(read.fileOffset, read.length);
      if (isThenable(data)) {
        throw new Error(`media file "${read.source.path}" reads asynchronously — use generateIsoClustersAsync for Promise-based readSlice`);
      }
      applyRead(read, data, job.chunk.bytes);
    }
    yield job.chunk;
  }
}

/** Async twin of `generateIsoClusters`: awaits each media slice (≤ 64 KiB). */
export async function* generateIsoClustersAsync(options: IsoBuildOptions): AsyncGenerator<ClusterChunk, void, unknown> {
  for (const job of clusterJobs(options)) {
    for (const read of job.reads) applyRead(read, await read.source.readSlice(read.fileOffset, read.length), job.chunk.bytes);
    yield job.chunk;
  }
}

/** Assemble a complete in-memory image (use the generator for large sizes). */
export function buildIsoImage(options: IsoBuildOptions): Uint8Array {
  const plan = planIso(options);
  const image = new Uint8Array(plan.totalBytes);
  for (const chunk of generateIsoClusters(options)) image.set(chunk.bytes, chunk.clusterIndex * PAYLOAD_BYTES_PER_CLUSTER);
  return image;
}

export interface ParsedIsoFile {
  name: string;
  lba: number;
  size: number;
}

export interface ParsedIso {
  volumeId: string;
  volumeSpaceSize: number;
  logicalBlockSize: number;
  rootLba: number;
  /** Primary-tree files; nested entries use `DIR/SUB/NAME.EXT;1` paths. */
  files: ParsedIsoFile[];
  /** Joliet SVD (exact names, `;1` stripped) when present. */
  jolietVolumeId?: string;
  jolietRootLba?: number;
  jolietFiles?: { path: string; lba: number; size: number }[];
}

/** Minimal ISO-9660 + Joliet reader used by tests and the CLI to verify output. */
export function parseIso(image: Uint8Array): ParsedIso {
  const pvd = image.subarray(PVD_LBA * BYTES_PER_SECTOR, (PVD_LBA + 1) * BYTES_PER_SECTOR);
  const text = (a: Uint8Array) => String.fromCharCode(...a).trimEnd();
  if (pvd[0] !== 1 || text(pvd.subarray(1, 6)) !== "CD001") throw new Error("missing primary volume descriptor");
  const dv = new DataView(pvd.buffer, pvd.byteOffset, pvd.byteLength);
  const rootLba = dv.getUint32(156 + 2, true);
  const rootSize = dv.getUint32(156 + 10, true);
  const result: ParsedIso = {
    volumeId: text(pvd.subarray(40, 72)),
    volumeSpaceSize: dv.getUint32(80, true),
    logicalBlockSize: dv.getUint16(128, true),
    rootLba,
    files: readDirectoryTree(image, rootLba, rootSize, false).map((f) => ({ name: `${f.path};1`, lba: f.lba, size: f.size })),
  };
  for (let lba = PVD_LBA + 1; (lba + 1) * BYTES_PER_SECTOR <= image.length; lba++) {
    const vd = image.subarray(lba * BYTES_PER_SECTOR, (lba + 1) * BYTES_PER_SECTOR);
    if (text(vd.subarray(1, 6)) !== "CD001" || vd[0] === 255) break;
    if (vd[0] !== 2 || vd[88] !== JOLIET_ESCAPE[0] || vd[89] !== JOLIET_ESCAPE[1] || vd[90] !== JOLIET_ESCAPE[2]) continue;
    const jdv = new DataView(vd.buffer, vd.byteOffset, vd.byteLength);
    const jRoot = jdv.getUint32(156 + 2, true);
    let name = "";
    for (let i = 40; i < 72; i += 2) name += String.fromCharCode((vd[i] << 8) | vd[i + 1]);
    result.jolietVolumeId = name.trimEnd();
    result.jolietRootLba = jRoot;
    result.jolietFiles = readDirectoryTree(image, jRoot, jdv.getUint32(156 + 10, true), true).map(({ path, lba: l, size }) => ({ path, lba: l, size }));
    break;
  }
  return result;
}

export function isMetadataLba(lba: number): boolean {
  return METADATA_LBAS.has(lba);
}

/* --------------------------------------------------- Burn commands ---- */

export interface BurnCommands {
  xorriso: string;
  cdrskin: string;
  findDrive: string;
  checklist: string[];
  warnings: string[];
}

export function shellQuote(value: string): string {
  return /^[A-Za-z0-9_./:=@-]+$/.test(value) ? value : `'${value.replace(/'/g, `'\\''`)}'`;
}

/** Quote for cmd.exe / PowerShell argument lists. */
export function windowsQuote(value: string): string {
  if (/^[A-Za-z0-9_.:\\/-]+$/.test(value)) return value;
  return `"${value.replace(/"/g, '\\"')}"`;
}

export interface BurnCommandOptions {
  platform?: NodeJS.Platform;
  optical?: MediaId;
}

export function buildBurnCommands(isoFilename: string, drivePath: string, options: BurnCommandOptions = {}): BurnCommands {
  const optical = options.optical ?? "bd";
  const profile = getMedia(optical);
  if (options.platform === "win32") {
    const iso = windowsQuote(isoFilename);
    const drive = windowsQuote(drivePath);
    const burn = `HoloDiscBurn.exe write --drive ${drive} --iso ${iso} --media ${optical}`;
    const warnings = [
      `IMAPI2 writes this image as ${profile.discLabel}. Rewritable, RAM and dual-layer discs are refused.`,
      "BD-R defect management can still relocate clusters on some drives. For a hologram, prefer a writer that records without spare-area remapping, and do not turn on verify-after-write.",
      "The Windows studio calls the same HoloDiscBurn helper. Real burning needs a USB or internal optical drive and a blank disc; CI cannot test that.",
    ];
    if (profile.warning) warnings.unshift(profile.warning);
    return {
      xorriso: burn,
      cdrskin: burn,
      findDrive: "HoloDiscBurn.exe list",
      checklist: [
        `Blank ${profile.discLabel}`,
        "A Windows optical drive visible to IMAPI2 (USB or internal)",
        "HoloDisc for Windows, which burns the image with HoloDiscBurn.exe (IMAPI2)",
        optical === "bd" ? "25 GB single-layer BD-R HTL, unformatted, defect management off if the drive allows it" : `Expect a lower-quality hologram than BD-R (${profile.label})`,
      ],
      warnings,
    };
  }
  const iso = shellQuote(isoFilename);
  const dev = shellQuote(drivePath);
  const extra = optical === "bd" ? [] : [profile.warning ?? `${profile.label} is lower quality than BD-R.`];
  return {
    xorriso: `xorriso -as cdrecord -v dev=${dev} -dao ${iso}`,
    cdrskin: `cdrskin -v dev=${dev} stream_recording=on -dao ${iso}`,
    findDrive: "xorriso -devices",
    checklist: [
      "Hitachi-LG HL-DT-ST BU40N drive (e.g. Buffalo BRXL-PT6U3-BKE; use a powered USB hub or Boost power cable if the low-power LED triggers) or a legacy Pioneer BDR drive (BDR-XD / S12 / 212, discontinued Apr 2025)",
      "25 GB single-layer BD-R HTL media (Verbatim MKM or Maxell BR25PPLWPB.10S RITEK HTL), unformatted",
      "Single-session DAO write with no spare areas (LBA 0 → PSN 0x00100000) at 2×–4×",
      "On macOS: burn directly in HoloDisc for macOS via native IOKit SCSI; on Linux burn /dev/sr0 with xorriso / cdrskin, or on Windows use ImgBurn / DiscImageStudio with Defect Management disabled",
      "Quit Finder burn prompts and eject other optical media before burning",
    ],
    warnings: [
      "Do not use Finder burn (it wraps the .iso inside a filesystem instead of writing raw sequential sectors), hdiutil burn or drutil: they cannot keep BD-R defect management off",
      "Do not use LTH (low-to-high organic dye) media: the inverted mark polarity breaks the grating model",
      "Do not use BD-RE or any formatted spare-area media: cluster remapping tears the hologram",
      "Never enable verify-after-write or POW; stream_recording=on keeps defect management off",
      ...extra,
    ],
  };
}

/** CLI equivalent of a browser export (for images above the Blob limit). */
export function buildCliCommand(opts: { mediaPaths: string[]; mediaPosition: MediaPosition; clusters: number; out?: string; model?: string }): string {
  const parts = ["holodisc encode"];
  if (opts.model) parts.push(`--model ${shellQuote(opts.model)}`);
  for (const p of opts.mediaPaths) parts.push(`--media ${shellQuote(p)}`);
  if (opts.mediaPaths.length) parts.push(`--media-position ${opts.mediaPosition}`);
  parts.push(opts.clusters === FULL_DISC_CLUSTERS ? "--full-disc" : `--clusters ${opts.clusters}`);
  parts.push(`--out ${shellQuote(opts.out ?? "holodisc.iso")}`);
  return parts.join(" ");
}
