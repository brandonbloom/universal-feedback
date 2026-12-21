/** @module annotations */
import { version } from "./routes.js";

const schema = `https://brandonbloom.github.io/universal-feedback/spec/${version}/annotations.schema.json`;

function check(ok, field) {
  if (!ok) throw Error("Invalid annotation " + field + ".");
}

function fields(value, keys) {
  check(
    value &&
      typeof value === "object" &&
      !Array.isArray(value) &&
      Object.keys(value).every((k) => keys.includes(k)),
    "fields",
  );
}

function text(value) {
  check(
    typeof value === "string" && value.trim() && [...value].length <= 4096,
    "text",
  );
}

function browserTarget(page) {
  fields(page, ["url", "frame", "selector", "quote", "viewport"]);
  check(page.selector || page.quote || page.viewport, "page target");
  for (const key of ["frame", "selector", "quote", "url"])
    if (key in page) text(page[key]);
  if ("url" in page) {
    check(/^https?:\/\/[^/?#@\s]+(\/[^?#\s]*)?$/.test(page.url), "page URL");
    const url = new URL(page.url);
    check(!url.username && !url.password, "page URL");
  }
  if ("viewport" in page) {
    fields(page.viewport, ["width", "height", "x", "y"]);
    const { width, height, x, y } = page.viewport;
    check(
      [width, height].every(
        (n) => Number.isInteger(n) && n > 0 && n <= 1000000,
      ) &&
        Number.isFinite(x) &&
        Number.isFinite(y) &&
        x >= 0 &&
        x < width &&
        y >= 0 &&
        y < height,
      "viewport",
    );
  }
}

const timestamp = /^(?:[0-9]+ms|[0-9]+(?:\.[0-9]{1,3})?s?|(?:[0-9]{2,}:)?[0-5][0-9]:[0-5][0-9](?:\.[0-9]{1,3})?)$/;

// Compare integer milliseconds without rounding decimal seconds or changing
// the reporter's original timestamp in the exported annotation.
function milliseconds(value) {
  check(typeof value === "string" && timestamp.test(value), "time");
  let result;
  if (value.endsWith("ms")) {
    result = Number(value.slice(0, -2));
  } else {
    const [clock, fraction = ""] = value.replace(/s$/, "").split(".");
    const seconds = clock
      .split(":")
      .reduce((total, part) => total * 60 + Number(part), 0);
    result = seconds * 1000 + Number(fraction.padEnd(3, "0"));
  }
  check(Number.isSafeInteger(result), "time");
  return result;
}

function mediaTarget(type, region, time) {
  const kind = type.split("/")[0];
  check(["audio", "video", "image"].includes(kind), "media type");
  if (region !== undefined) {
    fields(region, ["x", "y", "width", "height"]);
    const { x, y, width, height } = region;
    check(
      kind !== "audio" &&
        [x, y].every((n) => Number.isFinite(n) && n >= 0 && n < 1),
      "point",
    );
    if ("width" in region || "height" in region)
      check(
        [width, height].every((n) => Number.isFinite(n) && n > 0) &&
          x + width <= 1 &&
          y + height <= 1,
        "rectangle",
      );
  }
  if (time !== undefined) {
    fields(time, ["start", "end"]);
    check(kind !== "image", "time");
    const start = milliseconds(time.start);
    if ("end" in time) check(milliseconds(time.end) > start, "time");
  }
}

/** Resolve reviewed file selections to the IDs assigned by the builder. */
export function annotationFile(entries, files, artifacts) {
  check(entries.length > 0 && entries.length <= 256, "count");
  const comments = entries.map(({ file, ...input }) => {
    fields(input, ["comment", "page", "region", "time"]);
    text(input.comment);
    if ("page" in input) browserTarget(input.page);
    const item = { id: crypto.randomUUID(), ...input };
    if (file !== undefined) {
      const index = files.findIndex((f) => f.file === file);
      check(
        index >= 0 && !files.slice(index + 1).some((f) => f.file === file),
        "file reference",
      );
      const artifact = artifacts[index];
      mediaTarget(artifact.mediaType, input.region, input.time);
      item.artifactId = artifact.id;
    } else
      check(input.page && !("region" in input) && !("time" in input), "target");
    return item;
  });
  return new File(
    [JSON.stringify({ $schema: schema, comments })],
    "annotations.json",
    { type: "application/json" },
  );
}
