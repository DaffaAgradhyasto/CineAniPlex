// CineAniPlex server configuration — connected to cineaniplex.my.id

/// The account server base URL (no trailing slash).
const accountServer = 'https://www.cineaniplex.my.id';

/// Signed update manifest URLs, checked in order (100% free unlimited GitHub/jsDelivr CDN first).
const updateListAddresses = <String>[
  'https://cdn.jsdelivr.net/gh/DaffaAgradhyasto/CineAniPlex@main/public/latest.json',
  'https://raw.githubusercontent.com/DaffaAgradhyasto/CineAniPlex/main/public/latest.json',
  'https://www.cineaniplex.my.id/latest.json',
];
