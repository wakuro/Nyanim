part of 'nyaa.dart';

extension NyaaUpdates on NyaaClient {
  /// Seul le premier flux change entre deux relevés complets du catalogue.
  Future<HomeSection> latestFeed(
    HomeSection calendar,
    Future<BroadcastNumbering?> Function(String) numbering,
  ) async {
    final feed = await _feed(uploader: preferredGroup, interactive: false);
    final now = DateTime.now().toUtc();
    final since = now.subtract(const Duration(days: 7));
    final versions = <(String, int), List<_Release>>{};
    final result = await _published(
      calendar,
      feed.where((release) {
        final at = release.publishedAt;
        return at != null && !at.isAfter(now) && !at.isBefore(since);
      }),
      numbering,
      _numberings,
      since,
      now,
      versions,
    );
    if (_publishedUntil?.isAfter(now) != true) {
      _publishedSources.clear();
      _publishedUntil = now.add(const Duration(minutes: 15));
    }
    _publishedSources.addAll(versions);
    return result;
  }
}
