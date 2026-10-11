# Mail design and app icon

The original layered app icon lives in `Resources/MailIcon.icon`. Open this document in Apple Icon Composer to edit the paper, envelope and fold separately. Icon Composer provides the glass, lighting and platform appearance rendering; the app does not simulate those effects with blurred rectangles.

Both Xcode targets use `MailIcon` as their primary app icon: macOS, iOS and iPadOS share the same source. Default, dark and tinted appearances can be inspected in Icon Composer. The build scripts compile the icon through Xcode automatically.

The MailBrand image sets in the Mac and mobile asset catalogs are static previews exported using Icon Composer. They appear in the sidebar and empty reading/welcome surfaces. These previews do not reproduce the live system icon lighting. Sender photos, account photos and action symbols retain their separate meanings.

Mobile starts with a dark monochrome appearance. Light and system appearance remain available in settings. Native toolbars, search and the movable iPad dock use system glass; content surfaces and the iPhone bottom status/search area use one continuous semantic background.

To export a refreshed branding preview after editing the composition:

```sh
'/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool' Resources/MailIcon.icon --export-image --output-file /private/tmp/mail-brand.png --platform iOS --rendition Default --width 1024 --height 1024 --scale 1
```

Copy the exported preview to both MailBrand image sets. Keep the layered `.icon` document as the primary app-icon source.

On mobile, the sender header expands to reveal complete From, To, CC, Reply-To and account addresses. Message bodies default to a light reading canvas for legibility of HTML with black text and no explicit background. The sun control stores the reading-mode preference separately from the app appearance. HTML retains sender-authored styling. Headers and bodies share a single vertical scroll surface.

Professional signatures use a two-column contact card inspired by a classic business signature: photo/name/title/company on the left and contact details on the right, with a fine divider and optional closing above. Both platforms preview the same native SwiftUI layout. The composer keeps the card together as an image preview; a local template marker preserved in RTF reconstructs it when reopening drafts. MIME export replaces the preview with a presentation table, validated contact links and a CID-embedded photo, plus a plain-text alternative. The internal marker is never emitted into sent HTML. Edit the card fields in Settings → Signatures; Compact and custom text signatures remain available.
