import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart' show ListExtensions;
import 'package:jhentai/src/model/search_results.dart';
import 'package:dio/dio.dart';
import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/enum/config_enum.dart';
import 'package:jhentai/src/extension/dio_exception_extension.dart';
import 'package:jhentai/src/extension/get_logic_extension.dart';
import 'package:jhentai/src/model/gallery_page.dart';
import 'package:jhentai/src/model/search_config.dart';
import 'package:jhentai/src/service/local_config_service.dart';
import 'package:jhentai/src/setting/preference_setting.dart';
import 'package:jhentai/src/widget/eh_search_config_dialog.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../exception/eh_site_exception.dart';
import '../../mixin/scroll_to_top_logic_mixin.dart';
import '../../mixin/scroll_to_top_state_mixin.dart';
import '../../model/gallery.dart';
import '../../network/eh_request.dart';
import '../../routes/routes.dart';
import '../../service/local_block_rule_service.dart';
import '../../service/tag_translation_service.dart';
import '../../setting/user_setting.dart';
import '../../utils/eh_spider_parser.dart';
import '../../service/log.dart';
import '../../utils/route_util.dart';
import '../../utils/snack_util.dart';
import '../../utils/toast_util.dart';
import '../../utils/uuid_util.dart';
import '../../widget/loading_state_indicator.dart';
import '../details/details_page_logic.dart';
import 'base_page_state.dart';

abstract class BasePageLogic extends GetxController with Scroll2TopLogicMixin {
  BasePageState get state;

  @override
  Scroll2TopStateMixin get scroll2TopState => state;

  final String appBarId = 'appBarId';
  final String bodyId = 'bodyId';
  final String refreshStateId = 'refreshStateId';
  final String loadingStateId = 'loadingStateId';

  bool get useSearchConfig;

  String get searchConfigKey => runtimeType.toString();

  bool get autoLoadForFirstTime => true;

  bool get autoLoadNeedLogin => false;

  @override
  Future<void> onInit() async {
    super.onInit();

    if (useSearchConfig) {
      localConfigService.read(configKey: ConfigEnum.searchConfig, subConfigKey: searchConfigKey).then((searchConfigString) {
        if (searchConfigString != null) {
          Map<String, dynamic> map = jsonDecode(searchConfigString);
          state.searchConfig = SearchConfig.fromJson(map);
        }
      }).whenComplete(() {
        state.searchConfigInitCompleter.complete();
      });
    } else {
      state.searchConfigInitCompleter.complete();
    }

    if (autoLoadForFirstTime) {
      if (autoLoadNeedLogin && !userSetting.hasLoggedIn()) {
        state.loadingState = LoadingState.noData;
        updateSafely([bodyId]);
        Get.engine.addPostFrameCallback((_) => toast('needLoginToOperate'.tr));
        return;
      }

      loadMore();
    }
  }

  /// pull-down
  Future<void> handlePullDown() async {
    if (state.prevGid == null) {
      return handleRefresh();
    }

    return loadBefore();
  }

  /// not clear current data before refresh
  /// [updateId] is for subclass to override
  Future<void> handleRefresh({String? updateId}) async {
    if (state.refreshState == LoadingState.loading) {
      return;
    }

    state.refreshState = LoadingState.loading;
    updateSafely([refreshStateId]);

    GalleryPageInfo galleryPage;
    try {
      galleryPage = await getGalleryPage();
    } on DioException catch (e) {
      log.error('refreshGalleryFailed'.tr, e.errorMsg);
      snack('refreshGalleryFailed'.tr, e.errorMsg ?? '', isShort: true);
      state.refreshState = LoadingState.error;
      updateSafely([refreshStateId]);
      return;
    } on EHSiteException catch (e) {
      log.error('refreshGalleryFailed'.tr, e.message);
      snack(
        'refreshGalleryFailed'.tr,
        e.message,
        isShort: true,
        onPressed: e.referLink == null ? null : () => launchUrlString(e.referLink!, mode: LaunchMode.externalApplication),
      );
      state.refreshState = LoadingState.error;
      updateSafely([refreshStateId]);
      return;
    } catch (e) {
      log.error('refreshGalleryFailed'.tr, e.toString());
      snack('refreshGalleryFailed'.tr, e.toString(), isShort: true);
      state.refreshState = LoadingState.error;
      updateSafely([refreshStateId]);
      return;
    }

    List<Gallery> galleries = await postHandleNewGalleries(galleryPage.galleries, cleanDuplicate: false);

    state.galleries = galleries;
    _sortLoadedResults(galleries);
    state.totalCount = galleryPage.totalCount;
    state.prevGid = galleryPage.prevGid;
    state.nextGid = galleryPage.nextGid;
    state.favoriteSortOrder = galleryPage.favoriteSortOrder;
    state.galleryCollectionKey = Key(newUUID());

    state.refreshState = LoadingState.idle;

    state.loadingState = _pageLoadingState;

    if (updateId != null) {
      updateSafely([updateId]);
    } else {
      updateSafely();
    }
  }

