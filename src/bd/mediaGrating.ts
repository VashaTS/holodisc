/**
 * Grating carriers for DVD±R (EFM+) and CD-R (EFM). BD-R keeps the verified
 * 17PP library in `gratingSolver.ts`; this module only adds the other two
 * so the Blu-ray path stays bit-identical.
 */
import type { BytePattern } from "./channel";
import { modulateEfm } from "./efm";
import { modulateEfmPlus } from "./efmPlus";
import {
  darkFieldCarrier,
  solveGratingCell,
  type CarrierProfile,
  type GratingCell,
  type GratingCellRequest,
} from "./gratingSolver";
import { getMedia, minPeriodUm, type MediaId, type MediaProfile } from "./media";
import { diffractOrder, spectrumToCieXyzSrgb, transitionsToUm } from "./optics";

interface WaveStats {
  dominantRun: number;
  purity: number;
  transitionDensity: number;
  minRun: number;
  maxRun: number;
  rllOk: boolean;
  meanRunT: number;
  transitions: number[];
  channelBits: number;
}

function waveStats(channelBits: Uint8Array, minRun: number, maxRun: number): WaveStats {
  const transitions: number[] = [];
  let level = 0;
  let ones = 0;
  for (let i = 0; i < channelBits.length; i++) {
    if (channelBits[i]) {
      level ^= 1;
      transitions.push(i);
      ones++;
    }
  }
  const runs: number[] = [];
  for (let i = 1; i < transitions.length; i++) runs.push(transitions[i] - transitions[i - 1]);
  const counts = new Array<number>(Math.max(maxRun + 2, 12)).fill(0);
  for (const run of runs) counts[Math.min(run, counts.length - 1)]++;
  let dominant = minRun;
  for (let t = minRun; t <= maxRun; t++) if ((counts[t] ?? 0) > (counts[dominant] ?? 0)) dominant = t;
  const total = runs.length;
  const mean = total ? runs.reduce((a, b) => a + b, 0) / total : 0;
  return {
    dominantRun: dominant,
    purity: total ? (counts[dominant] ?? 0) / total : 0,
    transitionDensity: channelBits.length ? ones / channelBits.length : 0,
    minRun: runs.length ? Math.min(...runs) : 0,
    maxRun: runs.length ? Math.max(...runs) : 0,
    rllOk: runs.length > 0 && runs.every((run) => run >= minRun && run <= maxRun),
    meanRunT: mean,
    transitions,
    channelBits: channelBits.length,
  };
}

function modulate(bytes: number[], profile: MediaProfile): Uint8Array {
  if (profile.id === "dvd") return modulateEfmPlus(bytes).channelBits;
  if (profile.id === "cd") return modulateEfm(bytes).channelBits;
  throw new Error(`mediaGrating does not modulate ${profile.id}`);
}

function profileOf(id: string, label: string, bytes: number[], profile: MediaProfile, withSpectrum: boolean): CarrierProfile | null {
  const channel = modulate(repeat(bytes, 48), profile);
  const wave = waveStats(channel, profile.minRunT, profile.maxRunT);
  // EFM inserts 3 merging bits per byte, so a CD carrier cannot be as pure as EFM+ or 17PP.
  const purityFloor = profile.id === "cd" ? 0.65 : 0.9;
  if (!wave.rllOk || wave.purity < purityFloor) return null;
  const periodUm = (2 * wave.dominantRun * profile.channelBitNm) / 1000;
  const lenUm = (wave.channelBits * profile.channelBitNm) / 1000;
  const spectrum = withSpectrum
    ? spectrumToCieXyzSrgb(transitionsToUm(wave.transitions, profile.channelBitNm), lenUm, {
        fractionSamples: 16,
        n: profile.refractiveIndex,
      })
    : null;
  const escapeEstimate = Math.min(1, Math.max(0, (periodUm * 1000 - 400) / 300));
  return {
    id,
    label,
    bytes,
    periodUm,
    dominantRun: wave.dominantRun,
    purity: wave.purity,
    transitionDensity: wave.transitionDensity,
    escapingFraction: spectrum ? spectrum.escapingFraction : escapeEstimate,
    tirFraction: spectrum ? spectrum.tirFraction : 1 - escapeEstimate,
    hex: spectrum ? spectrum.hex : "#000000",
    preset: true,
  };
}

function repeat(bytes: number[], count: number): number[] {
  const out = new Array<number>(count);
  for (let i = 0; i < count; i++) out[i] = bytes[i % bytes.length];
  return out;
}

