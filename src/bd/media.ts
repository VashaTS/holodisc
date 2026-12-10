/**
 * Optical media profiles for BD-R, DVD±R and CD-R.
 *
 * Figures are the nominal values from the cited standards (tolerances are
 * recorded beside them). Coarser pitch and longer minimum marks are why DVD
 * and CD holograms are duller and lower-resolution than BD-R.
 */
import { trackOrderBudget } from "./optics";
import {
  BD_COVER_LAYER_UM,
  BD_GEOMETRY,
  BD_LASER_NM,
  BluRayTrackGeometry,
  BYTES_PER_SECTOR,
  CHANNEL_BIT_LENGTH_NM,
  CLUSTERS_PER_LAYER,
  FIRST_LAYER0_PSN,
  POLYCARBONATE_N,
  SECTORS_PER_CLUSTER,
  SECTORS_PER_LAYER,
  TRACK_PITCH_UM,
} from "./params";

export type MediaId = "bd" | "dvd" | "cd";

export interface MediaProfile {
  id: MediaId;
  /** Short UI/CLI label. */
  label: string;
  /** What a burner should accept. */
  discLabel: string;
  standard: string;
  trackPitchUm: number;
  /** Local pitch tolerance from the standard (µm). */
  trackPitchToleranceUm: number;
  channelBitNm: number;
  /** Data-modulation run limits, in channel bits. Sync may be longer. */
  minRunT: number;
  maxRunT: number;
  syncMaxRunT: number;
  modulation: string;
  /** Phase-1 model of how much of the channel the user bytes actually control. */
  channelControl: string;
  laserNm: number;
  numericalAperture: number;
  refractiveIndex: number;
  coverThicknessMm: number;
  innerRadiusMm: number;
  outerRadiusMm: number;
  bytesPerSector: number;
  /** Channel bits along the track for one 2048-byte user sector, sync included. */
  channelBitsPerSector: number;
  /** Physical sector number of LBA 0 in the data zone. */
  firstDataPsn: number;
  /** User sectors on a full single-layer disc that still lands inside the data zone. */
  fullSectors: number;
  eccSectors: number;
  /** Tangential period the grating solver aims at for a bright cell (µm). */
  preferredCarrierPeriodUm: number;
  /**
   * Shown whenever this medium is selected. Null for BD-R, which is the
   * reference hologram medium.
   */
  warning: string | null;
}

const DVD_CHANNEL_BIT_NM = 133.3;
/** Conventional single-layer DVD-5 user sectors (ECMA-267 data zone, commonly cited). */
export const DVD_NOMINAL_SECTORS = 2_298_496;
/** ECMA-130 channel bit rate. 75 sectors/s × 98 frames × 588 channel bits. */
export const CD_CHANNEL_BIT_RATE_HZ = 75 * 98 * 588;
/** Reference scanning velocity that produces the shortest CD marks (ECMA-130 §11.4). */
export const CD_REFERENCE_VELOCITY_M_S = 1.2;
const CD_CHANNEL_BIT_NM = (CD_REFERENCE_VELOCITY_M_S / CD_CHANNEL_BIT_RATE_HZ) * 1e9;

/**
 * DVD sync frame: 32-bit sync + 91 bytes × 16 channel bits = 1488.
 * A physical sector is 13 rows × 2 sync frames (ECMA-267 §21).
 */
const DVD_CHANNEL_BITS_PER_SECTOR = 13 * 2 * (32 + 91 * 16);
/** CD channel frame is 588 bits; a sector is 98 frames (ECMA-130 §19.4, §20). */
const CD_CHANNEL_BITS_PER_SECTOR = 98 * 588;

function preferredPeriod(minRunT: number, maxRunT: number, channelBitNm: number, fallback: number): number {
  const min = (2 * minRunT * channelBitNm) / 1000;
  const max = (2 * maxRunT * channelBitNm) / 1000;
  // 550 nm at 40° from the disc normal: Λ = λ / sin θ.
  const ideal = 0.55 / Math.sin((40 * Math.PI) / 180);
  if (fallback >= min && fallback <= max) return fallback;
  return Math.min(max, Math.max(min, ideal));
}

const DVD_WARNING =
  "DVD±R holograms are lower quality than BD-R. The groove pitch is 0.74 µm instead of 0.32 µm, so the tracks themselves scatter visible light and the dark field is milky. EFM+ only forms 3T–11T marks (about 0.40–1.47 µm) on a 133.3 nm channel bit, so fewer hues fit in a normal viewing angle and the picture is coarser. Use BD-R HTL when colour and resolution matter.";

