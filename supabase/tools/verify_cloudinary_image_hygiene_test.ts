import { assertEquals } from "jsr:@std/assert@1";

import {
  exifTool,
  personalMetadataTags,
  visualSize,
} from "./verify_cloudinary_image_hygiene.ts";

// CI runs every tool test without ExifTool; these run only when it is granted.
const ignore = Deno.permissions.querySync({ name: "run", command: "exiftool" })
  .state !== "granted";
const fixtures = new URL("./fixtures/cloudinary_hygiene/", import.meta.url);
const files = [
  "jpeg_small.jpg",
  "jpeg_large.jpg",
  "jpeg_orientation.jpg",
  "png_meta.png",
  "webp_meta.webp",
];

async function stripped(file: string): Promise<Uint8Array> {
  const path = await Deno.makeTempFile({
    suffix: file.slice(file.indexOf(".")),
  });
  try {
    await Deno.copyFile(new URL(file, fixtures), path);
    const result = await new Deno.Command("exiftool", {
      args: ["-q", "-overwrite_original", "-all=", path],
    }).output();
    if (!result.success) throw new Error("exiftool strip failed");
    return await Deno.readFile(path);
  } finally {
    await Deno.remove(path);
  }
}

Deno.test({
  name: "fixtures carry sentinel, capture time and GPS metadata",
  ignore,
}, async () => {
  for (const file of files) {
    const tags = personalMetadataTags(
      await exifTool(await Deno.readFile(new URL(file, fixtures))),
    );
    assertEquals(tags.some((tag) => tag.includes("GPS")), true, file);
    assertEquals(tags.some((tag) => tag.endsWith(":Artist")), true, file);
    assertEquals(
      tags.some((tag) => tag.endsWith(":DateTimeOriginal")),
      true,
      file,
    );
  }
});

Deno.test({
  name: "a fully stripped copy reports no personal metadata",
  ignore,
}, async () => {
  for (const file of files) {
    assertEquals(
      personalMetadataTags(await exifTool(await stripped(file))),
      [],
      file,
    );
  }
});

Deno.test(
  { name: "visual size applies a remaining EXIF orientation", ignore },
  async () => {
    const oriented = await exifTool(
      await Deno.readFile(new URL("jpeg_orientation.jpg", fixtures)),
    );
    assertEquals(visualSize(oriented), { width: 200, height: 300 });
    // Stripping the tag without rotating the pixels shows the wrong orientation.
    assertEquals(
      visualSize(await exifTool(await stripped("jpeg_orientation.jpg"))),
      { width: 300, height: 200 },
    );
  },
);
