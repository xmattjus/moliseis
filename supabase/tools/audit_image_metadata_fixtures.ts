// A synthetic WebP with the ICC profile that Chromium browsers write, and the
// variants that the tests need. In code, because CI cannot read the fixtures.

/**
 * A teal canvas with a gold square, by Chromium 159.0.8154.112 of Playwright:
 *
 *   const canvas = document.createElement("canvas");
 *   canvas.width = 64; canvas.height = 48;
 *   const context = canvas.getContext("2d", { colorSpace: "srgb" });
 *   context.fillStyle = "teal"; context.fillRect(0, 0, 64, 48);
 *   context.fillStyle = "gold"; context.fillRect(8, 8, 20, 20);
 *   canvas.toDataURL("image/webp", 0.8);
 */
export const canvasWebp = Uint8Array.from(
  atob(
    "UklGRo4CAABXRUJQVlA4WAoAAAAgAAAAPwAALwAASUNDUMgBAAAAAAHIAAAAAAQwAABtbnRyUk" +
      "dCIFhZWiAH4AABAAEAAAAAAABhY3NwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAA9tYA" +
      "AQAAAADTLQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
      "AAAAlkZXNjAAAA8AAAACRyWFlaAAABFAAAABRnWFlaAAABKAAAABRiWFlaAAABPAAAABR3dHB0" +
      "AAABUAAAABRyVFJDAAABZAAAAChnVFJDAAABZAAAAChiVFJDAAABZAAAAChjcHJ0AAABjAAAAD" +
      "xtbHVjAAAAAAAAAAEAAAAMZW5VUwAAAAgAAAAcAHMAUgBHAEJYWVogAAAAAAAAb6IAADj1AAAD" +
      "kFhZWiAAAAAAAABimQAAt4UAABjaWFlaIAAAAAAAACSgAAAPhAAAts9YWVogAAAAAAAA9tYAAQ" +
      "AAAADTLXBhcmEAAAAAAAQAAAACZmYAAPKnAAANWQAAE9AAAApbAAAAAAAAAABtbHVjAAAAAAAA" +
      "AAEAAAAMZW5VUwAAACAAAAAcAEcAbwBvAGcAbABlACAASQBuAGMALgAgADIAMAAxADZWUDggoA" +
      "AAADAGAJ0BKkAAMAA+bTKVRyQjIiEqqACADYljAM0JADQAMr/3EDeIP0zAmmXG5m28uxqktcYT" +
      "PmT7oHAA/t0P/+8b//eA3/+9PYxtF2//uj/0Yf/jSP+NIuW77vOnb6Hv/L12YuXx3/wIl90WVU" +
      "hhxRXoGf/mB15Q8/zZb/8D4voD31/6XOXjnXPECnRqirfOvJL1yk8/sPEDnkseKWRwAAA=",
  ),
  (character) => character.charCodeAt(0),
);

type Chunk = [name: string, data: Uint8Array];
const encode = (text: string) => new TextEncoder().encode(text);
const concat = (...parts: Uint8Array[]) =>
  new Uint8Array(parts.flatMap((part) => [...part]));
const uint32 = (value: number) =>
  new Uint8Array(new Uint32Array([value]).buffer);

function chunksOf(webp: Uint8Array): Chunk[] {
  const chunks: Chunk[] = [];
  const view = new DataView(webp.buffer);
  for (let at = 12; at < webp.length;) {
    const size = view.getUint32(at + 4, true);
    chunks.push([
      new TextDecoder().decode(webp.slice(at, at + 4)),
      webp.slice(at + 8, at + 8 + size),
    ]);
    at += 8 + size + size % 2;
  }
  return chunks;
}

/** The profile inside `canvasWebp`. */
export const chromiumProfile = chunksOf(canvasWebp)
  .find(([name]) => name === "ICCP")![1];

/** The same profile with one text replaced by another of the same length. */
export function withProfileText(from: string, to: string): Uint8Array {
  const profile = chromiumProfile.slice();
  // Its texts are UTF-16, big endian.
  const wide = (text: string) => [...encode(text)].flatMap((byte) => [0, byte]);
  const at = profile.findIndex((_, index) =>
    wide(from).every((byte, offset) => profile[index + offset] === byte)
  );
  if (at < 0 || from.length !== to.length) throw new Error("No such text");
  profile.set(wide(to), at);
  return profile;
}

/** `canvasWebp` with these profiles, in order, and these chunks at the end. */
export function webpWith(
  profiles: Uint8Array[],
  extra: Chunk[] = [],
): Uint8Array {
  const [header, , ...pixels] = chunksOf(canvasWebp);
  const [first, ...others] = profiles.map((data): Chunk => ["ICCP", data]);
  const body = concat(
    ...[header, ...(first ? [first] : []), ...pixels, ...others, ...extra]
      .flatMap(([name, data]) => [
        encode(name),
        uint32(data.length),
        data,
        new Uint8Array(data.length % 2),
      ]),
  );
  return concat(encode("RIFF"), uint32(body.length + 4), encode("WEBP"), body);
}

/** EXIF with one tag, of a type whose values are bytes. */
export function exifChunk(tag: number, type: 2 | 7, data: Uint8Array): Chunk {
  return [
    "EXIF",
    concat(
      encode("II*\0"),
      uint32(8),
      new Uint8Array([1, 0, tag & 0xff, tag >> 8, type, 0]),
      uint32(data.length),
      uint32(26),
      uint32(0),
      data,
    ),
  ];
}
