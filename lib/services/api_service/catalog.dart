/// What providers offer, and what runs on the backend's own computer.
library;

List<String> _strings(Object? value) =>
    value is List ? [for (final v in value) '$v'] : const [];

String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

double? _number(Object? value) => value is num ? value.toDouble() : null;

/// One model in a provider's current list.
class CatalogModel {
  const CatalogModel({
    required this.id,
    required this.name,
    this.description,
    this.kind = 'chat',
    this.tier,
    this.input,
    this.output,
    this.context,
    this.maxOutput,
    this.released,
    this.rank,
    this.free = false,
    this.openWeights = false,
    this.added = false,
    this.usable = true,
  });

  CatalogModel.fromJson(Map<String, dynamic> json)
    : id = '${json['id']}',
      name = _text(json['name']) ?? '${json['id']}',
      description = _text(json['description']),
      kind = _text(json['kind']) ?? 'other',
      tier = _text(json['tier']),
      input = _number(json['input']),
      output = _number(json['output']),
      context = _number(json['context'])?.toInt(),
      maxOutput = _number(json['max_output'])?.toInt(),
      released = _text(json['released']),
      rank = _number(json['rank'])?.toInt(),
      free = json['free'] == true,
      openWeights = json['open_weights'] == true,
      added = json['added'] == true,
      usable = json['usable'] != false;

  final String id, name;
  final String? description;

  /// `chat`, `image`, `video`, `audio`, `embedding` or `other`.
  final String kind;

  /// `flagship`, `second`, `flash` or `flash-lite`, read from the name.
  final String? tier;

  /// US dollars per million tokens.
  final double? input, output;
  final int? context, maxOutput;
  final String? released;

  /// 1 is the most used one.
  final int? rank;
  final bool free, openWeights;

  /// Whether the provider has it already, and whether agents can use it.
  final bool added, usable;
}

class ModelCatalog {
  const ModelCatalog({
    required this.provider,
    this.source = '',
    this.models = const [],
  });

  ModelCatalog.fromJson(Map<String, dynamic> json)
    : provider = '${json['provider']}',
      source = _text(json['source']) ?? '',
      models = [
        for (final m in json['models'] as List? ?? const [])
          if (m is Map<String, dynamic>) CatalogModel.fromJson(m),
      ];

  /// Where the list comes from: `openrouter`, `local`, `models.dev`, `own`, …
  final String provider, source;
  final List<CatalogModel> models;
}

/// A program for models, pictures, voices or other things that answers on the
/// same computer as the backend.
class LocalService {
  const LocalService({
    required this.id,
    required this.label,
    this.kind = '',
    this.models = const [],
    this.added = const [],
    this.provider,
    this.app,
    this.tasks = const [],
    this.connectable = false,
  });

  LocalService.fromJson(Map<String, dynamic> json)
    : id = '${json['id']}',
      label = _text(json['label']) ?? '${json['id']}',
      kind = _text(json['kind']) ?? '',
      models = _strings(json['models']),
      added = _strings(json['added']),
      provider = _text(json['provider']),
      app = _text(json['app']),
      tasks = _strings(json['tasks']),
      connectable = json['connectable'] == true;

  final String id, label, kind;

  /// Its models, and those of them a provider has already.
  final List<String> models, added;

  /// The provider that talks to it, if there is one.
  final String? provider;

  /// The app through which agents reach it, and for what.
  final String? app;
  final List<String> tasks;

  /// Whether its models can answer agents.
  final bool connectable;
}