const CD_WARNING =
  "CD-R holograms are lower quality than BD-R, and lower than DVD±R. Track pitch is 1.6 µm, the read laser is 780 nm at NA 0.45, and the shortest EFM mark is 3T (about 0.83 µm at 1.20 m/s). Most of the rainbow from those marks falls outside a comfortable viewing angle, and the grooves throw a strong broadband veil. CIRC interleaving also scrambles part of the designed channel pattern, so the picture is a coarse, low-contrast hint of the BD-R result — not a substitute for it.";

export const MEDIA: Record<MediaId, MediaProfile> = {
  bd: {
    id: "bd",
    label: "BD-R",
    discLabel: "25 GB single-layer BD-R HTL",
    standard: "ISO/IEC 30190 (Blu-ray Disc Recordable, single layer)",
    trackPitchUm: TRACK_PITCH_UM,
    trackPitchToleranceUm: 0.01,
    channelBitNm: CHANNEL_BIT_LENGTH_NM,
    minRunT: 2,
    maxRunT: 8,
    syncMaxRunT: 9,
    modulation: "1-7PP (rate 2:3, RLL 1,7)",
    channelControl:
      "User bytes are scrambler-inverted so the 17PP modulator sees the designed carrier. LDC/BIS parity still perturbs part of each cluster.",
    laserNm: BD_LASER_NM,
    numericalAperture: 0.85,
    refractiveIndex: POLYCARBONATE_N,
    coverThicknessMm: BD_COVER_LAYER_UM / 1000,
    innerRadiusMm: 24,
    outerRadiusMm: 58,
    bytesPerSector: BYTES_PER_SECTOR,
    channelBitsPerSector: 962_136 / SECTORS_PER_CLUSTER,
    firstDataPsn: FIRST_LAYER0_PSN,
    fullSectors: SECTORS_PER_LAYER,
    eccSectors: SECTORS_PER_CLUSTER,
    preferredCarrierPeriodUm: 1.19,
    warning: null,
  },
  dvd: {
    id: "dvd",
    label: "DVD±R",
    discLabel: "single-layer DVD+R or DVD-R (about 4.7 GB)",
    standard: "ECMA-267 (DVD-ROM SL), ECMA-349 (DVD+R) and ECMA-359 (DVD-R): 0.74 µm pitch, 133.3 nm channel bit",
    trackPitchUm: 0.74,
    trackPitchToleranceUm: 0.03,
    channelBitNm: DVD_CHANNEL_BIT_NM,
    minRunT: 3,
    maxRunT: 11,
    syncMaxRunT: 14,
    modulation: "EFM+ / 8-to-16 (RLL 2,10; sync up to 14T)",
    channelControl:
      "User bytes are DVD-scrambled-inverted (ECMA-267 §17) so EFM+ sees the carrier. PI/PO parity and the 32-bit sync codes still disturb the grating.",
    laserNm: 650,
    numericalAperture: 0.6,
    refractiveIndex: 1.55,
    coverThicknessMm: 0.6,
    innerRadiusMm: 24,
    outerRadiusMm: 58,
    bytesPerSector: BYTES_PER_SECTOR,
    channelBitsPerSector: DVD_CHANNEL_BITS_PER_SECTOR,
    firstDataPsn: 0x030000,
    // Replaced at load with the largest cluster-aligned count whose spiral stays inside r = 58 mm.
    // The conventional DVD-5 count is DVD_NOMINAL_SECTORS; this Archimedean model puts that count
    // a few hundredths of a millimetre past the ECMA-267 116 mm data-zone diameter.
    fullSectors: 0,
    eccSectors: 16,
    preferredCarrierPeriodUm: preferredPeriod(3, 11, DVD_CHANNEL_BIT_NM, 0),
    warning: DVD_WARNING,
  },
  cd: {
    id: "cd",
    label: "CD-R",
    discLabel: "CD-R Mode 1 (about 74 minutes at 1.20 m/s, lower quality)",
    standard: "ECMA-130 / Red Book / Yellow Book Mode 1 (CD-R geometry matches; Orange Book recordable)",
    trackPitchUm: 1.6,
    trackPitchToleranceUm: 0.1,
    channelBitNm: CD_CHANNEL_BIT_NM,
    minRunT: 3,
    maxRunT: 11,
    syncMaxRunT: 11,
    modulation: "EFM 8-to-14 plus 3 merging bits (RLL 2,10)",
    channelControl:
      "Phase-1 only: bytes are chosen so EFM would draw the grating, but the drive's CIRC interleave and merging-bit DSV choices perturb it. This is the least controllable of the three media.",
    laserNm: 780,
    numericalAperture: 0.45,
    refractiveIndex: 1.55,
    coverThicknessMm: 1.2,
    innerRadiusMm: 25,
    outerRadiusMm: 58,
    bytesPerSector: BYTES_PER_SECTOR,
    channelBitsPerSector: CD_CHANNEL_BITS_PER_SECTOR,
    firstDataPsn: 0,
    // Filled below once the spiral is known: largest cluster-aligned sector count inside r ≤ 58 mm.
    fullSectors: 0,
    eccSectors: 1,
    preferredCarrierPeriodUm: preferredPeriod(3, 11, CD_CHANNEL_BIT_NM, 0),
    warning: CD_WARNING,
  },
};

