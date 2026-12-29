# Changelog

All notable changes to **CineAniPlex** will be documented in this file.

## [1.1.9+22] - 2026-12-29

### Changed
- Migrated application package/bundle ID across **all platforms** (Android, iOS, macOS, tvOS, Linux, LG webOS, Samsung Tizen, scripts, tests, and CI) to **`com.xarion.cineaniplex`**.
- Synced version numbers across `pubspec.yaml`, `webos/meta/appinfo.json`, `tizen/tizen-manifest.xml`, and `web-integration/apps-page/cineaniplex-apps-manifest.json`.
- Updated GitHub Actions release pipeline to support automatic version bumps and real release artifact attachment.

### Added
- `scripts/bump_version.py` helper to increment semver and Android build number on every update.

## [1.1.8+21] - 2026-12-29

### Changed
- Completed full rebrand to **CineAniPlex** across Flutter, Android, iOS, tvOS, macOS, Linux, Windows, webOS, Tizen, packages, installers, and documentation.
- Updated official domain references to `https://www.cineaniplex.my.id` and `https://www.cineaniplex.my.id/apps`.
- Migrated repository, badges, and release download links to GitHub (`DaffaAgradhyasto/CineAniPlex`).
- Added full 9-platform download matrix matching Windows, Android, Android TV, macOS, Linux, iOS, LG webOS, Samsung Tizen, and Apple TV tvOS.

### Added
- Standard open-source repository documentation (`CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`, `CHANGELOG.md`).
- Structured GitHub issue and pull request templates.
- GitHub Actions release workflow (`.github/workflows/release.yml`) for publishing signed checksums and tagged releases.
- Drop-in `web-integration/apps-page/` kit for `https://www.cineaniplex.my.id/apps`.
