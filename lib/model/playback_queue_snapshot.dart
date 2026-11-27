import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

/// Queue, cursor and active modes, independent of file paths.
class PlaybackQueueSnapshot {
  PlaybackQueueSnapshot({
    required List<String> trackIds,
    required List<int> shuffleOrder,
    required this.index,
    required this.positionMs,
    this.shuffleEnabled,
    this.repeatMode,
  }) : trackIds = List.unmodifiable(trackIds),
       shuffleOrder = List.unmodifiable(shuffleOrder);

  final List<String> trackIds;
  final List<int> shuffleOrder;
  final int index;
  final int positionMs;
  // Null in older snapshots: fall back to the saved global preferences.
  final bool? shuffleEnabled;
  final AudioServiceRepeatMode? repeatMode;

  Map<String, Object> toJson() => {
    'trackIds': trackIds,
    'shuffleOrder': shuffleOrder,
    'index': index,
    'positionMs': positionMs,
    'shuffleEnabled': ?shuffleEnabled,
    'repeatMode': ?repeatMode?.name,
  };

  static PlaybackQueueSnapshot? fromJson(Object? value) {
    if (value is! Map) return null;
    final ids = value['trackIds'];
    final order = value['shuffleOrder'];
    final index = value['index'];
    final position = value['positionMs'];
    if (ids is! List ||
        ids.isEmpty ||
        ids.any((id) => id is! String) ||
        order is! List ||
        order.any((i) => i is! int) ||
        index is! int ||
        index < 0 ||
        index >= ids.length ||
        position is! int ||
        position < 0) {
      return null;
    }
    final permutation = order.cast<int>();
    if (!validPermutation(permutation, ids.length)) return null;
    return PlaybackQueueSnapshot(
      trackIds: ids.cast<String>(),
      shuffleOrder: permutation,
      index: index,
      positionMs: position,
      shuffleEnabled: value['shuffleEnabled'] is bool
          ? value['shuffleEnabled'] as bool
          : null,
      repeatMode: switch (value['repeatMode']) {
        'none' => AudioServiceRepeatMode.none,
        'one' => AudioServiceRepeatMode.one,
        'all' => AudioServiceRepeatMode.all,
        _ => null,
      },
    );
  }

  /// Drop removed library items without losing the surviving playback order.
  PlaybackQueueSnapshot? retaining(Set<String> available) {
    final kept = <int, int>{};
    final ids = <String>[];
    for (var i = 0; i < trackIds.length; i++) {
      if (available.contains(trackIds[i])) {
        kept[i] = ids.length;
        ids.add(trackIds[i]);
      }
    }
    if (ids.isEmpty) return null;
    final next = kept[index];
    return PlaybackQueueSnapshot(
      trackIds: ids,
      shuffleOrder: shuffleOrder
          .where(kept.containsKey)
          .map((i) => kept[i]!)
          .toList(),
      index: next ?? 0,
      positionMs: next == null ? 0 : positionMs,
      shuffleEnabled: shuffleEnabled,
      repeatMode: repeatMode,
    );
  }
}

bool validPermutation(List<int> order, int length) =>
    order.length == length &&
    order.toSet().length == length &&
    order.every((i) => i >= 0 && i < length);

/// just_audio initially shuffles a newly loaded sequence. Restore the saved
/// permutation on that first call, then use its normal non-repeating shuffle.
class RestoredShuffleOrder extends DefaultShuffleOrder {
  RestoredShuffleOrder(List<int>? order)
    : _restored = order == null ? null : List.of(order);
  void restoreNext(List<int> order) => _restored = List.of(order);
  List<int>? _restored;
  @override
  void shuffle({int? initialIndex}) {
    final restored = _restored;
    _restored = null;
    if (restored != null && validPermutation(restored, indices.length)) {
      indices
        ..clear()
        ..addAll(restored);
    } else {
      super.shuffle(initialIndex: initialIndex);
    }
  }
}
