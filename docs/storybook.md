# Review web screens with Storybook

Use Node 24 and npm from the repository root.

```sh
npm --prefix storybook ci
npm --prefix storybook start
```

Open [Storybook](http://127.0.0.1:6006/) and choose a story under **Feedback**. Try sending a sample note from the web composer, checking a draft in Bundle Studio, or masking a sample screenshot in the extension popup. The shared Chrome and Safari popup includes light and dark variants. The composer and Studio use their production light styles. Restart Storybook after editing the app sources to refresh the copied modules.

Each story loads production UI in a fresh frame. The receiver runs in memory, screen capture uses a drawing, tab lookup uses a sample address and draft storage is disabled. **Save bundle** still downloads a file. Use synthetic data. The previews exercise the UI and do not verify browser permission prompts or a live receiver.

## Review images

Install the repository's Python development dependencies and Playwright Chromium. Set `CHROMIUM` to use a local executable. Run the browser checks after building the static previews.

```sh
npm --prefix storybook run build
python3 storybook/test.py
```

Add `--record` to the Python command to regenerate the five review images under `storybook/Snapshots`. Review the images before committing with Git LFS. Use the same browser and platform for comparisons because font rendering varies.

Pull requests affecting Storybook or its app sources build the previews. Full CI also exercises all eight stories in Chromium. The Storybook build stays local to the checkout.
