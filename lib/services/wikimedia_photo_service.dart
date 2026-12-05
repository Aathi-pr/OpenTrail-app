import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:open_trail/models/wikimedia_photo.dart';

class WikimediaPhotoService {
  WikimediaPhotoService({http.Client? client})
      : _client = client ?? http.Client();

  static const String _endpoint =
      'https://commons.wikimedia.org/w/api.php';

  static const Duration _requestTimeout = Duration(seconds: 10);

  static const double _searchRadiusMeters = 10000;

  static const int _geoLimit = 80;
  static const int _textLimit = 50;

  static final Map<String, WikimediaPhoto?> _cache =
      <String, WikimediaPhoto?>{};

  static final Map<String, Future<WikimediaPhoto?>> _inFlight =
      <String, Future<WikimediaPhoto?>>{};

  final http.Client _client;


  Future<WikimediaPhoto?> findDestinationPhoto({
    required double latitude,
    required double longitude,
    String? destinationName,
  }) {
    final name = destinationName?.trim();

    final key = _cacheKey(
      latitude,
      longitude,
      name,
    );

    final cached = _cacheLookup(key);
    if (cached.found) {
      return Future<WikimediaPhoto?>.value(cached.value);
    }

    final existing = _inFlight[key];
    if (existing != null) {
      return existing;
    }

    final future = _findDestinationPhotoInternal(
      latitude: latitude,
      longitude: longitude,
      destinationName: name,
    );

    _inFlight[key] = future;

    future.whenComplete(() {
      _inFlight.remove(key);
    });

    return future.then((photo) {
      _cache[key] = photo;
      return photo;
    });
  }

  Future<WikimediaPhoto?> findDestinationPhotoByName(
    String destinationName,
  ) {
    final name = destinationName.trim();

    if (name.isEmpty) {
      return Future<WikimediaPhoto?>.value(null);
    }

    final key = 'name:${_normalize(name)}';

    final cached = _cacheLookup(key);
    if (cached.found) {
      return Future<WikimediaPhoto?>.value(cached.value);
    }

    final existing = _inFlight[key];
    if (existing != null) {
      return existing;
    }

    final future = _findPhotoByName(name);

    _inFlight[key] = future;

    future.whenComplete(() {
      _inFlight.remove(key);
    });

    return future.then((photo) {
      _cache[key] = photo;
      return photo;
    });
  }

  Future<WikimediaPhoto?> testMunnar() {
    return findDestinationPhoto(
      latitude: 10.0889,
      longitude: 77.0595,
      destinationName: 'Munnar, Kerala',
    );
  }


  Future<WikimediaPhoto?> _findDestinationPhotoInternal({
    required double latitude,
    required double longitude,
    String? destinationName,
  }) async {
    print(
      '[Wikimedia] searching '
      'destination=${destinationName ?? ''} '
      'lat=$latitude lon=$longitude',
    );

    if (!_validCoordinate(latitude, longitude)) {
      print('[Wikimedia] invalid coordinates');

      if (destinationName == null || destinationName.trim().isEmpty) {
        return null;
      }

      return _findPhotoByName(destinationName.trim());
    }

    final results = await Future.wait<List<_PhotoCandidate>>([
      _searchByCoordinates(
        latitude: latitude,
        longitude: longitude,
      ),
      _searchByNameCandidatesWithFallback(
        destinationName,
      ),
    ]);

    final candidates = <_PhotoCandidate>[];

    for (final result in results) {
      candidates.addAll(result);
    }

    final deduplicated = _deduplicateCandidates(candidates);

    print(
      '[Wikimedia] combined candidates=${deduplicated.length}',
    );

    if (deduplicated.isEmpty) {
      print('[Wikimedia] no usable photo found');
      return null;
    }

    final photo = _chooseBest(
      deduplicated,
      destinationName: destinationName,
      latitude: latitude,
      longitude: longitude,
    );

    print(
      '[Wikimedia] selected=${photo?.imageUrl}',
    );

    return photo;
  }


