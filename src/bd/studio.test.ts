import { mkdtempSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { parseIso } from "./isoWriter";
import { readFileSync } from "node:fs";
import { previewStudio, writeStudioIso } from "./studio";

describe("Windows studio session", () => {
  it("previews and encodes a DVD image from the shared pipeline", () => {
    const preview = previewStudio({ media: "dvd", views: 4, elevation: 35, clusters: 2, model: "crystal" }, 32);
    expect(preview.preview.rgba.length).toBe(32 * 32 * 4);
    expect(preview.built.plan.optical).toBe("dvd");
    expect(preview.built.plan.psnStart).toBe(0x030000);
    const dir = mkdtempSync(join(tmpdir(), "holodisc-studio-"));
    try {
      const out = join(dir, "disc.iso");
      const written = writeStudioIso({ media: "cd", views: 2, elevation: 30, clusters: 2, model: "star" }, out);
      expect(written.bytes).toBe(statSync(out).size);
      expect(parseIso(readFileSync(out)).volumeId).toBe("HOLODISC");
      expect(written.built.plan.optical).toBe("cd");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
