// A synthetic WebP with the ICC profile that Chromium browsers write, a public
// profile, an XMP packet of ExifTool, and the variants that the tests need. In
// code, because CI cannot read the fixtures.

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

/**
 * `profiles/sRGB-v2-micro.icc` of Compact ICC Profiles, released under CC0, at
 * https://github.com/saucecontrol/Compact-ICC-Profiles commit bdd84663.
 */
export const compactProfile = Uint8Array.from(
  atob(
    "AAAByGxjbXMCEAAAbW50clJHQiBYWVogB+IAAwAUAAkADgAdYWNzcE1TRlQAAAAAc2F3c2N0cm" +
      "wAAAAAAAAAAAAAAAAAAPbWAAEAAAAA0y1oYW5knZEAPUCAsD1AdCyBnqUijgAAAAAAAAAAAAAA" +
      "AAAAAAAAAAAAAAAAAAAAAAAAAAAJZGVzYwAAAPAAAABfY3BydAAAAQwAAAAMd3RwdAAAARgAAA" +
      "AUclhZWgAAASwAAAAUZ1hZWgAAAUAAAAAUYlhZWgAAAVQAAAAUclRSQwAAAWgAAABgZ1RSQwAA" +
      "AWgAAABgYlRSQwAAAWgAAABgZGVzYwAAAAAAAAAFdVJHQgAAAAAAAAAAAAAAAHRleHQAAAAAQ0" +
      "MwAFhZWiAAAAAAAADzVAABAAAAARbJWFlaIAAAAAAAAG+gAAA48gAAA49YWVogAAAAAAAAYpYA" +
      "ALeJAAAY2lhZWiAAAAAAAAAkoAAAD4UAALbEY3VydgAAAAAAAAAqAAAAfAD4AZwCdQODBMkGTg" +
      "gSChgMYg70Ec8U9hhqHC4gQySsKWoufjPrObM/1kZXTTZUdlwXZB1shnVWfo2ILJI2nKunjLLb" +
      "vpnKx9dl5Hfx+f//",
  ),
  (character) => character.charCodeAt(0),
);

/**
 * The same file with the size of its description, the last byte of the first
 * entry of the tag table, changed from 95 to 28. This is the only difference of
 * the profile that a stored copy had, and no stored image was used to make it.
 */
export const shortenedCompactProfile = compactProfile.with(143, 28);

/** The profile of Chromium with one text replaced by another of the same length. */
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

/** The IPTC code of a picture in which AI took part. */
export const digitalSource =
  "http://cv.iptc.org/newscodes/digitalsourcetype/compositeWithTrainedAlgorithmicMedia";

/**
 * The packet that this version of ExifTool writes in an image without metadata:
 *
 *   exiftool -all= -XMP-iptcExt:DigitalSourceType=<digitalSource> -o new.jpg old.jpg
 *   exiftool -b -XMP new.jpg
 */
export function xmpPacket(version = "13.55"): Uint8Array<ArrayBuffer> {
  return encode(
    `<?xpacket begin='\uFEFF' id='W5M0MpCehiHzreSzNTczkc9d'?>
<x:xmpmeta xmlns:x='adobe:ns:meta/' x:xmptk='Image::ExifTool ${version}'>
<rdf:RDF xmlns:rdf='http://www.w3.org/1999/02/22-rdf-syntax-ns#'>

 <rdf:Description rdf:about=''
  xmlns:Iptc4xmpExt='http://iptc.org/std/Iptc4xmpExt/2008-02-29/'>
  <Iptc4xmpExt:DigitalSourceType>${digitalSource}</Iptc4xmpExt:DigitalSourceType>
 </rdf:Description>
</rdf:RDF>
</x:xmpmeta>
${`${" ".repeat(100)}\n`.repeat(24)}<?xpacket end='w'?>`,
  );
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
