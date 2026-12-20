import { compose } from "./web/client.js";
import { archive } from "./web/archive.js";

const $ = (selector) => document.querySelector(selector);
let image;
$("#capture").onclick = async () => {
  try {
    if (image) {
      image = undefined;
      $("img").removeAttribute("src");
    } else {
      const url = await chrome.tabs.captureVisibleTab(undefined, {
        format: "png",
      });
      const blob = await (await fetch(url)).blob();
      image = {
        profile: "screenshot",
        file: new File([blob], "screenshot.png", { type: "image/png" }),
      };
      $("img").src = url;
    }
    $("img").hidden = !image;
    $("#capture").textContent = image
      ? "Remove screenshot"
      : "Capture visible tab";
  } catch {
    $("output").textContent = "Unable to capture this tab.";
  }
};
$("#save").onclick = async () => {
  try {
    const bundle = await compose({
      message: $("textarea").value,
      files: image ? [image] : [],
    });
    const link = document.createElement("a");
    link.href = URL.createObjectURL(await archive(bundle));
    link.download = "feedback.ufb";
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
    $("output").textContent = "Download requested.";
  } catch (err) {
    $("output").textContent = err.message;
  }
};
