import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { inflateSync } from "node:zlib";
import test from "node:test";

const asset = (path) => new URL(path, import.meta.url);
const readText = (path) => readFileSync(asset(path), "utf8");

function sourceFiles(directory) {
  return readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    const path = `${directory}/${entry.name}`;
    if (entry.isDirectory()) return sourceFiles(path);
    return /\.(?:tsx|ts)$/.test(entry.name) ? [path] : [];
  });
}

function paeth(left, above, upperLeft) {
  const estimate = left + above - upperLeft;
  const leftDistance = Math.abs(estimate - left);
  const aboveDistance = Math.abs(estimate - above);
  const upperLeftDistance = Math.abs(estimate - upperLeft);
  if (leftDistance <= aboveDistance && leftDistance <= upperLeftDistance) return left;
  if (aboveDistance <= upperLeftDistance) return above;
  return upperLeft;
}

function readRgbaPng(path) {
  const png = readFileSync(asset(path));
  assert.deepEqual([...png.subarray(0, 8)], [137, 80, 78, 71, 13, 10, 26, 10], `${path} is a PNG`);

  let width;
  let height;
  let bitDepth;
  let colorType;
  let interlace;
  const compressed = [];
  for (let offset = 8; offset < png.length;) {
    const length = png.readUInt32BE(offset);
    const type = png.toString("ascii", offset + 4, offset + 8);
    const data = png.subarray(offset + 8, offset + 8 + length);
    if (type === "IHDR") {
      width = data.readUInt32BE(0);
      height = data.readUInt32BE(4);
      bitDepth = data[8];
      colorType = data[9];
      interlace = data[12];
    } else if (type === "IDAT") {
      compressed.push(data);
    } else if (type === "IEND") {
      break;
    }
    offset += length + 12;
  }

  assert.equal(bitDepth, 8, `${path} uses 8-bit channels`);
  assert.ok(colorType === 2 || colorType === 6, `${path} uses RGB or RGBA pixels`);
  assert.equal(interlace, 0, `${path} is not interlaced`);

  const channels = colorType === 6 ? 4 : 3;
  const stride = width * channels;
  const scanlines = inflateSync(Buffer.concat(compressed));
  const pixels = Buffer.alloc(height * stride);
  let sourceOffset = 0;
  for (let y = 0; y < height; y += 1) {
    const filter = scanlines[sourceOffset++];
    const rowOffset = y * stride;
    for (let x = 0; x < stride; x += 1) {
      const raw = scanlines[sourceOffset++];
      const left = x >= channels ? pixels[rowOffset + x - channels] : 0;
      const above = y > 0 ? pixels[rowOffset - stride + x] : 0;
      const upperLeft = y > 0 && x >= channels ? pixels[rowOffset - stride + x - channels] : 0;
      let predictor;
      switch (filter) {
        case 0: predictor = 0; break;
        case 1: predictor = left; break;
        case 2: predictor = above; break;
        case 3: predictor = Math.floor((left + above) / 2); break;
        case 4: predictor = paeth(left, above, upperLeft); break;
        default: assert.fail(`${path} has unsupported PNG filter ${filter}`);
      }
      pixels[rowOffset + x] = (raw + predictor) & 0xff;
    }
  }
  if (channels === 4) return { width, height, pixels };
  const rgba = Buffer.alloc(width * height * 4);
  for (let index = 0; index < width * height; index += 1) {
    pixels.copy(rgba, index * 4, index * 3, index * 3 + 3);
    rgba[index * 4 + 3] = 255;
  }
  return { width, height, pixels: rgba };
}

function rowBands(image, xStart, xEnd, predicate) {
  const bands = [];
  let current = null;
  for (let y = 0; y < image.height; y += 1) {
    let minX = image.width;
    let maxX = -1;
    for (let x = xStart; x < xEnd; x += 1) {
      const offset = (y * image.width + x) * 4;
      if (predicate(...image.pixels.subarray(offset, offset + 4), x, y)) {
        minX = Math.min(minX, x);
        maxX = Math.max(maxX, x);
      }
    }
    if (maxX < 0) {
      current = null;
      continue;
    }
    if (!current || current.end !== y) {
      current = { start: y, end: y + 1, minX, maxX };
      bands.push(current);
    } else {
      current.end = y + 1;
      current.minX = Math.min(current.minX, minX);
      current.maxX = Math.max(current.maxX, maxX);
    }
  }
  return bands.map(({ start, end, minX, maxX }) => ({
    center: (minX + maxX) / 2,
    verticalCenter: (start + end - 1) / 2,
    minX,
    maxX,
  }));
}