  /// clear current data first, then refresh
  Future<void> handleClearAndRefresh() async {
    if (state.loadingState == LoadingState.loading) {
      if (_fetchingMore || _pendingSearch) {
        stopScan();
        _pendingSearch = true;
      }
      return;
    }

    state.loadingState = LoadingState.loading;

    _rankEpoch++;
    state.galleries.clear();
    state.prevGid = null;
    state.nextGid = null;
    state.seek = DateTime.now();
    state.totalCount = null;
    state.favoriteSortOrder = null;

    jump2Top();

    updateSafely();

    return loadMore(checkLoadingState: false);
  }

  /// pull-down to load page before(after jumping to a certain page), after load, we must restore [state.downloadState]
  /// to [prevState] in case of [prevState] is [noMore]
  Future<void> loadBefore() async {
    if (state.loadingState == LoadingState.loading) {
      return;
    }

    LoadingState prevState = state.loadingState;
    state.loadingState = LoadingState.loading;

    GalleryPageInfo galleryPage;
    try {
      galleryPage = await getGalleryPage(prevGid: state.prevGid);
    } on DioException catch (e) {
      log.error('getGalleriesFailed'.tr, e.errorMsg);
      snack('getGalleriesFailed'.tr, e.errorMsg ?? '', isShort: true);
      state.loadingState = prevState;
      updateSafely([loadingStateId]);
      return;
    } on EHSiteException catch (e) {
      log.error('getGalleriesFailed'.tr, e.message);
      snack(
        'getGalleriesFailed'.tr,
        e.message,
        isShort: true,
        onPressed: e.referLink == null ? null : () => launchUrlString(e.referLink!, mode: LaunchMode.externalApplication),
      );
      state.loadingState = prevState;
      updateSafely([loadingStateId]);
      return;
    } catch (e) {
      log.error('getGalleriesFailed'.tr, e.toString());
      snack('getGalleriesFailed'.tr, e.toString(), isShort: true);
      state.loadingState = prevState;
      updateSafely([loadingStateId]);
      return;
    }

    List<Gallery> galleries = await postHandleNewGalleries(galleryPage.galleries);

    state.galleries.insertAll(0, galleries);
    _sortLoadedResults(galleries);
    state.totalCount = galleryPage.totalCount;
    state.prevGid = galleryPage.prevGid;
    state.favoriteSortOrder = galleryPage.favoriteSortOrder;

    state.loadingState = prevState;

    updateSafely();
  }

  /// has scrolled to bottom, so need to load more data.
  Future<void> loadMore({bool checkLoadingState = true}) async {
    if (checkLoadingState && state.loadingState == LoadingState.loading) {
      return;
    }

    state.loadingState = LoadingState.loading;
    updateSafely([loadingStateId]);

    GalleryPageInfo galleryPage;
    try {
      try {
        _fetchingMore = true;
        galleryPage = await getGalleryPage(nextGid: state.nextGid);
      } finally {
        _fetchingMore = false;
        if (_pendingSearch && !isClosed) {
          _pendingSearch = false;
          state.loadingState = LoadingState.idle;
          scheduleMicrotask(handleClearAndRefresh);
        }
      }
      if (isClosed || state.loadingState != LoadingState.loading) return;
    } on DioException catch (e) {
      log.error('getGalleriesFailed'.tr, e.errorMsg);
      snack('getGalleriesFailed'.tr, e.errorMsg ?? '', isShort: true);
      state.loadingState = LoadingState.error;
      updateSafely([loadingStateId]);
      return;
    } on EHSiteException catch (e) {
      log.error('getGalleriesFailed'.tr, e.message);
      snack(
        'getGalleriesFailed'.tr,
        e.message,
        isShort: true,
        onPressed: e.referLink == null ? null : () => launchUrlString(e.referLink!, mode: LaunchMode.externalApplication),
      );
      state.loadingState = LoadingState.error;
      updateSafely([loadingStateId]);
      return;
    } catch (e) {
      log.error('getGalleriesFailed'.tr, e.toString());
      snack('getGalleriesFailed'.tr, e.toString(), isShort: true);
      state.loadingState = LoadingState.error;
      updateSafely([loadingStateId]);
      return;
    }

    List<Gallery> galleries = await postHandleNewGalleries(galleryPage.galleries);

    state.galleries.addAll(galleries);
    _sortLoadedResults(galleries);
    state.totalCount = galleryPage.totalCount;
    state.nextGid = galleryPage.nextGid;
    state.favoriteSortOrder = galleryPage.favoriteSortOrder;

    state.loadingState = _pageLoadingState;

    updateSafely();
  }