const geometryCache = new Map<MediaId, BluRayTrackGeometry>();

/** Spiral used to place sectors. BD-R returns the shared geometry the rest of the encoder already uses. */
export function geometryFor(id: MediaId): BluRayTrackGeometry {
  if (id === "bd") return BD_GEOMETRY;
  const cached = geometryCache.get(id);
  if (cached) return cached;
  const profile = MEDIA[id];
  const geometry = new BluRayTrackGeometry({
    innerRadiusMm: profile.innerRadiusMm,
    trackPitchUm: profile.trackPitchUm,
    channelBitLengthNm: profile.channelBitNm,
    channelBitsPerSector: profile.channelBitsPerSector,
    firstPsn: profile.firstDataPsn,
  });
  geometryCache.set(id, geometry);
  return geometry;
}

function sectorsInside(id: MediaId): number {
  const profile = MEDIA[id];
  const geometry = geometryFor(id);
  const arc = geometry.arcLengthAtRadius(profile.outerRadiusMm);
  const raw = Math.floor(arc / geometry.sectorLengthMm);
  return raw - (raw % SECTORS_PER_CLUSTER);
}

// Capacity is whatever still fits in the published data zone. CD uses the 1.20 m/s reference velocity.
MEDIA.dvd.fullSectors = sectorsInside("dvd");
MEDIA.cd.fullSectors = sectorsInside("cd");

export function parseMediaId(value: string | undefined): MediaId {
  const id = (value ?? "bd").toLowerCase();
  if (id === "bd" || id === "bd-r" || id === "bdr" || id === "bluray" || id === "blu-ray") return "bd";
  if (id === "dvd" || id === "dvd+r" || id === "dvd-r" || id === "dvdr") return "dvd";
  if (id === "cd" || id === "cd-r" || id === "cdr") return "cd";
  throw new Error(`--media must be bd, dvd or cd (got ${value})`);
}

export function getMedia(id: MediaId): MediaProfile {
  return MEDIA[id];
}

export function fullDiscClusters(id: MediaId = "bd"): number {
  if (id === "bd") return CLUSTERS_PER_LAYER;
  return Math.floor(MEDIA[id].fullSectors / SECTORS_PER_CLUSTER);
}

export function minPeriodUm(profile: MediaProfile): number {
  return (2 * profile.minRunT * profile.channelBitNm) / 1000;
}

export function maxPeriodUm(profile: MediaProfile): number {
  return (2 * profile.maxRunT * profile.channelBitNm) / 1000;
}

/**
 * How many equal mark/space run lengths put 450–650 nm inside a 25°–55°
 * viewing cone. Zero means that cone only sees infrared or a track-pitch veil.
 */
export function visibleRunCount(profile: MediaProfile): number {
  const bitUm = profile.channelBitNm / 1000;
  let count = 0;
  for (let t = profile.minRunT; t <= profile.maxRunT; t++) {
    const periodUm = 2 * t * bitUm;
    let hits = false;
    for (let deg = 25; deg <= 55; deg++) {
      const lambdaNm = periodUm * 1000 * Math.sin((deg * Math.PI) / 180);
      if (lambdaNm >= 450 && lambdaNm <= 650) hits = true;
    }
    if (hits) count++;
  }
  return count;
}

export interface MediaQuality {
  profile: MediaProfile;
  minPeriodUm: number;
  maxPeriodUm: number;
  minMarkUm: number;
  tracksPerMm: number;
  glareEscapingFraction: number;
  tirFraction: number;
  firstEscapeIncidenceDeg: number | null;
  visibleRuns: number;
  warning: string | null;
}

export function mediaQuality(id: MediaId): MediaQuality {
  const profile = MEDIA[id];
  const budget = trackOrderBudget(profile.trackPitchUm, profile.refractiveIndex);
  return {
    profile,
    minPeriodUm: minPeriodUm(profile),
    maxPeriodUm: maxPeriodUm(profile),
    minMarkUm: (profile.minRunT * profile.channelBitNm) / 1000,
    tracksPerMm: 1000 / profile.trackPitchUm,
    glareEscapingFraction: budget.escapingFraction,
    tirFraction: budget.tirFraction,
    firstEscapeIncidenceDeg: budget.firstEscapeIncidenceDeg,
    visibleRuns: visibleRunCount(profile),
    warning: profile.warning,
  };
}

/** One-line banner. Empty for BD-R. */
export function mediaWarningLine(id: MediaId): string | null {
  return MEDIA[id].warning;
}
