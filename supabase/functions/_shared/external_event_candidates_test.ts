import { assertEquals } from "jsr:@std/assert@1";
import { normalizeDedupText } from "./external_event_candidates.ts";

Deno.test("source text compares without width, case or spacing differences", () => {
  assertEquals(
    normalizeDedupText("  ＣＯＮＣＥＲＴＯ\n  Café "),
    "concerto café",
  );
});
