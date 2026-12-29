# CineAniPlex `/apps` Page Integration

This folder contains the drop-in download section for **https://www.cineaniplex.my.id/apps**, covering all 9 supported platforms and linking directly to **GitHub Releases**:

- `cineaniplex-apps-manifest.json` — single source of truth for version and download URLs
- `AppsPage.tsx` — ready-to-use React / Next.js / Vinext component

## How to deploy to `www.cineaniplex.my.id/apps`

1. Copy `cineaniplex-apps-manifest.json` and `AppsPage.tsx` into your website repository's `app/apps/` directory (rename `AppsPage.tsx` to `page.tsx` or import it inside your existing `app/apps/page.tsx`).
2. Keep the existing PWA install cards below it if desired.
3. Deploy to Cloudflare Pages / Workers as usual.

All links use `https://github.com/DaffaAgradhyasto/CineAniPlex/releases/latest/download/<filename>`, so every new GitHub Release automatically updates the website download buttons without requiring a website rebuild.