  Future<void> jumpPage(DateTime dateTime) async {
    if (state.loadingState == LoadingState.loading) {
      return;
    }

    log.info('Jump page to $dateTime');

    state.galleries.clear();
    state.loadingState = LoadingState.loading;
    updateSafely();

    state.scrollController.jumpTo(0);

    GalleryPageInfo galleryPage;
    try {
      galleryPage = await getGalleryPage(nextGid: state.nextGid, prevGid: state.prevGid, seek: dateTime);
    } on DioException catch (e) {
      log.error('getGalleriesFailed'.tr, e.errorMsg);
      snack('getGalleriesFailed'.tr, e.errorMsg ?? '', isShort: true);
      state.loadingState = LoadingState.error;
      updateSafely([loadingStateId]);
      return;
    } on EHSiteException catch (e) {
      log.error('getGalleriesFailed'.tr, e.message);
      snack(
        'getGalleriesFailed'.tr,
        e.message,
        isShort: true,
        onPressed: e.referLink == null ? null : () => launchUrlString(e.referLink!, mode: LaunchMode.externalApplication),
      );
      state.loadingState = LoadingState.error;
      updateSafely([loadingStateId]);
      return;
    } catch (e) {
      log.error('getGalleriesFailed'.tr, e.toString());
      snack('getGalleriesFailed'.tr, e.toString(), isShort: true);
      updateSafely([loadingStateId]);
      return;
    }

    List<Gallery> galleries = await postHandleNewGalleries(galleryPage.galleries);

    state.galleries = galleries;
    _sortLoadedResults(galleries);
    state.totalCount = galleryPage.totalCount;
    state.prevGid = galleryPage.prevGid;
    state.nextGid = galleryPage.nextGid;
    state.favoriteSortOrder = galleryPage.favoriteSortOrder;
    state.galleryCollectionKey = Key(newUUID());

    state.seek = dateTime;

    state.loadingState = _pageLoadingState;

    updateSafely();
  }

  Future<void> handleTapJumpButton() async {
    DateTime? dateTime = await showDatePicker(
      context: Get.context!,
      initialDate: state.seek,
      currentDate: DateTime.now(),
      firstDate: DateTime(2007),
      lastDate: DateTime.now(),
      initialEntryMode: DatePickerEntryMode.calendarOnly,
    );

    if (dateTime != null) {
      jumpPage(dateTime);
    }
  }

  Future<void> handleTapFilterButton([EHSearchConfigDialogType searchConfigDialogType = EHSearchConfigDialogType.filter]) async {
    await state.searchConfigInitCompleter.future;

    Map<String, dynamic>? result = await Get.dialog(
      EHSearchConfigDialog(searchConfig: state.searchConfig, type: searchConfigDialogType),
    );

    if (result == null) {
      return;
    }

    SearchConfig searchConfig = result['searchConfig'];
    state.searchConfig = searchConfig;

    /// No need to save at search page
    if (useSearchConfig) {
      await saveSearchConfig(searchConfig);
    }

    handleClearAndRefresh();
  }

  void handleTapGalleryCard(Gallery gallery) async {
    toRoute(
      Routes.details,
      arguments: DetailsPageArgument(galleryUrl: gallery.galleryUrl, gallery: gallery),
    );
  }

  void handleLongPressCard(BuildContext context, Gallery gallery, {Offset? position}) async {}

  void handleSecondaryTapCard(BuildContext context, Gallery gallery, {Offset? position}) async {}

