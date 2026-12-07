import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

abstract class CommonListController<R, T> extends CommonController<R, T> {
  int page = 1;
  bool isEnd = false;
  bool? hasFooter;

  final RxnString loadMoreError = RxnString();
  final RxBool isLoadingMore = false.obs;

  @override
  Rx<LoadingState<List<T>?>> loadingState =
      LoadingState<List<T>?>.loading().obs;

  void handleListResponse(List<T> dataList) {}

  List<T>? getDataList(R response) {
    return response as List<T>?;
  }

  void checkIsEnd(int length) {}

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isLoading || (!isRefresh && isEnd)) return;
    isLoading = true;
    loadMoreError.value = null;
    if (!isRefresh) {
      isLoadingMore.value = true;
    }
    try {
      final LoadingState<R> res = await customGetData();
      if (res case Success(:final response)) {
        if (!customHandleResponse(isRefresh, res)) {
          final dataList = getDataList(response);
          if (dataList == null || dataList.isEmpty) {
            isEnd = true;
            if (isRefresh) {
              loadingState.value = Success(dataList);
            } else if (hasFooter == true) {
              loadingState.refresh();
            }
            return;
          }
          handleListResponse(dataList);
          if (isRefresh) {
            checkIsEnd(dataList.length);
            loadingState.value = Success(dataList);
          } else if (loadingState.value case Success(:final response)) {
            response!.addAll(dataList);
            checkIsEnd(response.length);
            loadingState.refresh();
          }
        }
        page++;
      } else {
        final errMsg = res is Error ? res.errMsg : null;
        if (isRefresh) {
          if (!handleError(errMsg)) {
            loadingState.value = res as Error;
          }
        } else {
          loadMoreError.value = (errMsg != null && errMsg.isNotEmpty)
              ? errMsg
              : '加载失败';
        }
      }
    } finally {
      isLoading = false;
      isLoadingMore.value = false;
    }
  }

  @override
  Future<void> onRefresh() {
    page = 1;
    isEnd = false;
    loadMoreError.value = null;
    return super.onRefresh();
  }

  @override
  Future<void> onReload() {
    loadingState.value = LoadingState<List<T>?>.loading();
    return super.onReload();
  }

  Widget buildLoadMoreFooter() {
    return SliverToBoxAdapter(
      child: Obx(() {
        final loading = isLoadingMore.value;
        final errMsg = loadMoreError.value;
        if (loading) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        if (errMsg != null) {
          return Builder(
            builder: (context) {
              final colorScheme = ColorScheme.of(context);
              return Material(
                type: .transparency,
                child: InkWell(
                  onTap: onLoadMore,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.refresh,
                          size: 16,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '加载失败，点击重试',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        }
        return const SizedBox.shrink();
      }),
    );
  }
}