  Future<List<_PhotoCandidate>> _searchByCoordinates({
    required double latitude,
    required double longitude,
  }) async {
    final uri = Uri.parse(_endpoint).replace(
      queryParameters: <String, String>{
        'action': 'query',
        'format': 'json',
        'formatversion': '2',
        'origin': '*',

        'generator': 'geosearch',
        'ggsnamespace': '6',
        'ggsprimary': 'all',
        'ggsradius': _searchRadiusMeters.toStringAsFixed(0),
        'ggslimit': '$_geoLimit',
        'ggscoord': '$latitude|$longitude',

        'prop': 'coordinates|imageinfo',

        'iiprop':
            'url|size|mime|mediatype|extmetadata',

        'iiurlwidth': '1600',

        'iiextmetadatalanguage': 'en',

        'iiextmetadatafilter':
            'Artist|LicenseShortName|LicenseUrl|'
            'ImageDescription|AttributionRequired',
      },
    );

    print('[Wikimedia] GEO URL: $uri');

    final decoded = await _getJson(
      uri,
      searchType: 'geo',
    );

    final candidates = _parseCandidates(
      decoded,
      searchType: 'geo',
    );

    print(
      '[Wikimedia] geosearch parsed ${candidates.length} candidates',
    );

    return candidates;
  }


  Future<WikimediaPhoto?> _findPhotoByName(
    String destinationName,
  ) async {
    final candidates =
        await _searchByNameCandidatesWithFallback(
      destinationName,
    );

    if (candidates.isEmpty) {
      print(
        '[Wikimedia] name search found no usable photos '
        'for "$destinationName"',
      );
      return null;
    }

    candidates.sort(
      (a, b) => _nameScore(
        b,
        destinationName,
      ).compareTo(
        _nameScore(
          a,
          destinationName,
        ),
      ),
    );

    final selected = candidates.first.photo;

    print(
      '[Wikimedia] selected=${selected.imageUrl}',
    );

    return selected;
  }

  Future<List<_PhotoCandidate>>
      _searchByNameCandidatesWithFallback(
    String? destinationName,
  ) async {
    final name = destinationName?.trim();

    if (name == null || name.isEmpty) {
      return const <_PhotoCandidate>[];
    }

    final primary = await _searchByName(name);

    if (primary.isNotEmpty) {
      return primary;
    }

    final fallbackTerm = _fallbackSearchTerm(name);

    if (fallbackTerm == null ||
        _normalize(fallbackTerm) == _normalize(name)) {
      return primary;
    }

    print(
      '[Wikimedia] text search empty; '
      'retrying with geographic term="$fallbackTerm"',
    );

    return _searchByName(fallbackTerm);
  }

