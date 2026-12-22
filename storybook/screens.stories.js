export default {
  title: "Feedback",
  parameters: { layout: "fullscreen" },
};

function screen(page, scheme, title) {
  return () => {
    const frame = document.createElement("iframe");
    frame.title = title;
    frame.style.cssText = `display:block;border:0;margin:auto;height:100vh;color-scheme:${scheme};width:100%`;
    if (page.startsWith("popup")) Object.assign(frame.style, { maxWidth: "540px", height: "580px" });
    frame.allow = "display-capture 'none'; camera 'none'; microphone 'none'";
    frame.src = "./samples/" + page + "#" + scheme;
    return frame;
  };
}

export const Composer = screen("composer.html", "light", "Web composer");
export const ComposerDark = screen("composer.html", "dark", "Web composer in dark mode");
export const ComposerSuggestion = screen("composer.html?suggestion", "light", "Edit a generated subject");
export const Studio = screen("app/index.html", "light", "Bundle Studio");
export const StudioDark = screen("app/index.html", "dark", "Bundle Studio in dark mode");
export const StudioDetails = screen("app/index.html?details", "light", "Answer what a site asks");
export const Popup = screen("popup.html", "light", "Extension popup");
export const PopupDark = screen("popup.html", "dark", "Dark extension popup");
export const Capture = screen("popup.html?capture", "light", "Popup with a screenshot");
export const CaptureDark = screen("popup.html?capture", "dark", "Dark popup with a screenshot");