function pixelBounds(image, box, predicate) {
  let minX = image.width;
  let maxX = -1;
  for (let y = box.yStart; y < box.yEnd; y += 1) {
    for (let x = box.xStart; x < box.xEnd; x += 1) {
      const offset = (y * image.width + x) * 4;
      if (predicate(...image.pixels.subarray(offset, offset + 4))) {
        minX = Math.min(minX, x);
        maxX = Math.max(maxX, x);
      }
    }
  }
  assert.ok(maxX >= minX, "the expected logo artwork is present");
  return { center: (minX + maxX) / 2, minX, maxX };
}

function assertCentersAlign(signature, rule, label) {
  assert.ok(
    Math.abs(signature.center - rule.center) <= 2,
    `${label}: signature center ${signature.center} differs from underline center ${rule.center}`,
  );
}

test("standalone web and iOS signature assets center the stroke over the underline", () => {
  const webBytes = readFileSync(asset("../public/cosign-icon.png"));
  const iosBytes = readFileSync(asset("../../ios/Cosign/Assets.xcassets/CosignMark.imageset/cosign-icon.png"));
  assert.deepEqual(iosBytes, webBytes, "web and iOS use the same centered mark");

  const image = readRgbaPng("../public/cosign-icon.png");
  const [signature, rule] = rowBands(image, 0, image.width, (r, g, b, a) => a > 0);
  assertCentersAlign(signature, rule, "standalone mark");
});

test("web and iOS wordmarks share centered signature artwork and matching optical offsets", () => {
  const webBytes = readFileSync(asset("../public/cosign-wordmark-aligned.png"));
  const iosBytes = readFileSync(asset("../../ios/Cosign/Assets.xcassets/CosignWordmark.imageset/cosign-wordmark.png"));
  assert.deepEqual(iosBytes, webBytes, "web and iOS use the same optically aligned wordmark asset");

  const image = readRgbaPng("../public/cosign-wordmark-aligned.png");
  const [signature, rule] = rowBands(image, 0, 550, (r, g, b, a) => a > 0);
  assertCentersAlign(signature, rule, "wordmark signature");

  let minX = image.width;
  let maxX = -1;
  for (let y = 0; y < image.height; y += 1) {
    for (let x = 0; x < image.width; x += 1) {
      if (image.pixels[(y * image.width + x) * 4 + 3] > 0) {
        minX = Math.min(minX, x);
        maxX = Math.max(maxX, x);
      }
    }
  }
  const opticalOffset = (image.width / 2 - (minX + maxX) / 2) / image.width;
  const swiftOffset = Number(readText("../../ios/Cosign/Sources/CosignTheme.swift")
    .match(/wordmarkOpticalCenterOffset:\s*CGFloat\s*=\s*([0-9.]+)/)?.[1]);
  const cssOffsetPercent = Number(readText("../src/app/globals.css")
    .match(/\.role-choice__wordmark,[\s\S]*?transform:\s*translateX\(([0-9.]+)%\)/)?.[1]);
  assert.ok(Number.isFinite(swiftOffset) && Number.isFinite(cssOffsetPercent), "both platforms declare a wordmark offset");
  assert.ok(Math.abs(opticalOffset - swiftOffset) < 0.0001, "iOS offsets the full wordmark to center its visible artwork");
  assert.ok(Math.abs(opticalOffset - cssOffsetPercent / 100) < 0.0001, "web uses the same optical wordmark offset as iOS");
});

