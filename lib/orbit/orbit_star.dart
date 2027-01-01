import 'dart:math' as math;

import '../services/api_service/catalog.dart';
import 'orbit_mark.dart';

part 'orbit_star_marks.dart';

/// How a star moves while an agent uses it.
enum OrbitStarForm {
  /// Its mark comes out of noise and sinks back, as a picture is made.
  develop,

  /// Its mark stands, and light runs along it.
  think,

  /// A line that swings like a voice.
  speak,

  /// Light going round: everything that has nothing of its own.
  circle,
}

/// A program that runs on the same computer as the agents. It is a quiet star
/// until one of them uses it.
class OrbitStar {
  const OrbitStar({
    required this.id,
    required this.label,
    this.kind = '',
    this.provider,
    this.app,
    this.tasks = const [],
  });

  OrbitStar.of(LocalService service)
    : id = service.id,
      label = service.label,
      kind = service.kind,
      provider = service.provider,
      app = service.app,
      tasks = service.tasks;

  final String id, label, kind;

  /// The provider whose models it serves, when agents think with it.
  final String? provider;

  /// The app that reaches it, and what that app can have it do.
  final String? app;
  final List<String> tasks;

  bool get isUsable => provider != null || tasks.isNotEmpty;

  /// At most this many are shown, half of them on either side. Hardly any
  /// computer runs more of them at once.
  static const int most = 4;

  OrbitStarForm get form => switch (kind) {
    'image' => OrbitStarForm.develop,
    'voice' => OrbitStarForm.speak,
    _ when mark != null => OrbitStarForm.think,
    _ => OrbitStarForm.circle,
  };

  static final Map<String, OrbitMark> _marks = {};

  /// The mark of the well-known ones. The others have only their light.
  OrbitMark? get mark {
    final data = _starMarks[id];
    return data == null ? null : _marks[id] ??= OrbitMark.of(data);
  }

  /// Of low saturation, like the strands.
  List<int> get rgb =>
      _colors[id] ??
      const {
        'image': [176, 160, 196],
        'voice': [196, 160, 150],
        'chat': [172, 180, 186],
        'memory': [188, 150, 164],
      }[kind] ??
      const [176, 176, 168];

  static const _colors = {
    'comfyui': [186, 190, 132],
    'sdwebui': [184, 160, 146],
    'ollama': [214, 214, 210],
    'lmstudio': [150, 146, 200],
    'vllm': [200, 174, 126],
    'n8n': [200, 142, 150],
    'jupyter': [204, 156, 116],
    'homeassistant': [132, 176, 200],
    'searxng': [134, 156, 204],
    'qdrant': [198, 140, 152],
  };

  /// The [most] worth showing: those an agent is using right now ([busy]), then
  /// those that serve the model of an agent on screen.
  static List<OrbitStar> choose(
    Iterable<OrbitStar> all, {
    Set<String> providers = const {},
    Set<String> busy = const {},
  }) {
    int rank(OrbitStar s) => busy.contains(s.id)
        ? 0
        : providers.contains(s.provider)
        ? 1
        : s.tasks.isNotEmpty
        ? 2
        : s.isUsable
        ? 3
        : 4;
    final order = all.indexed.toList()
      ..sort((a, b) {
        final better = rank(a.$2) - rank(b.$2);
        return better != 0 ? better : a.$1 - b.$1;
      });
    // Their places follow their names, so that they do not change them.
    return [for (final (_, star) in order.take(most)) star]
      ..sort((a, b) => a.id.compareTo(b.id));
  }
}

/// An agent using something: an app, or the model it thinks with.
class OrbitUse {
  const OrbitUse({this.app, this.service, this.task, required this.begins});

  /// Reads which service and which task a written command names.
  factory OrbitUse.of(
    String app,
    Map<String, dynamic> command, {
    required bool begins,
  }) {
    String? read(String key) {
      for (final part in [command['action'], command['params'], command]) {
        if (part is Map && part[key] is String) return part[key] as String;
      }
      return null;
    }

    return OrbitUse(
      app: app,
      service: read('service'),
      task: read('action'),
      begins: begins,
    );
  }

  /// Null when it is the model itself.
  final String? app;
  final String? service, task;
  final bool begins;

  /// The star that is meant, if it is one of [stars].
  OrbitStar? among(Iterable<OrbitStar> stars, String? modelRef) {
    for (final star in stars) {
      if (app == null) {
        final provider = star.provider;
        if (provider != null && (modelRef ?? '').startsWith('$provider::')) {
          return star;
        }
      } else if (star.app == app &&
          ((service ?? '').isEmpty
              ? star.tasks.contains(task)
              : star.id == service)) {
        return star;
      }
    }
    return null;
  }
}

/// A moving line for a star without a mark, or for one that speaks. Gives the
/// place for [u] (0..1 along the line) at time [t] in -0.5..0.5, and its light.
(double, double, double) orbitStarLine(OrbitStarForm form, double u, double t) {
  if (form == OrbitStarForm.speak) {
    final swell = math.pow(math.sin(math.pi * u), 1.6).toDouble();
    final loud = .6 + .4 * math.sin(t * 1.3) * math.sin(t * .7 + 1);
    final y =
        swell *
        loud *
        .36 *
        (.62 * math.sin(u * 23 - t * 5.2) + .38 * math.sin(u * 41 + t * 3.7));
    return ((u - .5) * 1.25, y, .25 + .75 * swell);
  }
  if (form == OrbitStarForm.develop) {
    // A frame, with more light where it is being drawn.
    final side = (u * 4).floor() % 4, along = u * 4 % 1 - .5;
    final (x, y) = switch (side) {
      0 => (along, .5),
      1 => (.5, -along),
      2 => (-along, -.5),
      _ => (-.5, along),
    };
    return (x * .78, y * .78, .7);
  }
  final a = u * 2 * math.pi, gone = (t * .32 - u) % 1;
  return (.4 * math.cos(a), .4 * math.sin(a), .22 + .9 * math.exp(-gone * 5));
}