  Future<List<_PhotoCandidate>> _searchByName(
    String destinationName,
  ) async {
    final query = destinationName.trim();

    if (query.isEmpty) {
      return const <_PhotoCandidate>[];
    }

    final uri = Uri.parse(_endpoint).replace(
      queryParameters: <String, String>{
        'action': 'query',
        'format': 'json',
        'formatversion': '2',
        'origin': '*',

        'generator': 'search',
        'gsrnamespace': '6',
        'gsrlimit': '$_textLimit',
        'gsrsearch': query,

        'prop': 'coordinates|imageinfo',

        'iiprop':
            'url|size|mime|mediatype|extmetadata',

        'iiurlwidth': '1600',

        'iiextmetadatalanguage': 'en',

        'iiextmetadatafilter':
            'Artist|LicenseShortName|LicenseUrl|'
            'ImageDescription|AttributionRequired',
      },
    );

    print('[Wikimedia] TEXT URL: $uri');

    final decoded = await _getJson(
      uri,
      searchType: 'text',
    );

    final candidates = _parseCandidates(
      decoded,
      searchType: 'text',
    );

    print(
      '[Wikimedia] text search "$query" '
      'parsed ${candidates.length} candidates',
    );

    return candidates;
  }


  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    required String searchType,
  }) async {
    late http.Response response;

    try {
      response = await _client
          .get(
            uri,
            headers: _headers(),
          )
          .timeout(_requestTimeout);
    } on TimeoutException catch (error, stackTrace) {
      print(
        '[Wikimedia] $searchType request TIMEOUT: $error',
      );

      throw WikimediaPhotoException(
        kind: WikimediaPhotoErrorKind.network,
        message: 'Wikimedia request timed out.',
        cause: error,
        stackTrace: stackTrace,
      );
    } catch (error, stackTrace) {
      print(
        '[Wikimedia] $searchType request FAILED: $error',
      );

      throw WikimediaPhotoException(
        kind: WikimediaPhotoErrorKind.network,
        message: 'Wikimedia request failed.',
        cause: error,
        stackTrace: stackTrace,
      );
    }

    print(
      '[Wikimedia] status=${response.statusCode}',
    );

    if (response.statusCode != 200) {
      print(
        '[Wikimedia] API ERROR '
        'status=${response.statusCode} '
        'body=${response.body}',
      );

      throw WikimediaPhotoException(
        kind: WikimediaPhotoErrorKind.api,
        message:
            'Wikimedia returned HTTP ${response.statusCode}.',
      );
    }

    dynamic decoded;

    try {
      decoded = jsonDecode(response.body);
    } catch (error, stackTrace) {
      print(
        '[Wikimedia] JSON PARSING ERROR: $error',
      );

      throw WikimediaPhotoException(
        kind: WikimediaPhotoErrorKind.parsing,
        message: 'Wikimedia returned invalid JSON.',
        cause: error,
        stackTrace: stackTrace,
      );
    }

    if (decoded is! Map<String, dynamic>) {
      print(
        '[Wikimedia] PARSING ERROR: '
        'response root is not an object.',
      );

      throw WikimediaPhotoException(
        kind: WikimediaPhotoErrorKind.parsing,
        message:
            'Wikimedia response root is not an object.',
      );
    }

    final apiError = decoded['error'];

    if (apiError is Map<String, dynamic>) {
      print(
        '[Wikimedia] API ERROR: $apiError',
      );

      throw WikimediaPhotoException(
        kind: WikimediaPhotoErrorKind.api,
        message:
            'Wikimedia API returned an error.',
      );
    }

    return decoded;
  }


  List<_PhotoCandidate> _parseCandidates(
    Map<String, dynamic> decoded, {
    required String searchType,
  }) {
    final query = decoded['query'];

    if (query == null) {
      if (decoded['batchcomplete'] == true) {
        print(
          '[Wikimedia] $searchType search returned 0 results',
        );

        return const <_PhotoCandidate>[];
      }

      print(
        '[Wikimedia] PARSING ERROR: '
        '$searchType response has no query object.',
      );

      throw WikimediaPhotoException(
        kind: WikimediaPhotoErrorKind.parsing,
        message:
            'Wikimedia $searchType response has no query object.',
      );
    }

    if (query is! Map<String, dynamic>) {
      print(
        '[Wikimedia] PARSING ERROR: '
        '$searchType query is not an object.',
      );

      throw WikimediaPhotoException(
        kind: WikimediaPhotoErrorKind.parsing,
        message:
            'Wikimedia $searchType query is not an object.',
      );
    }

    final pages = query['pages'];

    if (pages == null) {
      print(
        '[Wikimedia] $searchType query contains no pages',
      );

      return const <_PhotoCandidate>[];
    }

    if (pages is! List<dynamic>) {
      print(
        '[Wikimedia] PARSING ERROR: '
        '$searchType pages is not a list.',
      );

      throw WikimediaPhotoException(
        kind: WikimediaPhotoErrorKind.parsing,
        message:
            'Wikimedia $searchType pages is not a list.',
      );
    }

    final candidates = <_PhotoCandidate>[];

    for (final rawPage in pages) {
      if (rawPage is! Map<String, dynamic>) {
        print(
          '[Wikimedia] skipping page: '
          'page object has invalid type',
        );
        continue;
      }

      final candidate = _parseCandidate(rawPage);

      if (candidate == null) {
        continue;
      }

      if (!_isUsablePhoto(candidate)) {
        print(
          '[Wikimedia] skipping "${candidate.title}": '
          'not suitable for destination photo',
        );
        continue;
      }

      candidates.add(candidate);
    }

    return candidates;
  }

  _PhotoCandidate? _parseCandidate(
    Map<String, dynamic> page,
  ) {
    final titleValue = page['title'];

    if (titleValue is! String ||
        titleValue.trim().isEmpty) {
      print(
        '[Wikimedia] skipping candidate: missing title',
      );
      return null;
    }

    final title = titleValue.trim();

    final imageInfo = page['imageinfo'];

    if (imageInfo is! List<dynamic> ||
        imageInfo.isEmpty ||
        imageInfo.first is! Map<String, dynamic>) {
      print(
        '[Wikimedia] skipping "$title": no imageinfo',
      );
      return null;
    }

    final info =
        imageInfo.first as Map<String, dynamic>;

    final imageUrl = _httpsUrl(info['url']);

    if (imageUrl == null) {
      print(
        '[Wikimedia] skipping "$title": no valid image URL',
      );
      return null;
    }

    final thumbnailUrl =
        _httpsUrl(info['thumburl']);

    final mimeValue = info['mime'];

    final mime = mimeValue is String &&
            mimeValue.trim().isNotEmpty
        ? mimeValue.trim().toLowerCase()
        : null;

    if (mime == null ||
        !mime.startsWith('image/')) {
      print(
        '[Wikimedia] skipping "$title": '
        'invalid mime="$mime"',
      );
      return null;
    }

    final mediatypeValue = info['mediatype'];

    final mediatype =
        mediatypeValue is String &&
                mediatypeValue.trim().isNotEmpty
            ? mediatypeValue.trim()
            : null;

    print(
      '[Wikimedia] "$title": '
      'mediatype=${mediatype ?? 'unknown'}',
    );

    final width = _number(info['width']);
    final height = _number(info['height']);

    if (width == null ||
        height == null ||
        width <= 0 ||
        height <= 0) {
      print(
        '[Wikimedia] skipping "$title": '
        'invalid dimensions width=$width height=$height',
      );
      return null;
    }

    final metadataRaw = info['extmetadata'];

    final metadata =
        metadataRaw is Map<String, dynamic>
            ? metadataRaw
            : const <String, dynamic>{};

    final author =
        _metadataValue(metadata, 'Artist');

    final license =
        _metadataValue(metadata, 'LicenseShortName');

    final description =
        _metadataValue(metadata, 'ImageDescription');

    final attributionRequired =
        _metadataBool(
      metadata,
      'AttributionRequired',
    );

    final coordinate =
        _extractCoordinate(page);

    final sourcePageUrl =
        _httpsUrl(info['descriptionurl']) ??
            _commonsFileUrl(title);

    final cleanTitle = title.replaceFirst(
      RegExp(r'^File:\s*'),
      '',
    ).trim();

    final photo = WikimediaPhoto(
      imageUrl: imageUrl,
      thumbnailUrl: thumbnailUrl,
      title: cleanTitle,
      description: description,
      sourcePageUrl: sourcePageUrl,
      author: author,
      license: license,
    );

    double? distanceMeters;

    if (coordinate != null) {
      distanceMeters = _distanceMeters(
        _referenceLatitude,
        _referenceLongitude,
        coordinate.$1,
        coordinate.$2,
      );
    }

    return _PhotoCandidate(
      photo: photo,
      title: title,
      description: description,
      width: width,
      height: height,
      latitude: coordinate?.$1,
      longitude: coordinate?.$2,
      distanceMeters: distanceMeters,
      attributionRequired: attributionRequired,
      mime: mime,
      mediatype: mediatype,
    );
  }

  double _referenceLatitude = 0;
  double _referenceLongitude = 0;


  WikimediaPhoto? _chooseBest(
    List<_PhotoCandidate> candidates, {
    required String? destinationName,
    required double latitude,
    required double longitude,
  }) {
    if (candidates.isEmpty) {
      return null;
    }

    _referenceLatitude = latitude;
    _referenceLongitude = longitude;

    for (final candidate in candidates) {
      if (candidate.latitude != null &&
          candidate.longitude != null) {
        candidate.distanceMeters =
            _distanceMeters(
          latitude,
          longitude,
          candidate.latitude!,
          candidate.longitude!,
        );
      }
    }

    final scored = candidates
        .map(
          (candidate) => _ScoredCandidate(
            candidate: candidate,
            score: _scoreCandidate(
              candidate,
              destinationName: destinationName,
              latitude: latitude,
              longitude: longitude,
            ),
          ),
        )
        .toList();

    scored.sort(
      (a, b) => b.score.compareTo(a.score),
    );

    for (final item in scored.take(5)) {
      print(
        '[Wikimedia] score='
        '${item.score.toStringAsFixed(2)} '
        '"${item.candidate.title}" '
        'distance=${item.candidate.distanceMeters?.toStringAsFixed(0) ?? 'unknown'}m',
      );
    }

    final selected = scored.first.candidate;

    print(
      '[Wikimedia] selected="${selected.title}" '
      'score=${scored.first.score.toStringAsFixed(2)}',
    );

    return selected.photo;
  }

  double _scoreCandidate(
    _PhotoCandidate candidate, {
    required String? destinationName,
    required double latitude,
    required double longitude,
  }) {
    var score = 0.0;

    final distance = candidate.distanceMeters;

    if (distance != null) {
      final distanceScore =
          (1 - (distance / _searchRadiusMeters))
              .clamp(0.0, 1.0);

      score += distanceScore * 60;
    }

    final nameScore =
        _nameScore(
      candidate,
      destinationName ?? '',
    );

    score += nameScore;

    final megapixels =
        (candidate.width * candidate.height) /
            1000000;

    if (megapixels >= 8) {
      score += 10;
    } else if (megapixels >= 4) {
      score += 7;
    } else if (megapixels >= 2) {
      score += 4;
    }

    final aspectRatio =
        candidate.aspectRatio;

    if (aspectRatio >= 1.6) {
      score += 10;
    } else if (aspectRatio >= 1.35) {
      score += 7;
    } else if (aspectRatio >= 1.15) {
      score += 3;
    }

    if (candidate.mediatype?.toUpperCase() ==
        'BITMAP') {
      score += 8;
    }

    final mime =
        candidate.mime?.toLowerCase() ?? '';

    if (mime == 'image/jpeg' ||
        mime == 'image/jpg') {
      score += 3;
    } else if (mime == 'image/webp' ||
        mime == 'image/png') {
      score += 2;
    }

    return score;
  }

  double _nameScore(
    _PhotoCandidate candidate,
    String destinationName,
  ) {
    final query =
        _normalize(destinationName);

    if (query.isEmpty) {
      return 0;
    }

    final title =
        _normalize(candidate.title);

    final description =
        _normalize(candidate.description ?? '');

    if (title.isEmpty &&
        description.isEmpty) {
      return 0;
    }

    var score = 0.0;

    if (title.contains(query)) {
      score += 45;
    }

    if (description.contains(query)) {
      score += 12;
    }

    final tokens = query
        .split(RegExp(r'\s+'))
        .where(
          (token) => token.length >= 3,
        )
        .toList();

    for (final token in tokens) {
      if (title.contains(token)) {
        score += 9;
      }

      if (description.contains(token)) {
        score += 2;
      }
    }

    const geographicTerms = <String>[
      'kolukkumalai',
      'kollukumalai',
      'kollukkumalai',
      'munnar',
      'meesapulimala',
      'kerala',
      'theni',
      'suryanelli',
      'idukki',
    ];

    for (final term in geographicTerms) {
      if (query.contains(term) &&
          title.contains(term)) {
        score += 15;
      }

      if (query.contains(term) &&
          description.contains(term)) {
        score += 5;
      }
    }

    return score;
  }


  bool _isUsablePhoto(
    _PhotoCandidate candidate,
  ) {
    final mime =
        candidate.mime?.toLowerCase() ?? '';

    if (!mime.startsWith('image/')) {
      return false;
    }

    if (candidate.width <= 0 ||
        candidate.height <= 0) {
      return false;
    }

    final searchable = _normalize(
      '${candidate.title} '
      '${candidate.description ?? ''}',
    );

    const blockedTerms = <String>[
      'logo',
      'icon',
      'screenshot',
      'diagram',
      'chart',
      'graph',
      'flag',
      'symbol',
      'coat of arms',
      'coatofarms',
      'seal',
      'emblem',
      'badge',
      'watermark',
    ];

    for (final term in blockedTerms) {
      if (_containsWordOrPhrase(
        searchable,
        term,
      )) {
        return false;
      }
    }

    return true;
  }


  List<_PhotoCandidate> _deduplicateCandidates(
    List<_PhotoCandidate> candidates,
  ) {
    final result =
        <_PhotoCandidate>[];

    final seen = <String>{};

    for (final candidate in candidates) {
      final imageKey =
          _normalizeUrlForDedup(
        candidate.photo.thumbnailUrl ??
            candidate.photo.imageUrl,
      );

      if (imageKey.isEmpty) {
        continue;
      }

      if (seen.add(imageKey)) {
        result.add(candidate);
      }
    }

    return result;
  }

  String _normalizeUrlForDedup(
    String url,
  ) {
    final value = url.trim();

    if (value.isEmpty) {
      return '';
    }

    return value
        .replaceFirst(
          RegExp(r'^https?://'),
          '',
        )
        .toLowerCase();
  }


  String? _fallbackSearchTerm(
    String destinationName,
  ) {
    final tokens = destinationName
        .trim()
        .split(RegExp(r'\s+'))
        .where(
          (token) => token.trim().isNotEmpty,
        )
        .map(
          (token) => token
              .replaceAll(
                RegExp(r'[^A-Za-z0-9]'),
                '',
              ),
        )
        .where(
          (token) => token.length >= 3,
        )
        .toList();

    const genericTerms = <String>{
      'stay',
      'hotel',
      'resort',
      'homestay',
      'hostel',
      'villa',
      'guesthouse',
      'guest',
      'house',
      'plantation',
      'camp',
      'camping',
      'lodge',
      'retreat',
      'farm',
      'residence',
      'inn',
      'rooms',
      'room',
      'cottage',
    };

    final useful = tokens.where((token) {
      return !genericTerms.contains(
        token.toLowerCase(),
      );
    }).toList();

    if (useful.isEmpty) {
      return null;
    }

    useful.sort(
      (a, b) => b.length.compareTo(a.length),
    );

    return useful.first;
  }


  String? _metadataValue(
    Map<String, dynamic> metadata,
    String key,
  ) {
    final raw = metadata[key];

    if (raw is! Map<String, dynamic>) {
      return null;
    }

    final value = raw['value'];

    if (value is! String) {
      return null;
    }

    final cleaned =
        _stripHtml(value).trim();

    return cleaned.isEmpty
        ? null
        : cleaned;
  }

  bool _metadataBool(
    Map<String, dynamic> metadata,
    String key,
  ) {
    final value =
        _metadataValue(metadata, key);

    return value?.toLowerCase() ==
        'true';
  }

  String _stripHtml(String value) {
    return value
        .replaceAll(
          RegExp(
            r'<[^>]*>',
            multiLine: true,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(r'\s+'),
          ' ',
        )
        .trim();
  }


  String? _httpsUrl(dynamic value) {
    if (value is! String) {
      return null;
    }

    final raw = value.trim();

    if (raw.isEmpty) {
      return null;
    }

    Uri? uri;

    try {
      uri = Uri.parse(raw);
    } catch (_) {
      return null;
    }

    if (!uri.hasScheme ||
        uri.host.isEmpty) {
      return null;
    }

    if (uri.scheme.toLowerCase() == 'https') {
      return uri.toString();
    }

    if (uri.scheme.toLowerCase() == 'http') {
      return uri
          .replace(
            scheme: 'https',
          )
          .toString();
    }

    return null;
  }

  String _commonsFileUrl(
    String title,
  ) {
    final cleanTitle =
        title.replaceFirst(
      RegExp(r'^File:\s*'),
      '',
    );

    final encoded =
        Uri.encodeComponent(cleanTitle);

    return 'https://commons.wikimedia.org/wiki/'
        'File:$encoded';
  }


  _Coordinate? _extractCoordinate(
    Map<String, dynamic> page,
  ) {
    final coordinates =
        page['coordinates'];

    if (coordinates is! List<dynamic> ||
        coordinates.isEmpty ||
        coordinates.first
            is! Map<String, dynamic>) {
      return null;
    }

    final coordinate =
        coordinates.first
            as Map<String, dynamic>;

    final latitude =
        _number(coordinate['lat']);

    final longitude =
        _number(coordinate['lon']);

    if (latitude == null ||
        longitude == null) {
      return null;
    }

    if (!_validCoordinate(
      latitude,
      longitude,
    )) {
      return null;
    }

    return (
      latitude,
      longitude,
    );
  }

  double? _number(dynamic value) {
    if (value is num) {
      return value.toDouble();
    }

    return double.tryParse(
      value?.toString() ?? '',
    );
  }


  double _distanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadius = 6371000.0;

    final dLat =
        _degreesToRadians(
      lat2 - lat1,
    );

    final dLon =
        _degreesToRadians(
      lon2 - lon1,
    );

    final a =
        math.sin(dLat / 2) *
                math.sin(dLat / 2) +
            math.cos(
                  _degreesToRadians(lat1),
                ) *
                math.cos(
                  _degreesToRadians(lat2),
                ) *
                math.sin(dLon / 2) *
                math.sin(dLon / 2);

    final clampedA =
        a.clamp(0.0, 1.0);

    final c = 2 *
        math.atan2(
          math.sqrt(clampedA),
          math.sqrt(
            1 - clampedA,
          ),
        );

    return earthRadius * c;
  }

  double _degreesToRadians(
    double degrees,
  ) {
    return degrees * math.pi / 180;
  }


  bool _validCoordinate(
    double latitude,
    double longitude,
  ) {
    if (latitude == 0 &&
        longitude == 0) {
      return false;
    }

    return latitude >= -90 &&
        latitude <= 90 &&
        longitude >= -180 &&
        longitude <= 180;
  }

  String _normalize(
    String value,
  ) {
    return value
        .toLowerCase()
        .replaceAll(
          RegExp(r'[^a-z0-9\s]'),
          ' ',
        )
        .replaceAll(
          RegExp(r'\s+'),
          ' ',
        )
        .trim();
  }

  bool _containsWordOrPhrase(
    String text,
    String term,
  ) {
    final normalizedTerm =
        _normalize(term);

    if (normalizedTerm.isEmpty) {
      return false;
    }

    final pattern =
        RegExp(
      r'(^|\s)' +
          RegExp.escape(
            normalizedTerm,
          ) +
          r'(\s|$)',
    );

    return pattern.hasMatch(text);
  }


  String _cacheKey(
    double latitude,
    double longitude,
    String? destinationName,
  ) {
    final lat =
        latitude.toStringAsFixed(4);

    final lon =
        longitude.toStringAsFixed(4);

    final name =
        _normalize(
      destinationName ?? '',
    );

    return '$lat:$lon:$name';
  }

  _CachedValue<WikimediaPhoto?> _cacheLookup(
    String key,
  ) {
    if (!_cache.containsKey(key)) {
      return const _CachedValue<
          WikimediaPhoto?>.missing();
    }

    return _CachedValue<
        WikimediaPhoto?>.present(
      _cache[key],
    );
  }


  Map<String, String> _headers() {
    return const <String, String>{
      'Accept': 'application/json',
      'User-Agent':
          'OpenTrail/1.0 (destination photo feature)',
      'Api-User-Agent':
          'OpenTrail/1.0 (destination photo feature)',
    };
  }
}


