#!/usr/bin/env bash
# Regenerates the synthetic images used by verify_cloudinary_image_hygiene.ts.
# Requires ImageMagick (convert), ExifTool and Python with pillow-heif (HEIC:
# ImageMagick can usually read it but not write it). Every value is fake.
set -euo pipefail
cd "$(dirname "$0")"

S=MOLISEIS-SENTINEL
tags=(
  -overwrite_original
  -GPSLatitude=41.5603 -GPSLatitudeRef=N -GPSLongitude=14.6684 -GPSLongitudeRef=E
  -GPSAltitude=700 -GPSAltitudeRef=0
  "-Artist=$S artist" "-Copyright=$S copyright" "-ImageDescription=$S description"
  "-Make=$S make" "-Model=$S model" "-SerialNumber=$S serial"
  "-OwnerName=$S owner" "-UserComment=$S comment"
  "-DateTimeOriginal=1999:12:31 23:59:58" "-CreateDate=1999:12:31 23:59:58"
  "-XMP-dc:Creator=$S creator" "-XMP-dc:Description=$S xmp description"
  "-XMP-photoshop:City=$S city"
)

convert -size 800x600 gradient:navy-orange -quality 85 jpeg_small.jpg
convert -size 2600x1800 gradient:darkgreen-yellow -quality 60 jpeg_large.jpg
# Stored landscape 300x200, Orientation 6: shown as portrait 200x300.
convert -size 300x200 xc:white -fill red -draw "rectangle 0,0 149,99" -quality 90 jpeg_orientation.jpg
convert -size 640x480 gradient:purple-cyan png_meta.png
convert -size 640x480 gradient:maroon-pink -quality 80 webp_meta.webp
convert -size 640x480 gradient:teal-gold -colors 64 gif_meta.gif
python3 -c '
import pillow_heif
from PIL import Image
pillow_heif.register_heif_opener()
Image.linear_gradient("L").resize((640, 480)).convert("RGB").save("heic_meta.heic", quality=80)
'

for f in jpeg_small.jpg jpeg_large.jpg jpeg_orientation.jpg webp_meta.webp; do
  exiftool -q "${tags[@]}" "-IPTC:By-line=$S byline" "$f"
done
exiftool -q "${tags[@]}" "-PNG:Author=$S png author" png_meta.png
exiftool -q "${tags[@]}" "-IPTC:By-line=$S byline" heic_meta.heic
# GIF holds no EXIF: XMP and a comment only.
exiftool -q -overwrite_original "-Comment=$S gif comment" \
  "-XMP-dc:Creator=$S creator" "-XMP-dc:Description=$S xmp description" \
  "-XMP-photoshop:City=$S city" "-XMP-tiff:Make=$S make" "-XMP-tiff:Model=$S model" \
  -XMP-exif:GPSLatitude=41.5603N -XMP-exif:GPSLongitude=14.6684E \
  "-XMP-exif:DateTimeOriginal=1999:12:31 23:59:58" gif_meta.gif
exiftool -q -overwrite_original -Orientation=6 -n jpeg_orientation.jpg
