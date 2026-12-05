class WikimediaPhoto {
  const WikimediaPhoto({
    required this.imageUrl,
    this.thumbnailUrl,
    this.title,
    this.description,
    this.sourcePageUrl,
    this.author,
    this.license,
  });

  /// Original/full image URL returned by Wikimedia.
  final String imageUrl;

  /// Sized thumbnail URL, preferred by the hero when available.
  final String? thumbnailUrl;

  /// Wikimedia file title.
  final String? title;

  /// Image description when Commons provides one.
  final String? description;

  /// Commons file description page.
  final String? sourcePageUrl;

  /// Artist/creator when Commons provides it.
  final String? author;

  /// License name when Commons provides it.
  final String? license;

  bool get hasAttribution =>
      (author?.trim().isNotEmpty ?? false) ||
      (license?.trim().isNotEmpty ?? false) ||
      (sourcePageUrl?.trim().isNotEmpty ?? false);
}