const libraryCache = new Map<MediaId, CarrierProfile[]>();

/** High-purity repeated-byte gratings for DVD or CD, shortest period first. */
export function mediaCarrierLibrary(id: MediaId): CarrierProfile[] {
  if (id === "bd") throw new Error("BD-R carriers live in gratingSolver.carrierLibrary");
  const cached = libraryCache.get(id);
  if (cached) return cached;
  const profile = getMedia(id);
  const found: CarrierProfile[] = [];
  for (let byte = 0; byte < 256; byte++) {
    const carrier = profileOf(`b${byte.toString(16).padStart(2, "0")}`, `0x${byte.toString(16).toUpperCase().padStart(2, "0")}`, [byte], profile, false);
    if (carrier) found.push(carrier);
  }
  found.sort((a, b) => a.periodUm - b.periodUm || b.purity - a.purity);
  if (found.length === 0) throw new Error(`no legal ${profile.label} grating carriers`);
  libraryCache.set(id, found);
  return found;
}

function withSpectrum(carrier: CarrierProfile, profile: MediaProfile): CarrierProfile {
  if (carrier.hex !== "#000000") return carrier;
  const painted = profileOf(carrier.id, carrier.label, carrier.bytes, profile, true);
  return painted ?? carrier;
}

export function mediaDarkCarrier(id: MediaId): CarrierProfile {
  const profile = getMedia(id);
  const library = mediaCarrierLibrary(id);
  // Shortest clean period: closest to a TIR dark field on a coarse groove.
  return withSpectrum(library[0], profile);
}

export function mediaBrightCarrier(id: MediaId): CarrierProfile {
  const profile = getMedia(id);
  const library = mediaCarrierLibrary(id);
  let best = library[0];
  for (const carrier of library) {
    if (carrier.periodUm * carrier.purity > best.periodUm * best.purity) best = carrier;
  }
  return withSpectrum(best, profile);
}

/** Calibration rings: a spread of clean periods, shaped like the BD preset list. */
export function mediaPresetPatterns(id: MediaId): BytePattern[] {
  const library = mediaCarrierLibrary(id);
  const picks: CarrierProfile[] = [];
  const steps = Math.min(6, library.length);
  for (let i = 0; i < steps; i++) {
    const index = Math.round((i * (library.length - 1)) / Math.max(steps - 1, 1));
    const carrier = library[index];
    if (!picks.some((pick) => pick.bytes[0] === carrier.bytes[0] && pick.periodUm === carrier.periodUm)) picks.push(carrier);
  }
  return picks.map((carrier) => ({
    id: carrier.id,
    label: carrier.label,
    bytes: carrier.bytes,
    referenceDominantRun: Math.min(8, Math.max(2, carrier.dominantRun)) as BytePattern["referenceDominantRun"],
    referenceDensity: carrier.purity,
    referenceMetric: "transition density",
    role: `${getMedia(id).label} ${carrier.dominantRun}T grating`,
  }));
}

export function solveMediaGrating(request: GratingCellRequest, id: MediaId = "bd"): GratingCell {
  if (id === "bd") return solveGratingCell(request);
  const profile = getMedia(id);
  const filler = mediaDarkCarrier(id);
  if (request.dark || request.brilliance <= 0) {
    return { carrier: filler, filler, duty: 0, periodErrorUm: 0, plusOneAngleDeg: null };
  }
  const library = mediaCarrierLibrary(id);
  let best = library[0];
  let bestScore = Infinity;
  for (const carrier of library) {
    const score = Math.abs(carrier.periodUm - request.targetPeriodUm) / Math.max(request.targetPeriodUm, minPeriodUm(profile));
    if (score < bestScore) {
      bestScore = score;
      best = carrier;
    }
  }
  const carrier = withSpectrum(best, profile);
  const order = diffractOrder([0, 0], 0.55, profile.trackPitchUm, carrier.periodUm, 0, 0, 1, profile.refractiveIndex);
  return {
    carrier,
    filler: filler.id === carrier.id ? carrier : filler,
    duty: Math.min(1, Math.max(0, request.brilliance)),
    periodErrorUm: carrier.periodUm - request.targetPeriodUm,
    plusOneAngleDeg: order.polarDeg,
  };
}

/** BD dark-field helper re-exported so callers can stay on one import. */
export { darkFieldCarrier };
