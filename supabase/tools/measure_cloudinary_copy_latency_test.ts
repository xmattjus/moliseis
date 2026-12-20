import { assertEquals } from "jsr:@std/assert@1";

import { stats } from "./measure_cloudinary_copy_latency.ts";

Deno.test("stats report nearest-rank percentiles", () => {
  assertEquals(stats([400, 100, 300, 200]), {
    n: 4,
    min_ms: 100,
    p50_ms: 200,
    p95_ms: 400,
    max_ms: 400,
  });
  assertEquals(stats([]).p95_ms, null);
});
