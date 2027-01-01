import 'dart:math' as math;
import 'dart:typed_data';

part 'orbit_marks.dart';

/// Who makes the model an agent runs on. It gives the agent's strand its colour
/// and the figure that forms when the agent enters or leaves.
///
/// Models come from everywhere, also through platforms that serve many makers.
/// Well-known makers have their own mark; everybody else is [other] and gets a
/// neutral one.
enum OrbitMaker {
  claude('Claude', [201, 138, 110], 'claude anthropic'),
  chatGpt('ChatGPT', [226, 227, 224], 'gpt chatgpt openai codex'),
  gemini('Gemini', [163, 146, 198], 'gemini gemma google'),
  deepSeek('DeepSeek', [118, 144, 196], 'deepseek'),
  kimi('Kimi', [142, 184, 178], 'kimi moonshot moonshotai'),
  amazon('Amazon', [204, 162, 104], 'nova titan amazon aws bedrock'),
  meta('Meta', [130, 160, 190], 'llama meta'),
  mistral(
    'Mistral',
    [212, 152, 96],
    'mistral mistralai mixtral ministral codestral devstral magistral pixtral',
  ),
  qwen('Qwen', [148, 138, 202], 'qwen qwq qvq tongyi alibaba'),
  grok('Grok', [170, 176, 186], 'grok xai x-ai'),
  nvidia('NVIDIA', [150, 176, 112], 'nemotron nvidia'),
  cohere('Cohere', [198, 146, 134], 'cohere command-r command-a aya'),
  miniMax('MiniMax', [204, 138, 148], 'minimax abab'),
  zhipu('Z.ai', [128, 152, 204], 'glm zhipu zhipuai z-ai zai thudm'),
  byteDance('ByteDance', [132, 176, 204], 'doubao bytedance seed'),
  tencent('Tencent', [128, 164, 206], 'hunyuan tencent'),
  stepFun('StepFun', [156, 168, 204], 'stepfun step'),
  xiaomi('Xiaomi', [210, 146, 104], 'mimo xiaomi'),
  microsoft('Microsoft', [150, 180, 176], 'phi microsoft mai wizardlm'),
  perplexity('Perplexity', [120, 172, 176], 'sonar perplexity'),
  baidu('Baidu', [136, 150, 206], 'ernie baidu wenxin'),
  other('', [172, 168, 156], '');

  const OrbitMaker(this.label, this.rgb, this._words);

  final String label;

  /// The signature colour, always of low saturation.
  final List<int> rgb;
  final String _words;

  static final Map<OrbitMaker, RegExp> _names = {
    for (final maker in values)
      if (maker._words.isNotEmpty)
        maker: RegExp(
          '(?:^|[^a-z])(?:${maker._words.replaceAll(' ', '|')})'
          '(?![a-z])',
        ),
  };

  static OrbitMaker? _in(String text, {bool start = false}) {
    for (final MapEntry(:key, :value) in _names.entries) {
      final found = value.firstMatch(text);
      if (found != null && (!start || found.start == 0)) return key;
    }
    return null;
  }

  /// Reads the maker from a `provider::model` reference.
  ///
  /// The model decides, because one platform serves the models of many makers.
  /// Those platforms write `maker/model`. Behind a maker nobody knows, only a
  /// model name that begins with a known one counts: `x/llama-4` is a copy of
  /// Meta's model, `x/hermes-llama` is something of its own.
  static OrbitMaker of(String? modelRef) {
    final parts = (modelRef ?? '').toLowerCase().split('::');
    final path = parts.last.split('/');
    if (path.length > 1) {
      return _in(path[path.length - 2]) ?? _in(path.last, start: true) ?? other;
    }
    return _in(path.last) ??
        (parts.length > 1 ? _in(parts.first) : null) ??
        other;
  }

  /// The colour of the [nth] strand (from 0) with this maker on screen: the
  /// signature colour first, then neighbours of it.
  List<int> shade(int nth) {
    if (nth == 0) return rgb;
    if (this == other) return _plain[nth % _plain.length];
    final (red, green, blue, dim) = _shades[(nth - 1) % _shades.length];
    return [
      for (final (part, factor) in [
        (rgb[0], red),
        (rgb[1], green),
        (rgb[2], blue),
      ])
        (part * factor * dim).round().clamp(0, 255),
    ];
  }

  static const _shades = [
    (1.0, .92, .99, .9),
    (1.0, 1.16, 1.18, 1.02),
    (1.0, 1.05, 1.28, .88),
    (1.0, 1.22, 1.32, 1.04),
  ];

  static const _plain = [
    [172, 168, 156],
    [156, 172, 146],
    [186, 152, 158],
    [190, 178, 142],
    [150, 166, 176],
  ];

  static final Map<OrbitMaker, List<Float32List>> _outlines = {};
  static final Map<OrbitMaker, Float32List> _areas = {};

  /// Closed lines of the mark, each [markPoints] points as x, y in -0.5..0.5
  /// with y upwards.
  List<Float32List> get outline => _outlines[this] ??= _outline();

  /// Points spread evenly over the mark's area, as x, y pairs.
  Float32List get area => _areas[this] ??= _area();

  List<Float32List> _outline() {
    final data = _markData[name];
    if (data == null) {
      // No mark of its own: a core and two orbits crossing around it.
      Float32List loop(double long, double short, double tilt) {
        final c = math.cos(tilt), s = math.sin(tilt);
        return Float32List.fromList([
          for (var k = 0; k < markPoints; k++)
            for (final up in const [false, true])
              () {
                final a = k / markPoints * 2 * math.pi;
                final x = long * math.cos(a), y = short * math.sin(a);
                return up ? x * s + y * c : x * c - y * s;
              }(),
        ]);
      }

      return [
        loop(.1, .1, 0),
        for (final tilt in const [.62, -.62]) ...[
          loop(.49, .2, tilt),
          loop(.455, .165, tilt),
        ],
      ];
    }
    const letters =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    return [
      for (final line in data)
        Float32List.fromList([
          for (var k = 0; k < line.length; k += 2)
            (letters.indexOf(line[k]) * 64 + letters.indexOf(line[k + 1])) /
                    4095 -
                .5,
        ]),
    ];
  }

  Float32List _area() {
    const rows = 72;
    final points = <double>[];
    for (var row = 0; row < rows; row++) {
      final y = (row + .5) / rows - .5, cuts = <double>[];
      for (final line in outline) {
        for (var k = 0; k < markPoints; k++) {
          final n = (k + 1) % markPoints;
          final y0 = line[k * 2 + 1], y1 = line[n * 2 + 1];
          if ((y0 > y) == (y1 > y)) continue;
          final x0 = line[k * 2], x1 = line[n * 2];
          cuts.add(x0 + (y - y0) / (y1 - y0) * (x1 - x0));
        }
      }
      cuts.sort();
      for (var i = 0; i + 1 < cuts.length; i += 2) {
        for (var x = cuts[i] + .5 / rows; x < cuts[i + 1]; x += 1 / rows) {
          points
            ..add(x)
            ..add(y);
        }
      }
    }
    return Float32List.fromList(points);
  }
}

const int markPoints = 160;
