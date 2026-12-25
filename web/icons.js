/** @module icons */
const paths = {
  attach: "m17 9.2-7 7a4.4 4.4 0 0 1-6.2-6.2l7.5-7.5a3 3 0 0 1 4.2 4.2l-7.4 7.4a1.5 1.5 0 0 1-2.1-2.1l6.8-6.8",
  camera: "M2.5 7.2a1.7 1.7 0 0 1 1.7-1.7h1.6L7.2 3.5h5.6l1.4 2h1.6a1.7 1.7 0 0 1 1.7 1.7v7.1a1.7 1.7 0 0 1-1.7 1.7H4.2a1.7 1.7 0 0 1-1.7-1.7zM13 10.5a3 3 0 1 1-6 0 3 3 0 0 1 6 0",
  annotate: "M17.5 9V5.2a1.7 1.7 0 0 0-1.7-1.7H4.2a1.7 1.7 0 0 0-1.7 1.7v7.6a1.7 1.7 0 0 0 1.7 1.7H7M9.5 8.5l7.5 3-3.2 1.3-1.3 3.2z",
  plus: "M10 4v12M4 10h12",
  close: "m5 5 10 10M15 5 5 15",
  compose: "M9 4H5a1.5 1.5 0 0 0-1.5 1.5V15A1.5 1.5 0 0 0 5 16.5h9.5A1.5 1.5 0 0 0 16 15v-4M14.6 3.4a1.4 1.4 0 0 1 2 2L10 12l-2.7.7L8 10z",
  trash: "M4 6h12M8 6V4h4v2M5.5 6l.7 10.5h7.6L14.5 6M8.5 9v4.5M11.5 9v4.5",
  down: "m5 7.5 5 5 5-5",
  back: "m12.5 5-5 5 5 5",
  lock: "M4.5 9h11v7.5h-11zM7 9V6.3a3 3 0 0 1 6 0V9",
  globe: "M2.5 10a7.5 7.5 0 1 0 15 0 7.5 7.5 0 1 0-15 0M2.5 10h15M10 2.5c-4.4 4.2-4.4 10.8 0 15 4.4-4.2 4.4-10.8 0-15",
  info: "M2.5 10a7.5 7.5 0 1 0 15 0 7.5 7.5 0 1 0-15 0M10 9.2v4.3M10 6.4v.1",
  warning: "M10 3 1.8 17h16.4zM10 8v4M10 14.4v.1",
  history: "M3 10a7 7 0 1 0 2.2-5.1L3 7M3 3v4h4M10 6v4.3l2.8 1.7",
  quote: "M3 5h14M3 10h14M3 15h8",
  file: "M5 2.5h6.5L15.5 6.5v11H5zM11.5 2.5v4h4",
  sparkle: "M8.5 4 10 8.5l4.5 1.5-4.5 1.5L8.5 16 7 11.5 2.5 10 7 8.5zM15.5 2.5v4M13.5 4.5h4",
  send: "M17.5 2.5 2.5 9l6 2.5 2.5 6zM8.5 11.5l9-9",
  mail: "M2.5 4.5h15v11h-15zM2.5 5l7.5 6 7.5-6",
  retry: "M17 10a7 7 0 1 1-2.2-5.1L17 7M17 3v4h-4",
};

/** Markup for a decorative icon in the current text color. The button beside it needs a name. */
export const icon = (name, size = 18) => `<svg class="icon" aria-hidden="true" width="${size}" height="${size}"
  viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"
  stroke-linejoin="round"><path d="${name === "more" ? "M4.5 10v.1M10 10v.1M15.5 10v.1" : paths[name]}"${
  name === "more" ? ' stroke-width="2.6"' : ""}/></svg>`;
