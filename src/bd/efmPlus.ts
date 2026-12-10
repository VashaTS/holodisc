/**
 * DVD EFM+ (ECMA-267 Annex G and §22): 8 data bits → 16 channel bits.
 *
 * Four encoder states. Bytes 0–87 may use the substitution table; bytes
 * 88–255 may switch between state 1 and state 4 when that still meets
 * RLL(2,10). The choice with the smaller |DSV| is kept. This is the
 * single-stream form of the standard's two-stream sync-frame controller:
 * it predicts the same run-length family a writer produces, without the
 * 32-bit sync codes the drive inserts every 91 bytes (those reach 14T).
 */
import { EFM_PLUS_MAIN, EFM_PLUS_SUB } from "./modulationTables";

function unpack(packed: number): { code: number; next: number } {
  return { code: packed >>> 3, next: packed & 7 };
}

function bitsOf(code: number): number[] {
  const out = new Array<number>(16);
  for (let i = 0; i < 16; i++) out[i] = (code >> (15 - i)) & 1;
  return out;
}

function joins(prev: number[] | null, next: number[]): boolean {
  if (!prev) return true;
  const seq = prev.concat(next);
  let zeros = 0;
  let seen = false;
  for (const bit of seq) {
    if (bit) {
      if (seen && (zeros < 2 || zeros > 10)) return false;
      seen = true;
      zeros = 0;
    } else zeros++;
  }
  return true;
}

function dsvOf(level: number, dsv: number, seq: readonly number[]): number {
  for (const bit of seq) {
    if (bit) level ^= 1;
    dsv += level ? 1 : -1;
  }
  return dsv;
}

export interface EfmPlusModulation {
  channelBits: Uint8Array;
  /** Encoder state after the last byte (1..4). */
  state: number;
}

export function modulateEfmPlus(bytes: ArrayLike<number>, initialState = 1): EfmPlusModulation {
  const bits: number[] = [];
  let state = initialState;
  let level = 0;
  let dsv = 0;
  let prev: number[] | null = null;
  for (let i = 0; i < bytes.length; i++) {
    const byte = bytes[i] & 255;
    const options = [unpack(EFM_PLUS_MAIN[byte * 4 + (state - 1)])];
    if (byte <= 87) options.push(unpack(EFM_PLUS_SUB[byte * 4 + (state - 1)]));
    else if (state === 1 || state === 4) {
      const alt = state === 1 ? 4 : 1;
      options.push(unpack(EFM_PLUS_MAIN[byte * 4 + (alt - 1)]));
    }
    let best = options[0];
    let bestBits = bitsOf(best.code);
    let bestScore = Infinity;
    let found = false;
    for (const option of options) {
      const seq = bitsOf(option.code);
      if (!joins(prev, seq)) continue;
      const score = Math.abs(dsvOf(level, dsv, seq));
      if (!found || score < bestScore) {
        found = true;
        best = option;
        bestBits = seq;
        bestScore = score;
      }
    }
    for (const bit of bestBits) {
      bits.push(bit);
      if (bit) level ^= 1;
      dsv += level ? 1 : -1;
    }
    prev = bestBits;
    state = best.next;
  }
  return { channelBits: Uint8Array.from(bits), state };
}
