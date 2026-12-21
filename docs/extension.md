# Browser extension

**Prototype** · Local export only.


Build the site and load extension-build as an unpacked Manifest V3 extension in a Chromium developer profile. Open the toolbar popup on a sample page. Type a note or explicitly capture the visible tab, review the pixels, then save a local .ufb file. The only declared permission is activeTab. This experiment does not inspect page history or deliver anything over the network. Closing the popup discards drafts.

## Planned workflow

Preview the selected tab capture, mask sensitive regions and choose a receiver before sending. Test the installed toolbar action on an unmodified site. If capture fails, preserve the note and allow text-only export.