  Future<GalleryPageInfo> getGalleryPage({String? prevGid, String? nextGid, DateTime? seek}) async {
    log.info('$runtimeType get data, prevGid:$prevGid, nextGid:$nextGid');

    await state.searchConfigInitCompleter.future;

    final config = state.searchConfig.supportsLocalSearch ? state.searchConfig.copyWith() : state.searchConfig;
    final range = config.supportsLocalSearch ? config.window : SearchWindow.all;
    final ranged = range != SearchWindow.all;
    if (nextGid == null && prevGid == null) {
      _rankEpoch++;
      _utc = DateTime.now().toUtc();
      _rangeStopped = false;
      _countsPaused = false;
    }
    final epoch = _rankEpoch;
    final seen = <int>{};
    final cursors = <String?>{nextGid};
    final combined = <Gallery>[];
    String? cursor = nextGid;
    var pages = 0;
    if (ranged) _rangeStopped = false;
    try {
      do {
        if (ranged) scanPage.value = pages + 1;
        final initial = cursor == null && prevGid == null;
        final anchor = range.end(_utc).subtract(const Duration(days: 1));
        final page = await ehRequest.requestGalleryPage(
          prevGid: prevGid,
          nextGid: cursor,
          seek: initial && ranged && range.skip > 0 && (seek == null || seek.isAfter(anchor)) ? anchor : seek,
          searchConfig: config,
          parser: EHSpiderParser.galleryPage2GalleryPageInfo,
        );
        if (isClosed || epoch != _rankEpoch && _pendingSearch) break;
        if (!ranged) {
          await _enrichPage(config, page);
          return page;
        }
        final past = filterWindow(page.galleries, range, _utc, seen);
        await _enrichPage(config, page);
        combined.addAll(page.galleries);
        pages++;
        cursor = past || !cursors.add(page.nextGid) ? null : page.nextGid;
        if (cursor == null || pages >= 6 || combined.length >= 120 || prevGid != null || seek != null || isClosed || _rangeStopped || epoch != _rankEpoch)
          break;
        await Future<void>.delayed(const Duration(seconds: 1));
      } while (!isClosed && !_rangeStopped && epoch == _rankEpoch);
    } catch (_) {
      if (pages == 0) rethrow;
      _countsPaused = true;
      toast('sortIncomplete'.tr);
    } finally {
      if (!isClosed && epoch == _rankEpoch) scanPage.value = 0;
    }
    return GalleryPageInfo(galleries: combined, nextGid: cursor);
  }

  Future<void> _enrichPage(SearchConfig config, GalleryPageInfo page) async {
    final needPages = config.supportsLocalSearch && config.sort == SearchSort.pages && page.galleries.any((g) => g.pageCount == null);
    if (config.needsRatings || needPages) {
      final stats = <int, SearchStats>{};
      for (final batch in page.galleries.slices(25)) {
        if (isClosed || _pendingSearch) break;
        if (stats.isNotEmpty) {
          await Future.delayed(const Duration(seconds: 1));
        }
        stats.addAll(await ehRequest.requestGalleryMetadatas(
          list: batch.map((g) => (gid: g.gid, token: g.token)).toList(),
          parser: EHSpiderParser.searchStats,
        ));
      }
      for (final gallery in page.galleries) {
        gallery.pageCount ??= stats[gallery.gid]?.pages;
      }
      if (page.galleries.any((g) => (config.needsRatings && stats[g.gid]?.rating == null) || (needPages && g.pageCount == null))) {
        toast('sortIncomplete'.tr);
      }
      if (config.needsRatings) {
        applySearchRatings(page.galleries, stats, config.minimumRating);
      }
    }
  }

  LoadingState get _pageLoadingState {
    if (state.galleries.isEmpty &&
        (state.searchConfig.needsRatings || state.searchConfig.window != SearchWindow.all || (state.prevGid == null && state.nextGid == null))) {
      return LoadingState.noData;
    }
    return state.nextGid == null ? LoadingState.noMore : LoadingState.idle;
  }

  bool _fetchingMore = false;
  bool _pendingSearch = false;
  final scanPage = 0.obs;
  DateTime _utc = DateTime.now().toUtc();
  int _rankEpoch = 0;
  bool _rangeStopped = false, _countsPaused = false;
  bool get countsPaused => _countsPaused;
  bool get rangedSearch => allowLocalSort && state.searchConfig.window != SearchWindow.all;
  bool get counting => allowLocalSort && state.searchConfig.sort == SearchSort.favorites;
  final _counts = <int, ({DateTime time, int count})>{};
  Future<void> _favoriteQueue = Future.value();
  bool get allowLocalSort => state.searchConfig.supportsLocalSearch;

