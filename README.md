# MetaStrip

A small native macOS app that removes EXIF, GPS, IPTC, XMP, comments, and other metadata from image files. It creates new `_clean` copies and never changes the originals.

## Use

1. Launch MetaStrip and drop one folder onto the window, or click **Choose Folder**.
2. Expand each image's **Pre-clean preview** to review metadata grouped by location, camera, dates, authorship, editing history, and technical namespace.
3. Optionally enter an **Author** and **Copyright** value to apply to every cleaned copy.
4. Click **Remove Metadata**. Results are written to a new `MetaStrip Output` folder by default.
5. Expand the **Post-clean verification** log to review removed and intentionally added fields and confirm that structural image properties were retained.

MetaStrip compares the source and cleaned output rather than assuming that a write succeeded. Pixel dimensions, color model, bit depth, color profile, orientation, density, and animation timing are treated as structural properties and excluded from the privacy-removal list.

Launching MetaStrip without a file or folder displays these instructions in the app. A folder can also be supplied from Terminal:

```sh
open dist/MetaStrip.app --args "/path/to/images"
```

## Build

Requires macOS 14 or newer and Apple Command Line Tools.

```sh
chmod +x build-app.sh
./build-app.sh
open dist/MetaStrip.app
```

You can also run it directly during development:

```sh
swift run MetaStrip
```

Supported formats: JPEG, PNG, HEIC, TIFF, GIF, and WebP (where supported by the installed macOS ImageIO codecs).

## License

Copyright © 2026 Michael Erwin. Licensed under the [Creative Commons Attribution-ShareAlike 4.0 International License](https://creativecommons.org/licenses/by-sa/4.0/).
