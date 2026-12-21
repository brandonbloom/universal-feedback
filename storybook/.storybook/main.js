import { prepare } from "./prepare.js";

prepare();

export default {
  framework: "@storybook/html-vite",
  stories: ["../*.stories.js"],
  staticDirs: [{ from: "../.fixtures", to: "/samples" }],
};
