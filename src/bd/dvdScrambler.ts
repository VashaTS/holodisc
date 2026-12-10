/**
 * DVD main-data scrambler (ECMA-267 §17).
 *
 * A 15-bit register is preset from Table 3. The scrambling byte is r7..r0.
 * Each byte is followed by eight shifts: feedback = r14 XOR r10, inserted at
 * r0 (US 5,917,914 describes the same circuit). XOR is its own inverse, so
 * the same keystream turns a designed carrier into the user bytes the drive
 * will scramble back to that carrier.
 *
 * The preset repeats every 16 sectors: it is bits b7..b4 of the sector ID.
 * LBA 0 of a burned image is physical sector 0x030000, the start of the
 * ECMA-267 data zone.
 */
export const DVD_DATA_ZONE_PSN = 0x030000;

/** Table 3 initial values, index = bits b7..b4 of the sector ID. */
export const DVD_SCRAMBLER_SEED = [
  0x0001, 0x5500, 0x0002, 0x2a00, 0x0004, 0x5400, 0x0008, 0x2800, 0x0010, 0x5000, 0x0020, 0x2001, 0x0040, 0x4002, 0x0080,
  0x0005,
] as const;

export function dvdScramblerPreset(psn: number): number {
  return (psn >>> 4) & 0xf;
}

const keyCache = new Map<number, Uint8Array>();

/** 2048-byte keystream for one preset. */
export function dvdScramblerKey(preset: number): Uint8Array {
  const index = preset & 0xf;
  const cached = keyCache.get(index);
  if (cached) return cached;
  const key = new Uint8Array(2048);
  let reg: number = DVD_SCRAMBLER_SEED[index];
  for (let i = 0; i < 2048; i++) {
    key[i] = reg & 0xff;
    for (let bit = 0; bit < 8; bit++) {
      const feedback = ((reg >> 14) ^ (reg >> 10)) & 1;
      reg = ((reg << 1) | feedback) & 0x7fff;
    }
  }
  keyCache.set(index, key);
  return key;
}

/** XOR `targetScrambled` (the bytes EFM+ should see) into user-data bytes at `out`. */
export function invertDvdScramblerInto(targetScrambled: Uint8Array, lba: number, out: Uint8Array, offset: number): void {
  const key = dvdScramblerKey(dvdScramblerPreset(DVD_DATA_ZONE_PSN + lba));
  const n = Math.min(targetScrambled.length, key.length);
  for (let i = 0; i < n; i++) out[offset + i] = targetScrambled[i] ^ key[i];
}

export function applyDvdScrambler(userData: Uint8Array, lba: number): Uint8Array {
  const out = new Uint8Array(userData.length);
  invertDvdScramblerInto(userData, lba, out, 0);
  return out;
}
