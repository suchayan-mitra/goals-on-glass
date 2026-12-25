/// A change to the local board that must reach the disk even if its screen is
/// closed first, for example by a notification in a host app. The next editor
/// waits for it, so it never starts from an older board and saves over it.
class Unfinished {
  static Future<void>? _work;
  static bool get any => _work != null;

  static Future<void> wait() async {
    while (_work != null) {
      await _work;
    }
  }

  static Future<T> track<T>(Future<T> work) {
    final before = _work;
    late final Future<void> settled;
    settled =
        Future.wait<void>([
          ?before,
          work.then<void>((_) {}, onError: (_) {}),
        ]).whenComplete(() {
          if (identical(_work, settled)) _work = null;
        });
    _work = settled;
    return work;
  }
}
