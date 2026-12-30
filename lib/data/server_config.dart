// CineAniPlex server configuration — single public domain (cineaniplex.my.id)
// with automatic multi-provider failover (see `server_router.dart`).

import 'server_router.dart';

/// Primary public account/API server (no trailing slash).
const primaryAccountServer = 'https://www.cineaniplex.my.id';

/// Active account server URL — automatically fails over to `cineaniplex.netlify.app`
/// if primary returns HTTP 429 (Error 1027), 5xx, or times out.
String get accountServer => ServerRouter.active;

/// Signed update manifest URLs, checked in order (100% free unlimited GitHub/jsDelivr CDN first).
const updateListAddresses = <String>[
  'https://cdn.jsdelivr.net/gh/DaffaAgradhyasto/CineAniPlex@main/public/latest.json',
  'https://raw.githubusercontent.com/DaffaAgradhyasto/CineAniPlex/main/public/latest.json',
  'https://www.cineaniplex.my.id/latest.json',
];
