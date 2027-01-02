import 'orbit_maker.dart';

/// How large a model is. It decides how thick, bright and calm a strand is.
enum OrbitSize {
  light(width: .6, glow: .62, speed: 1.5, sway: 1),
  medium(width: .84, glow: .8, speed: 1.18, sway: .42),
  large(width: 1.16, glow: 1.12, speed: 1, sway: .12);

  const OrbitSize({
    required this.width,
    required this.glow,
    required this.speed,
    required this.sway,
  });

  final double width;
  final double glow;
  final double speed;

  /// How much the strand moves on its own, so the helix never looks too even.
  final double sway;

  /// The lightest of all: preferred over other [light] models as the comet.
  static const _tiny = {'nano', 'micro', 'lite', 'tiny'};
  static const _light = {
    'haiku',
    'luna',
    'mini',
    'flash',
    'small',
    'instant',
    'air',
    'turbo',
  };
  static const _large = {
    'opus',
    'fable',
    'mythos',
    'astra',
    'pro',
    'ultra',
    'large',
    'max',
  };

  static final _split = RegExp('[^a-z0-9]+');
  static final _billions = RegExp(r'^e?(\d+)b$');

  /// Reads the size from the words of a model name; a name that says nothing
  /// about it counts as [medium].
  static OrbitSize of(String? modelRef) => switch (weight(modelRef)) {
    0 || 1 => light,
    2 => medium,
    _ => large,
  };

  /// 0 (lightest) to 3 (largest).
  static int weight(String? modelRef) {
    final words = (modelRef ?? '')
        .toLowerCase()
        .split('::')
        .last
        .split(_split)
        .toSet();
    if (words.any(_tiny.contains)) return 0;
    if (words.any(_light.contains)) return 1;
    if (words.any(_large.contains)) return 3;
    // Open models often say how many billion parameters they have.
    for (final word in words) {
      final billions = int.tryParse(_billions.firstMatch(word)?.group(1) ?? '');
      if (billions == null) continue;
      return billions <= 4
          ? 0
          : (billions <= 14 ? 1 : (billions < 200 ? 2 : 3));
    }
    return 2;
  }
}

/// An agent as the picture needs it, or the person who joined them.
class OrbitAgent {
  const OrbitAgent({required this.id, required this.name, this.modelRef})
    : ink = null;

  /// The person in front of the screen, as one more strand of the colour [ink].
  const OrbitAgent.human({required this.name, required List<int> this.ink})
    : id = humanId,
      modelRef = null;

  /// No agent has an id like this: theirs are letters and digits.
  static const String humanId = '~human';
  bool get isHuman => id == humanId;

  final String id;
  final String name;

  /// `provider::model`, as stored by the backend.
  final String? modelRef;

  /// The colour a person chose. An agent's comes from its [maker].
  final List<int>? ink;

  OrbitMaker get maker => OrbitMaker.of(modelRef);
  OrbitSize get size => OrbitSize.of(modelRef);
  int get weight => OrbitSize.weight(modelRef);

  /// The model as written in settings, without its provider and owner.
  String get model => (modelRef ?? '').split('::').last.split('/').last;
}

/// At most this many agents fly as comets. With four strands that makes six
/// agents on screen, with three it makes five; the person comes on top.
const int mostComets = 2;

/// Chooses who twists together and who flies beside them as a comet.
///
/// [agents] come in order of importance. At most [maxStrands] twist together;
/// the lightest of the others become comets, so a large model never does while
/// a lighter one is on screen. Among equals, [before] (the comets so far) stay
/// comets, so that nobody changes places without a reason.
({List<OrbitAgent> strands, List<OrbitAgent> comets}) castOrbit(
  List<OrbitAgent> agents, {
  required int maxStrands,
  required int maxComets,
  Set<String> before = const {},
}) {
  final shown = agents.take(maxStrands + maxComets).toList();
  final comets = <OrbitAgent>[];
  while (shown.length > maxStrands) {
    var pick = shown.last;
    for (final agent in shown.reversed) {
      final lighter = pick.weight - agent.weight;
      final stays = before.contains(agent.id) && !before.contains(pick.id);
      if (lighter > 0 || lighter == 0 && stays) pick = agent;
    }
    shown.remove(pick);
    comets.add(pick);
  }
  // A lasting order, so that strands do not change places between two polls.
  int byId(OrbitAgent a, OrbitAgent b) => a.id.compareTo(b.id);
  return (strands: shown..sort(byId), comets: comets..sort(byId));
}
