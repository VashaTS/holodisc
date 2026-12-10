/**
 * CD EFM (ECMA-130 Annex D and Annex E): 8 data bits → 14 channel bits, with
 * 3 merging bits chosen to keep RLL(2,10) and a small digital sum.
 *
 * Channel bit 1 is a pit/land transition (NRZI), matching the 17PP model.
 * This is the modulation a drive applies after CIRC. CIRC itself is not
 * inverted here — see the CD media profile's channelControl note.
 */
import { EFM_14 } from "./modulationTables";

const SYNC = "100000000001000000000010";

function wordBits(code: number, width: number): number[] {
  const out = new Array<number>(width);
  for (let i = 0; i < width; i++) out[i] = (code >> (width - 1 - i)) & 1;
  return out;
}

function junctionOk(zerosSoFar: number, seq: readonly number[]): boolean {
  // A one has already been written (the sync header, or the previous symbol),
  // so a following one needs 2–10 zeros even when the previous symbol ended on that one.
  let zeros = zerosSoFar;
  for (const bit of seq) {
    if (bit) {
      if (zeros < 2 || zeros > 10) return false;
      zeros = 0;
    } else {
      zeros++;
      if (zeros > 10) return false;
    }
  }
  return true;
}

function containsSync(recent: readonly number[], seq: readonly number[]): boolean {
  const all = recent.concat(seq);
  const window = SYNC.length;
  if (all.length < window) return false;
  for (let i = Math.max(0, recent.length - window + 1); i + window <= all.length; i++) {
    let match = true;
    for (let k = 0; k < window; k++) {
      if (String(all[i + k]) !== SYNC[k]) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

function previewDsv(level: number, dsv: number, seq: readonly number[]): { abs: number; transition: boolean } {
  let transition = false;
  for (const bit of seq) {
    if (bit) {
      level ^= 1;
      transition = true;
    }
    dsv += level ? 1 : -1;
  }
  return { abs: Math.abs(dsv), transition };
}

export interface EfmModulation {
  /** NRZ channel bits: 1 = transition. */
  channelBits: Uint8Array;
  mergingBits: number;
}

/**
 * Modulate data bytes the way Annex E picks merging bits: legal candidates
 * are 000, 001, 010 and 100; the one with the smallest |DSV| wins, and a tie
 * prefers a merging pattern that contains a transition.
 *
 * `initialZeros` is the number of channel zeros already pending after the
 * previous 1. A CD sync header ends in `10`, so the default is 1.
 */
export function modulateEfm(bytes: ArrayLike<number>, initialZeros = 1): EfmModulation {
  const bits: number[] = [];
  const recent: number[] = [];
  let zeros = initialZeros;
  let level = 0;
  let dsv = 0;
  let mergingBits = 0;
  for (let i = 0; i < bytes.length; i++) {
    const word = wordBits(EFM_14[bytes[i] & 255], 14);
    let best: number[] | null = null;
    let bestScore = Infinity;
    let bestTransition = false;
    for (const candidate of [0b000, 0b001, 0b010, 0b100]) {
      const merge = [(candidate >> 2) & 1, (candidate >> 1) & 1, candidate & 1];
      const seq = merge.concat(word);
      if (!junctionOk(zeros, seq) || containsSync(recent, seq)) continue;
      const score = previewDsv(level, dsv, seq);
      const better = score.abs < bestScore || (score.abs === bestScore && score.transition && !bestTransition);
      if (!best || better) {
        best = seq;
        bestScore = score.abs;
        bestTransition = score.transition;
      }
    }
    const seq = best ?? [0, 0, 0, ...word];
    mergingBits += 3;
    for (const bit of seq) {
      bits.push(bit);
      recent.push(bit);
      if (recent.length > SYNC.length) recent.shift();
      if (bit) {
        level ^= 1;
        zeros = 0;
      } else zeros++;
      dsv += level ? 1 : -1;
    }
  }
  return { channelBits: Uint8Array.from(bits), mergingBits };
}