test("web wordmarks use a transparent raster with the N lowered and shared by iOS", () => {
  const source = readRgbaPng("../public/cosign-wordmark.png");
  const aligned = readRgbaPng("../public/cosign-wordmark-aligned.png");
  assert.deepEqual([aligned.width, aligned.height], [2100, 540], "the raster keeps the original wordmark dimensions");
  assert.deepEqual(
    aligned.pixels.subarray(0, 4),
    Buffer.from([0, 0, 0, 0]),
    "the aligned artwork keeps a transparent canvas",
  );
  assert.equal(
    readFileSync(asset("../../ios/Cosign/Assets.xcassets/CosignWordmark.imageset/cosign-wordmark.png")).compare(
      readFileSync(asset("../public/cosign-wordmark-aligned.png")),
    ),
    0,
    "iOS uses the same aligned raster artwork",
  );

  const originalMarkBands = rowBands(source, 0, 550, (r, g, b, a) => a > 0);
  const alignedMarkBands = rowBands(aligned, 0, 550, (r, g, b, a) => a > 0);
  assert.equal(originalMarkBands.length, 2, "the source mark has a signature and underline");
  assert.equal(alignedMarkBands.length, 2, "the raster mark has a signature and underline");
  const symbolOffset = alignedMarkBands[0].verticalCenter - originalMarkBands[0].verticalCenter;
  assert.equal(symbolOffset, 20, "the N symbol is lowered by the approved raster correction");
  assert.equal(alignedMarkBands[1].verticalCenter - originalMarkBands[1].verticalCenter, 0,
    "the underline stays at its original baseline");
  assert.equal(
    (alignedMarkBands[0].verticalCenter - alignedMarkBands[1].verticalCenter)
      - (originalMarkBands[0].verticalCenter - originalMarkBands[1].verticalCenter),
    20,
    "the N sits 20 raster pixels lower relative to the underline",
  );
  const rowBytes = aligned.width * 4;
  for (let y = 0; y < aligned.height; y += 1) {
    const textStart = y * rowBytes + 550 * 4;
    const textEnd = (y + 1) * rowBytes;
    assert.equal(Buffer.compare(
      aligned.pixels.subarray(textStart, textEnd),
      source.pixels.subarray(textStart, textEnd),
    ), 0, "the raster correction leaves the lettering unchanged");
  }

  const responsiveWidths = [160, 142, 136, 126, 120, 108, 98, 94];
  for (const width of responsiveWidths) {
    const cssPixelShift = symbolOffset * width / 2100;
    assert.ok(cssPixelShift >= 0.8 && cssPixelShift <= 1.6,
      `the optical correction remains proportional at ${width}px (got ${cssPixelShift.toFixed(2)}px)`);
  }

  const globalCss = readText("../src/app/globals.css");
  assert.match(globalCss, /img\[src="\/cosign-wordmark-aligned\.png"\]\s*\{\s*display:\s*block;\s*height:\s*auto;/,
    "shared header and app wordmarks avoid inline-image baseline gaps");
  assert.match(globalCss, /@media \(max-width: 760px\)[\s\S]*?\.wordmark\s*\{\s*width:\s*120px;/,
    "the shared header keeps an explicit compact breakpoint");
  assert.match(globalCss, /body:has\(\.site-header--public\)[\s\S]*?\.site-header--public \.wordmark\s*\{\s*width:\s*142px;/,
    "public pages size the wordmark for desktop headers");
  assert.match(globalCss, /@media \(max-width: 760px\)[\s\S]*?body:has\(\.site-header--public\)[\s\S]*?\.site-header--public \.wordmark\s*\{\s*width:\s*126px;/,
    "public pages keep the same correction in mobile headers");

  const logoSourcePattern = /(?:src|href)=["'](\/cosign-wordmark[^"']+)["']/g;
  for (const file of sourceFiles(new URL("../src", import.meta.url).pathname)) {
    const source = readFileSync(file, "utf8");
    assert.doesNotMatch(source, /cosign-wordmark-aligned\.svg/, `${file} does not reference the removed SVG wordmark`);
    for (const [, logoSource] of source.matchAll(logoSourcePattern)) {
      assert.equal(logoSource, "/cosign-wordmark-aligned.png", `${file} uses the shared aligned wordmark`);
    }
  }
});

test("mobile onboarding aligns Back and the wordmark to opposite header edges", () => {
  const setupCss = readText("../src/components/onboarding/setup-steps.module.css");
  const phoneRules = setupCss.match(/@media \(max-width: 480px\) \{([\s\S]*?)\n\}/)?.[1] ?? "";
  assert.match(phoneRules, /grid-template-columns:\s*minmax\(0,\s*1fr\)\s+98px/,
    "mobile setup reserves a fixed logo column");
  assert.match(phoneRules, /\.brand-business__back\)\s*\{\s*justify-self:\s*start;/,
    "the back action stays in the left header cell");
  assert.match(phoneRules, /\.brand-business__wordmark\)\s*\{\s*grid-column:\s*2;\s*justify-self:\s*end;/,
    "the wordmark aligns to the far edge opposite Back");
});

test("iOS app icon is 1024x1024 opaque and centers its mark cleanly", () => {
  const image = readRgbaPng("../../ios/Cosign/Assets.xcassets/AppIcon.appiconset/CosignAppIcon.png");
  assert.equal(image.width, 1024, "iOS app icon must be 1024px wide");
  assert.equal(image.height, 1024, "iOS app icon must be 1024px tall");
  const mark = pixelBounds(image, { xStart: 120, xEnd: 904, yStart: 120, yEnd: 904 },
    (r, g, b, a) => a > 200 && r > 170 && g > 150 && b > 190);
  assert.ok(Math.abs(mark.center - 512) < 40, `mark should be horizontally centered (center=${mark.center})`);
});
