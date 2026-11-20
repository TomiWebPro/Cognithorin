import 'dart:collection';

class CacheEntry<T> {
  final T data;
  final DateTime expiresAt;

  /// The group this entry was stored under, used by [DataCache.invalidateGroup].
  ///
  /// Keys are opaque names like `settings:agents` / `stats:agents`, so neither
  /// a key-prefix nor a key-suffix match can reliably identify a group (the
  /// latter would purge `stats:agents` when invalidating `agents`). Store the
  /// group explicitly at write time so invalidation is unambiguous.
  final String? group;

  CacheEntry(this.data, this.expiresAt, {this.group});

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

class DataCache {
  static final DataCache _instance = DataCache._();
  static DataCache get instance => _instance;

  DataCache._();

  final _cache = HashMap<String, CacheEntry<dynamic>>();

  static const _ttls = <String, Duration>{
    'agents': Duration(seconds: 30),
    'providers': Duration(seconds: 30),
    'apps': Duration(seconds: 30),
    'stats': Duration(seconds: 60),
    'runtimes': Duration(seconds: 10),
    'security': Duration(seconds: 60),
    'context': Duration(seconds: 10),
    'time_config': Duration(seconds: 30),
    'notes': Duration(seconds: 15),
    'alarms': Duration(seconds: 15),
    'diary': Duration(seconds: 15),
  };

  T? get<T>(String key) {
    final entry = _cache[key];
    if (entry == null) return null;
    if (entry.isExpired) {
      _cache.remove(key);
      return null;
    }
    return entry.data as T;
  }

  void set<T>(String key, T data, {String? group}) {
    final ttl = group != null && _ttls.containsKey(group)
        ? _ttls[group]!
        : const Duration(seconds: 30);
    _cache[key] = CacheEntry(
      data,
      DateTime.now().add(ttl),
      group: group,
    );
  }

  void invalidate(String key) {
    _cache.remove(key);
  }

  /// Remove every entry stored with [group] (the same value passed to [set]).
  ///
  /// Previously this matched keys with a `'$group:'` prefix. Callers store
  /// group-tagged data under keys such as `settings:agents` and
  /// `settings:providers`, which never start with `agents:`/`providers:`, so
  /// agent/provider mutations left stale rows cached for the full TTL and they
  /// reappeared on the next screen load. Matching the stored group value fixes
  /// that without the ambiguity of a key-suffix heuristic.
  void invalidateGroup(String group) {
    _cache.removeWhere((_, entry) => entry.group == group);
  }

  void invalidateAll() {
    _cache.clear();
  }

  T? getOrSet<T>(String key, T Function() fetcher, {String? group}) {
    final cached = get<T>(key);
    if (cached != null) return cached;
    final data = fetcher();
    set(key, data, group: group);
    return data;
  }
}
