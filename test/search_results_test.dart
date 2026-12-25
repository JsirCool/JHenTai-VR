import 'dart:collection';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/model/gallery.dart';
import 'package:jhentai/src/model/gallery_image.dart';
import 'package:jhentai/src/model/gallery_url.dart';
import 'package:jhentai/src/model/search_config.dart';
import 'package:jhentai/src/model/search_results.dart';
import 'package:jhentai/src/utils/eh_spider_parser.dart';

Gallery entry(int id) => Gallery(
      galleryUrl: GalleryUrl(isEH: true, gid: id, token: '0123456789'),
      title: '',
      category: '',
      cover: GalleryImage(url: ''),
      rating: 5,
      hasRated: true,
      publishTime: '',
      isExpunged: false,
      tags: LinkedHashMap(),
    );

void main() {
  test('UTC boundaries, older pages, duplicates and saved windows', () {
    final utc = DateTime.utc(2026, 3, 31, 20);
    final days = [
      for (final age in [0, 6, 7, 29, 30, 59, 60, 89, 90]) entry(age)..publishTime = utc.subtract(Duration(days: age)).toString()
    ];
    final seen = <int>{};
    for (final pair in [
      (SearchWindow.week, [0, 6]),
      (SearchWindow.month, [0, 6, 7, 29]),
      (SearchWindow.previous, [30, 59]),
      (SearchWindow.earlier, [60, 89])
    ]) {
      final page = [...days, days.first];
      seen.clear();
      expect(filterWindow(page, pair.$1, utc, seen), false);
      expect(page.map((g) => g.gid), pair.$2);
      final cfg = SearchConfig(window: pair.$1, sort: SearchSort.favorites);
      expect(SearchConfig.fromJson(cfg.copyWith().toJson()).window, pair.$1);
    }
    expect(filterWindow([days.last], SearchWindow.month, utc, {}), true);
    expect(SearchConfig.fromJson(SearchConfig().toJson()..remove("window")).window, SearchWindow.all);
  });

  test('fractional threshold uses integer server floor and survives persistence', () {
    final config = SearchConfig(minimumRating: 4.5, sort: SearchSort.favorites);
    expect(config.toQueryParameters()['f_srdd'], 4);
    final saved = SearchConfig.fromJson(config.toJson()).copyWith();
    expect(saved.minimumRating, 4.5);
    expect(saved.sort, SearchSort.favorites);
    final old = SearchConfig.fromJson(config.toJson()
      ..remove('sort')
      ..['minimumRating'] = 4);
    expect(old.needsRatings, isFalse);
    expect(old.sort, SearchSort.original);
    expect(SearchConfig(minimumRating: 1.4).toQueryParameters(), isNot(contains('f_srdd')));
  });
  test('average rating is inclusive and independent of personal stars and batch order', () {
    final results = [entry(1), entry(2), entry(3), entry(4)];
    final ratings = EHSpiderParser.searchStats(
        Headers(), '{"gmetadata":[{"gid":3,"rating":"4.50","filecount":"42"},{"gid":1,"rating":"4.49"},{"gid":2,"rating":4.81},{"gid":4,"error":"missing"}]}');
    expect(ratings[3]?.pages, 42);
    applySearchRatings(results, ratings, 4.5);
    expect(results.map((g) => g.gid), [2, 3]);
    expect(results.last.rating, 5);
    results.add(entry(5)..searchRating = 4.9);
    sortSearchResults(results, SearchSort.rating);
    expect(results.map((g) => g.gid), [5, 2, 3]);
  });
  test('favorite parsing and stable cross-page ordering with missing values last', () {
    int count(String value) => EHSpiderParser.searchFavoriteCount(Headers(), '<div id="favcount">$value</div>');
    expect(count('Once'), 1);
    expect(count('Never'), 0);
    expect(count('1,234 times'), 1234);
    final results = [entry(1), entry(2)..searchFavorites = 0, entry(3)..searchFavorites = 15, entry(4)..searchFavorites = 15];
    sortSearchResults(results, SearchSort.favorites);
    expect(results.map((g) => g.gid), [3, 4, 2, 1]);
    results.last.pageCount = 40;
    sortSearchResults(results, SearchSort.pages);
    expect(results.first.gid, 1);
  });
}
