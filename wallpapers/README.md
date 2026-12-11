# Taurus 2 wallpaper catalogue

This folder contains the public, in-app catalogue manifest for Taurus 2.

## Creator requirements

Only submit work when the creator (or rights holder) has explicitly authorized Taurus 2 to host and distribute the file for free. A Steam Workshop upload alone is **not** permission for Taurus 2 redistribution. Wallpaper Engine's mobile transfer addendum is specific to its own Android companion app and does not grant Taurus 2 distribution rights.

- No AI-generated images, videos, animation, or AI-upscaled packs.
- No ripped anime episodes, game cinematics, music videos, or other copyrighted footage without written permission.
- Every item must identify its actual creator and provide a license or written permission reference.
- Creator credit must remain visible in the Taurus 2 detail view.
- Supported downloads: MP4, MOV, M4V over HTTPS.
- Keep previews representative of the actual downloadable file.
- Remove content promptly if the rights holder requests it.

## Manifest shape

Each item requires:
- `id`: stable lowercase identifier
- `title`: display title
- `creator`: creator display name
- `category`: Anime, Gaming, Nature, Abstract, or Other
- `thumbnail_url`: direct HTTPS image URL
- `video_url`: direct HTTPS MP4/MOV/M4V URL (not a webpage)
- `license`: explicit license name or "Written permission"
- `license_url`: public license/permission reference

Do not add placeholder or AI-generated entries. The catalogue intentionally starts empty until real creator-approved submissions are available.
