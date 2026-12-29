# Contributing to CineAniPlex

Thank you for your interest in contributing to **CineAniPlex**.

## Ways to Contribute

- **Report bugs** using the [Bug Report](https://github.com/DaffaAgradhyasto/CineAniPlex/issues/new?template=bug_report.yml) template.
- **Suggest features** using the [Feature Request](https://github.com/DaffaAgradhyasto/CineAniPlex/issues/new?template=feature_request.yml) template.
- **Submit pull requests** for bug fixes, performance improvements, UI refinements, or platform support.

## Getting Started

1. Fork this repository and clone with submodules:
   ```bash
   git clone --recurse-submodules https://github.com/DaffaAgradhyasto/CineAniPlex.git
   cd CineAniPlex
   ```
2. Copy the example server configuration if needed:
   ```bash
   cp lib/data/server_config.example.dart lib/data/server_config.dart
   ```
   `lib/data/server_config.dart` is git-ignored so private endpoints and keys stay local.
3. Fetch dependencies (Flutter `3.47.1` is recommended to match CI):
   ```bash
   flutter pub get
   ```
4. Run checks before opening a pull request:
   ```bash
   flutter analyze
   flutter test
   ```

## Commit & Pull Request Guidelines

- Keep pull requests small and focused on one change.
- Commit messages that include `[linux]`, `[windows]`, `[macos]`, `[ios]`, `[android]`, or `[all]` trigger CI builds for those platforms on `main`.
- Do not commit secrets, API keys, signing keys, or `lib/data/server_config.dart`.
- Follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## License

By contributing to CineAniPlex, you agree that your contributions will be licensed under the **GNU General Public License v3.0 (GPL-3.0)**.
