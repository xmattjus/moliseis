import { assert, assertEquals, assertThrows } from "jsr:@std/assert@1";
import {
  type EventiMoliseEvent,
  parseEventsTodayPayload,
} from "./eventimolise.ts";
import { prepareEvent, zonedDateTimeToIso } from "./import_logic.ts";

function event(overrides: Partial<EventiMoliseEvent> = {}): EventiMoliseEvent {
  return {
    id: 18008,
    title: "Eventi Estivi a Bagnoli del Trigno",
    time: "18:30",
    endTime: "22:00",
    date: "2026-08-14",
    endDate: "2026-08-30",
    location: "Bagnoli del Trigno",
    locations: ["Bagnoli del Trigno"],
    categories: ["Altro", "Cibo"],
    organizers: [],
    url:
      "https://eventimolise.it/event/bagnoli-del-trigno/altro/eventi-estivi-a-bagnoli-del-trigno/",
    image: "https://eventimolise.it/wp-content/uploads/2026/07/example.png",
    ...overrides,
  };
}

Deno.test("converts Europe/Rome summer and winter local times to UTC", () => {
  assertEquals(
    zonedDateTimeToIso("2026-08-20", "17:00"),
    "2026-08-20T15:00:00.000Z",
  );
  assertEquals(
    zonedDateTimeToIso("2026-12-20", "17:00"),
    "2026-12-20T16:00:00.000Z",
  );
});

Deno.test("multiple locations use the reviewer fallback", () => {
  const prepared = prepareEvent(event({
    locations: ["Bologna", "Monterenzio"],
  }));

  assertEquals(prepared.city, "EventiMolise");
  assert(prepared.internalNotes.includes("multiple source locations"));
});

Deno.test("name and city reach the submission composed (NFC) and within their limits", () => {
  const prepared = prepareEvent(event({
    title: " Citta\u0300 in festa ",
    locations: ["Forli\u0300 del Sannio", "Forl\u00ec del Sannio"],
  }));
  assertEquals(prepared.name, "Citt\u00e0 in festa");
  assertEquals(prepared.city, "Forl\u00ec del Sannio");

  const oversized = prepareEvent(event({
    title: "n".repeat(151),
    locations: ["c".repeat(101)],
  }));
  assertEquals(oversized.name.length, 150);
  assertEquals(oversized.city, "EventiMolise");
  assertEquals(
    prepareEvent(event({ title: " ", locations: [" "] })).name,
    "EventiMolise",
  );
});

Deno.test("a source end that is not after the start is omitted with a warning", () => {
  for (const endDate of ["2026-08-14", "2026-08-13"]) {
    const prepared = prepareEvent(event({
      date: "2026-08-14",
      time: "23:30",
      endDate,
      endTime: "23:30",
    }));

    assertEquals(prepared.startDate, "2026-08-14T21:30:00.000Z");
    assertEquals(prepared.endDate, null);
    assert(prepared.internalNotes.includes("end_date omitted"));
  }
});

Deno.test("a source end that is missing or cannot be read counts as none", () => {
  for (
    const [end_date, end_time] of [
      ["2026-02-30", "22:00"],
      ["30/08/2026", "22:00"],
      ["2026-08-30", "25:99"],
      ["2026-08-30", null],
      [null, "22:00"],
    ]
  ) {
    const { events } = parseEventsTodayPayload({
      success: true,
      date: "2026-08-14",
      count: 1,
      events: [{ ...event(), end_date, end_time }],
    }, "2026-08-14");
    assertEquals(events.length, 1);
    const prepared = prepareEvent(events[0]);
    assertEquals(prepared.startDate, "2026-08-14T16:30:00.000Z");
    assertEquals(prepared.endDate, null);
    assertEquals(prepared.internalNotes.includes("Warning"), false);
  }
});

Deno.test("real midnight and incomplete final source time remain timed", () => {
  const prepared = prepareEvent(event({
    date: "2026-10-25",
    time: "00:00",
    endDate: "2026-10-26",
    endTime: null,
  }));
  assertEquals(prepared.allDay, false);
  assertEquals(prepared.startDate, "2026-10-24T22:00:00.000Z");
  assertEquals(prepared.endDate, null);
});

Deno.test("different strong IDs remain distinct despite semantic listing duplicates", () => {
  const first = prepareEvent(event({ id: 18008 }));
  const second = prepareEvent(event({ id: 18009 }));
  assertEquals(first.provider, "eventimolise");
  assertEquals(first.occurrenceKey, null);
  assertEquals(first.externalId, "18008");
  assertEquals(second.externalId, "18009");
  assertEquals([first.name, first.city], [second.name, second.city]);
  assertEquals(first.startDate, second.startDate);
});

Deno.test("adapter rejects invalid Gregorian start before Date can normalize it", () => {
  assertThrows(() => prepareEvent(event({ date: "2026-02-30" })));
  assertThrows(() => prepareEvent(event({ time: "24:30" })));
});