  void stopScan() {
    _rangeStopped = true;
    _countsPaused = true;
    _rankEpoch++;
    scanPage.value = 0;
    for (final g in state.galleries) {
      g.loadingFavorites = false;
    }
    updateSafely();
  }

  void resumeCounts() {
    _countsPaused = false;
    _sortLoadedResults(state.galleries.where((g) => g.searchFavorites == null).toList());
    updateSafely();
  }

  void _sortLoadedResults(List<Gallery> added) {
    if (!allowLocalSort) return;
    final sort = state.searchConfig.sort;
    if (sort != SearchSort.favorites) {
      sortSearchResults(state.galleries, sort);
      return;
    }
    final epoch = _rankEpoch;
    final now = DateTime.now();
    _counts.removeWhere((_, v) => now.difference(v.time) >= const Duration(minutes: 30));
    final batch = <Gallery>[];
    for (final g in added) {
      g.searchFavorites ??= _counts[g.gid]?.count;
      if (g.searchFavorites == null && !_countsPaused && !g.loadingFavorites) {
        g.loadingFavorites = true;
        batch.add(g);
      }
    }
    sortSearchResults(state.galleries, sort);
    if (batch.isEmpty) return;
    _favoriteQueue = _favoriteQueue.then((_) async {
      bool current() => !isClosed && epoch == _rankEpoch && counting && !_countsPaused;
      int done = 0;
      for (final g in batch) {
        if (!current() || !state.galleries.contains(g)) break;
        try {
          final count = await ehRequest.requestDetailPage(galleryUrl: g.galleryUrl.url, parser: EHSpiderParser.searchFavoriteCount);
          if (!current() || !state.galleries.contains(g)) break;
          g.searchFavorites = count;
          _counts[g.gid] = (time: DateTime.now(), count: count);
          if (_counts.length > 600) _counts.remove(_counts.keys.first);
          g.loadingFavorites = false;
          if (++done % 5 == 0 || done == 1 || done == batch.length) {
            sortSearchResults(state.galleries, sort);
            updateSafely();
          }
        } catch (e) {
          if (current()) {
            log.error('Favorite count lookup failed', e);
            stopScan();
            toast('sortIncomplete'.tr);
          }
          break;
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    });
  }

  Future<void> saveSearchConfig(SearchConfig searchConfig) async {
    await localConfigService.write(
      configKey: ConfigEnum.searchConfig,
      subConfigKey: searchConfigKey,
      value: jsonEncode(searchConfig),
    );
  }

  Future<List<Gallery>> postHandleNewGalleries(List<Gallery> galleries, {bool cleanDuplicate = true}) async {
    if (cleanDuplicate) {
      _cleanDuplicateGallery(galleries);
    }

    await _translateGalleryTagsIfNeeded(galleries);

    List<Gallery> filteredGalleries = await _filterByBlockingRules(galleries);

    if (preferenceSetting.preloadGalleryCover.isTrue) {
      for (Gallery gallery in galleries) {
        getNetworkImageData(gallery.cover.url, useCache: true);
      }
    }

    return filteredGalleries;
  }

  /// deal with the first and last page
  void _cleanDuplicateGallery(List<Gallery> newGalleries) {
    newGalleries.removeWhere((newGallery) => state.galleries.firstWhereOrNull((e) => e.galleryUrl == newGallery.galleryUrl) != null);
  }

  Future<List<Gallery>> _filterByBlockingRules(List<Gallery> newGalleries) async {
    if (newGalleries.isEmpty) {
      return newGalleries;
    }

    // if all galleries are filtered, we keep the first one to indicate it
    List<Gallery> filteredGalleries = await localBlockRuleService.executeRules(newGalleries);
    if (filteredGalleries.isNotEmpty) {
      return filteredGalleries;
    } else {
      return newGalleries.sublist(0, 1).map((g) => g..blockedByLocalRules = true).toList();
    }
  }

  Future<void> _translateGalleryTagsIfNeeded(List<Gallery> galleries) async {
    await Future.wait(galleries.map((gallery) {
      return tagTranslationService.translateTagsIfNeeded(gallery.tags);
    }).toList());
  }
}
