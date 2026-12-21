# iOS app

**Alpha · iOS 17 or later.** Write feedback, attach a photo or file and save a draft on your device. You can also [capture a Safari tab](safari.html).

## Start a draft

1. Tap **New feedback**. Write a message or tap **Choose photo** or **Choose file**.
2. Enter an optional title. On supported devices, Apple Intelligence can suggest one from your message on the device. Edit it, clear it to leave the title out or send it as shown. Unchanged suggestions are marked as generated in the report.
3. Check the attachments in the draft. You can preview images, expand text previews up to 4 KiB and tap **Remove** to exclude a file.

Check filenames, contents and embedded metadata such as photo locations. The app collects no diagnostics and sends selected files unchanged. Choose up to 16 nonempty files totaling at most 16 MiB.

## Save or send

**Save draft** keeps an editable copy on this device. **Cancel** discards changes since your last save. **Save bundle…** exports an unencrypted [bundle](bundle.html) to Files. Neither action needs a receiver.

For the private household test, tap **Use Fulbloom household**, then **Sign in to Fulbloom**. Use your own household email and the one-time code. The app remembers the destination for new drafts. **Use another destination** clears that preference. Sign out from the feedback library. Sign in with the original account to retry a partially sent report.

The household relay stores the message and files in the cloud until the Mac retrieves them. **Sent** confirms cloud delivery even when the Mac is offline. The collector records a stable account identifier. The relay schedules its copy for deletion 24 hours after the Mac verifies delivery. Local copies remain.

For a custom destination, enter a trusted test receiver’s HTTPS address, such as `https://feedback.example`. Leave out credentials, paths and queries. Tap **Send** and keep the app open during transfer. The app saves the report and locks its contents and destination before it contacts the receiver. **Sent** means the receiver confirmed the report and every file.

**Send checks** warns you before sending if the message mentions a screenshot, recording or attachment that appears to be missing. Tap **Cancel** to return to the draft or **Send Anyway** to send it as written.

## Find and retry reports

Tap a report in the **Feedback** list to open it. If delivery was interrupted, tap **Retry delivery** to recover the receipt or resume unfinished files. Retries use the same report. **Copy to new draft** gives you an editable copy with a new ID and a blank receiver.

## Inspect a sent report

Open a **Sent** row to see the receipt, destination, message and attachments. Tap an image to open it full screen. Pinch to zoom or use the zoom buttons, drag to pan and tap **Fit** to reset. Tap **Done** to return to the report.

Tap **Save file…** under any attachment to save its original bytes to Files. Image viewing and file export also work in drafts and interrupted reports. Both use the local copy and work offline. A saved file includes its original metadata and may sync through your chosen Files provider.

The app keeps local copies, including attachments, in protected storage excluded from backup. Swipe a report and tap **Delete** to remove the local copy and its retry information. Copies at the receiver and bundles you exported to Files remain intact.
