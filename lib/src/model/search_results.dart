import 'package:collection/collection.dart';

import 'gallery.dart';
import 'search_config.dart';

typedef SearchStats = ({double? rating, int? pages});

void applySearchRatings(List<Gallery> galleries, Map<int, SearchStats> stats, double minimum) {
  for (final gallery in galleries) {
    gallery.searchRating = stats[gallery.gid]?.rating;
  }
  if (minimum % 1 != 0) {
    galleries.removeWhere((gallery) => (gallery.searchRating ?? 0) < minimum);
  }
}

void sortSearchResults(List<Gallery> galleries, SearchSort sort) {
  if (sort == SearchSort.original) {
    return;
  }
  num score(Gallery gallery) => switch (sort) {
        SearchSort.rating => gallery.searchRating ?? -1,
        SearchSort.favorites => gallery.searchFavorites ?? -1,
        SearchSort.pages => gallery.pageCount ?? -1,
        SearchSort.original => 0,
      };
  mergeSort(galleries, compare: (a, b) => score(b).compareTo(score(a)));
}

/// Website timestamps are UTC even when the HTML omits the zone.
DateTime? publicationDay(String value) {
  final text = value.trim();
  if (text.length < 10) return null;
  return DateTime.tryParse('${text.substring(0, 10)}T00:00:00Z');
}

bool filterWindow(List<Gallery> items, SearchWindow window, DateTime utc, Set<int> seen) {
  if (window == SearchWindow.all) return false;
  var older = items.isNotEmpty;
  items.removeWhere((g) {
    final date = publicationDay(g.publishTime);
    if (date == null || !date.isBefore(window.start(utc))) older = false;
    return date == null || !window.contains(date, utc) || !seen.add(g.gid);
  });
  return older;
}
