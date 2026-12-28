// @vitest-environment node
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

describe("static GTFS generator contract", () => {
  it("does not add a wall-clock field that turns unchanged data into a refresh diff", () => {
    const source = readFileSync(resolve(__dirname, "build-gtfs.mjs"), "utf8");

    expect(source).toContain("const out = { lines };");
    expect(source).not.toContain("generatedAt: new Date()");
  });
});

describe("GTFS platform direction provenance", () => {
  it("requires a consistent explicit child-platform suffix instead of guessing direction_id", () => {
    const result = execFileSync(process.execPath, ["--input-type=module", "-e", `
      import assert from "node:assert/strict";
      import { platformDirection } from "./scripts/gtfs-platform-direction.mjs";
      assert.equal(platformDirection(["G05S", "E01S"]), "S");
      assert.equal(platformDirection(["M23N", "G05N"]), "N");
      for (const ids of [[], ["G05S"], ["G05", "E01"], ["G05N", "E01S"], ["G05X", "E01X"]]) {
        assert.throws(() => platformDirection(ids));
      }
      console.log("verified");
    `], { cwd: resolve(__dirname, ".."), encoding: "utf8" });
    expect(result.trim()).toBe("verified");
    const generator = readFileSync(resolve(__dirname, "build-gtfs.mjs"), "utf8");
    expect(generator).toContain("directionTowardEnd: platformDirection(tripStops[tripId].map(stop => stop.stopId))");
  });

  it("ships the verified E/J/Z southbound representative order", () => {
    const { lines } = JSON.parse(readFileSync(resolve(__dirname, "../public/gtfsData.json"), "utf8"));
    for (const route of ["E", "J", "Z"]) {
      expect(lines[route].directionTowardEnd).toBe("S");
      expect(lines[route].stops[0].id).toBe("G05");
      expect(lines[route].stops.at(-1).id).toBe(route === "E" ? "E01" : "M23");
    }
  });
});

describe("scheduled station discovery", () => {
  it("keeps the pinned feed's branch calls separate from map geometry", () => {
    const { lines, stationCatalog } = JSON.parse(readFileSync(resolve(__dirname, "../public/gtfsData.json"), "utf8"));
    expect(stationCatalog.version).toBe(1);
    type Parent = { id: string; name: string; lat: number; lng: number; routeDays: Record<string, number> };
    const parents: Parent[] = stationCatalog.stations;
    expect(new Set(parents.map(p => p.id)).size).toBe(parents.length);
    for (const p of parents) {
      expect(p.name.trim()).toBeTruthy();
      expect(p.lat >= 40 && p.lat <= 41 && p.lng >= -75 && p.lng <= -73).toBe(true);
      expect(Object.keys(p.routeDays).length).toBeGreaterThan(0);
      for (const [route, mask] of Object.entries(p.routeDays)) {
        expect(lines[route]).toBeDefined();
        expect(Number.isInteger(mask) && mask >= 0 && mask <= 127).toBe(true);
      }
    }
    if (stationCatalog.feedVersion === "20261028-fall-2026-pick-with-long-term-supplements") {
      expect(parents).toHaveLength(496);
      expect(parents.flatMap(p => Object.keys(p.routeDays))).toHaveLength(938);
      const geometry = new Set(Object.keys(lines).flatMap(k => lines[k].stops.map((s: Parent) => s.id)));
      const missing = parents.filter(p => !geometry.has(p.id));
      expect(missing.map(p => p.id)).toEqual(["241","242","243","244","245","246","247","A63","A64","A65","R42","R43","R44","R45"]);
      for (const p of missing) {
        expect(p.routeDays).toEqual(p.id.startsWith("A") ? { A: 127 } : p.id.startsWith("R") ? { R: 127 } : { "2": 127, "5": 31 });
      }
      for (const name of ["104 St", "111 St", "Church Av", "77 St", "86 St"]) {
        expect(parents.filter(p => p.name === name).length).toBeGreaterThan(1);
      }
      expect(parents.find(p => p.id === "A61")?.routeDays.H).toBeUndefined();
      expect(parents.find(p => p.id === "H15")?.routeDays.A).toBe(31);
    }
  });
});

it("reads stop times by header and rejects ambiguous or unsupported input", async () => {
  const { stopTimeReader } = await import("./station-catalog.mjs");
  for (const [header, row] of [
    ["trip_id,stop_id,arrival_time,stop_sequence", "T,A65N,10:00:00,2"],
    ["arrival_time,stop_sequence,stop_id,trip_id", "10:00:00,2,A65N,T"],
  ]) {
    expect(stopTimeReader(header)(row)).toEqual({ tripId: "T", sid: "A65N", seq: 2 });
    expect(() => stopTimeReader(header)('"T",A65N,10:00:00,2')).toThrow();
    expect(() => stopTimeReader(header)("T,A65N")).toThrow();
  }
  expect(() => stopTimeReader("trip_id,stop_id,stop_id,stop_sequence")).toThrow();
  expect(() => stopTimeReader("trip_id,stop_sequence")).toThrow();
});