enum WikimediaPhotoErrorKind {
  network,
  api,
  parsing,
  emptyResult,
}

class WikimediaPhotoException
    implements Exception {
  const WikimediaPhotoException({
    required this.kind,
    required this.message,
    this.cause,
    this.stackTrace,
  });

  final WikimediaPhotoErrorKind kind;
  final String message;
  final Object? cause;
  final StackTrace? stackTrace;

  @override
  String toString() {
    return 'WikimediaPhotoException: $message';
  }
}


typedef _Coordinate = (
  double,
  double,
);

class _PhotoCandidate {
  _PhotoCandidate({
    required this.photo,
    required this.title,
    required this.width,
    required this.height,
    required this.latitude,
    required this.longitude,
    required this.distanceMeters,
    required this.attributionRequired,
    required this.mime,
    required this.mediatype,
    this.description,
  });

  final WikimediaPhoto photo;

  final String title;

  final String? description;

  final double width;

  final double height;

  final double? latitude;

  final double? longitude;

  double? distanceMeters;

  final bool attributionRequired;

  final String? mime;

  final String? mediatype;

  double get aspectRatio {
    if (height <= 0) {
      return 0;
    }

    return width / height;
  }
}


class _ScoredCandidate {
  const _ScoredCandidate({
    required this.candidate,
    required this.score,
  });

  final _PhotoCandidate candidate;
  final double score;
}


class _CachedValue<T> {
  const _CachedValue.missing()
      : found = false,
        value = null;

  const _CachedValue.present(
    this.value,
  ) : found = true;

  final bool found;
  final T? value;
}
