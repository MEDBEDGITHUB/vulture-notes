import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/agent_panel/agent_panel_source.dart';
import 'package:butterfly/views/agent_panel/notebook_agent_source.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Supported BYOK / local LLM providers for the Reader panel.
enum LlmProvider {
  none('none'),
  gemini('gemini'),
  openaiCompatible('openai_compatible'),
  ollama('ollama');

  final String wireName;
  const LlmProvider(this.wireName);

  static LlmProvider fromWireName(String? raw) {
    for (final provider in values) {
      if (provider.wireName == raw) return provider;
    }
    return LlmProvider.none;
  }

  String displayName({bool isRu = false}) {
    return switch (this) {
      LlmProvider.none => isRu ? 'Офлайн' : 'Offline',
      LlmProvider.gemini => 'Gemini',
      LlmProvider.openaiCompatible =>
        isRu ? 'OpenAI-совм.' : 'OpenAI-compatible',
      LlmProvider.ollama => 'Ollama',
    };
  }

  String get defaultBaseUrl {
    return switch (this) {
      LlmProvider.none => '',
      LlmProvider.gemini => 'https://generativelanguage.googleapis.com',
      LlmProvider.openaiCompatible => 'https://api.openai.com',
      LlmProvider.ollama => 'http://localhost:11434',
    };
  }

  String get defaultModel {
    return switch (this) {
      LlmProvider.none => '',
      LlmProvider.gemini => 'gemini-2.5-flash',
      LlmProvider.openaiCompatible => 'gpt-4o-mini',
      LlmProvider.ollama => 'llama3.2',
    };
  }
}

/// Persisted configuration for BYOK / local LLM reasoning in the Reader panel.
@immutable
class LlmConfig {
  final LlmProvider provider;
  final String apiKey;
  final String baseUrl;
  final String model;

  const LlmConfig({
    this.provider = LlmProvider.none,
    this.apiKey = '',
    this.baseUrl = '',
    this.model = '',
  });

  static const LlmConfig offline = LlmConfig();

  String get effectiveBaseUrl {
    final trimmed = baseUrl.trim();
    return trimmed.isNotEmpty ? trimmed : provider.defaultBaseUrl;
  }

  String get effectiveModel {
    final trimmed = model.trim();
    return trimmed.isNotEmpty ? trimmed : provider.defaultModel;
  }

  bool get isConfigured {
    return switch (provider) {
      LlmProvider.none => false,
      LlmProvider.gemini =>
        apiKey.trim().isNotEmpty &&
            effectiveBaseUrl.isNotEmpty &&
            effectiveModel.isNotEmpty,
      LlmProvider.openaiCompatible =>
        effectiveBaseUrl.isNotEmpty &&
            effectiveModel.isNotEmpty &&
            (apiKey.trim().isNotEmpty ||
                !effectiveBaseUrl.startsWith('https://api.openai.com')),
      LlmProvider.ollama =>
        effectiveBaseUrl.isNotEmpty && effectiveModel.isNotEmpty,
    };
  }

  LlmConfig copyWith({
    LlmProvider? provider,
    String? apiKey,
    String? baseUrl,
    String? model,
  }) {
    return LlmConfig(
      provider: provider ?? this.provider,
      apiKey: apiKey ?? this.apiKey,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
    );
  }

  Map<String, dynamic> toJson() => {
    'provider': provider.wireName,
    'apiKey': apiKey,
    'baseUrl': baseUrl,
    'model': model,
  };

  factory LlmConfig.fromJson(Map<String, dynamic> json) {
    return LlmConfig(
      provider: LlmProvider.fromWireName(json['provider'] as String?),
      apiKey: (json['apiKey'] as String?) ?? '',
      baseUrl: (json['baseUrl'] as String?) ?? '',
      model: (json['model'] as String?) ?? '',
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LlmConfig &&
        other.provider == provider &&
        other.apiKey == apiKey &&
        other.baseUrl == baseUrl &&
        other.model == model;
  }

  @override
  int get hashCode => Object.hash(provider, apiKey, baseUrl, model);
}

/// Singleton store for [LlmConfig] persisted in [SharedPreferences] with safe
/// fallback for headless/test environments.
class LlmSettingsStore {
  static final LlmSettingsStore instance = LlmSettingsStore._();

  static const String prefsKey = 'vulture_llm_config';

  final ValueNotifier<LlmConfig> config = ValueNotifier<LlmConfig>(
    LlmConfig.offline,
  );

  bool _loaded = false;

  LlmSettingsStore._();

  LlmConfig get current => config.value;

  bool get isLoaded => _loaded;

  Future<LlmConfig> ensureLoaded() async {
    if (_loaded) return config.value;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          config.value = LlmConfig.fromJson(decoded);
        }
      }
    } catch (_) {
      // Safe fallback when SharedPreferences plugin is unavailable.
    }
    return config.value;
  }

  Future<void> save(LlmConfig next) async {
    _loaded = true;
    config.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(next.toJson()));
    } catch (_) {
      // Keep in-memory state even if persistence fails.
    }
  }

  @visibleForTesting
  void resetForTest() {
    _loaded = false;
    config.value = LlmConfig.offline;
  }
}

/// Minimal HTTP response wrapper used by [HttpAgentLlmBackend].
@immutable
class LlmHttpResponse {
  final int statusCode;
  final String body;

  const LlmHttpResponse({required this.statusCode, required this.body});
}

/// Injectable HTTP POST hook so unit tests can exercise all providers offline.
typedef LlmHttpPost = Future<LlmHttpResponse> Function(
  Uri uri, {
  required Map<String, String> headers,
  required String body,
  required Duration timeout,
});

/// Zero-dependency HTTP implementation of [AgentLlmBackend] supporting
/// Gemini `generateContent`, OpenAI-compatible `/v1/chat/completions`, and
/// local Ollama `/api/chat`.
///
/// Every returned [AgentAnswer] is strictly verified to carry a valid
/// [AgentSource]; sourceless answers are never emitted.
class HttpAgentLlmBackend implements AgentLlmBackend {
  final LlmConfig Function()? configProvider;
  final LlmHttpPost _httpPost;
  final Duration timeout;
  final int maxContextChars;

  HttpAgentLlmBackend({
    this.configProvider,
    LlmHttpPost? httpPost,
    this.timeout = const Duration(seconds: 25),
    this.maxContextChars = 12000,
  }) : _httpPost = httpPost ?? _defaultHttpPost;

  @override
  Future<List<AgentAnswer>> answer({
    required String query,
    required List<NotebookPassage> passages,
    required int totalPages,
  }) async {
    final trimmedQuery = query.trim();
    if (trimmedQuery.isEmpty || passages.isEmpty) {
      return const [];
    }

    final LlmConfig config;
    final providerOverride = configProvider;
    if (providerOverride != null) {
      config = providerOverride();
    } else {
      await LlmSettingsStore.instance.ensureLoaded();
      config = LlmSettingsStore.instance.current;
    }

    if (!config.isConfigured) {
      return const [];
    }

    final formattedContext = formatNotebookPassages(
      passages,
      maxChars: maxContextChars,
    );
    if (formattedContext.isEmpty) {
      return const [];
    }

    final systemPrompt = _buildSystemPrompt();
    final userPrompt = _buildUserPrompt(
      query: trimmedQuery,
      formattedPassages: formattedContext,
      totalPages: totalPages,
    );

    final request = _buildProviderRequest(
      config: config,
      systemPrompt: systemPrompt,
      userPrompt: userPrompt,
    );

    final response = await _httpPost(
      request.uri,
      headers: request.headers,
      body: request.body,
      timeout: timeout,
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      return const [];
    }

    final content = _extractProviderText(config.provider, response.body);
    if (content == null || content.trim().isEmpty) {
      return const [];
    }

    return parseCitedAnswers(
      rawContent: content,
      passages: passages,
      totalPages: totalPages,
    );
  }

  /// Formats [passages] with explicit page numbers, capped at [maxChars].
  static String formatNotebookPassages(
    List<NotebookPassage> passages, {
    int maxChars = 12000,
  }) {
    final buffer = StringBuffer();
    var remaining = maxChars;
    for (final passage in passages) {
      final cleanText = passage.text.trim();
      if (cleanText.isEmpty) continue;
      final line =
          '[Page ${passage.pageNumber} | ${passage.sourceLabel}] $cleanText\n';
      if (line.length > remaining) {
        if (remaining > 40) {
          buffer.write(line.substring(0, remaining - 1));
          buffer.write('\n');
        }
        break;
      }
      buffer.write(line);
      remaining -= line.length;
    }
    return buffer.toString().trim();
  }

  /// Parses an LLM response (JSON or cited text) strictly into [AgentAnswer]s
  /// that each have a valid [AgentSource]. Never emits sourceless answers.
  @visibleForTesting
  static List<AgentAnswer> parseCitedAnswers({
    required String rawContent,
    required List<NotebookPassage> passages,
    required int totalPages,
  }) {
    final cleaned = _stripCodeFences(rawContent).trim();
    if (cleaned.isEmpty) return const [];

    final fromJson = _tryParseJsonAnswers(
      cleaned: cleaned,
      passages: passages,
      totalPages: totalPages,
    );
    if (fromJson != null) {
      return fromJson;
    }

    return _tryParseCitedLines(
      cleaned: cleaned,
      passages: passages,
      totalPages: totalPages,
    );
  }

  static String _buildSystemPrompt() {
    return 'You are a careful notebook reader. Answer using ONLY the provided '
        'notebook passages. Every answer MUST cite a valid page number and a '
        'short verbatim quote from that page. Never invent facts or sources. '
        'Respond strictly with JSON of the form: '
        '{"answers":[{"text":"...","page":1,"quote":"...","suggestion":"optional short note"}]}.';
  }

  static String _buildUserPrompt({
    required String query,
    required String formattedPassages,
    required int totalPages,
  }) {
    return 'Notebook ($totalPages ${totalPages == 1 ? 'page' : 'pages'}):\n'
        '$formattedPassages\n\n'
        'Question: $query\n'
        'Return JSON only.';
  }

  static ({Uri uri, Map<String, String> headers, String body})
  _buildProviderRequest({
    required LlmConfig config,
    required String systemPrompt,
    required String userPrompt,
  }) {
    final base = _trimTrailingSlashes(config.effectiveBaseUrl);
    final model = config.effectiveModel;
    final apiKey = config.apiKey.trim();

    switch (config.provider) {
      case LlmProvider.gemini:
        final root = base.endsWith('/v1beta') ? base : '$base/v1beta';
        final endpoint =
            '$root/models/${Uri.encodeComponent(model)}:generateContent';
        final parsed = Uri.parse(endpoint);
        final uri = parsed.replace(
          queryParameters: {...parsed.queryParameters, 'key': apiKey},
        );
        final payload = {
          'system_instruction': {
            'parts': [
              {'text': systemPrompt},
            ],
          },
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': userPrompt},
              ],
            },
          ],
          'generationConfig': {
            'temperature': 0.2,
            'responseMimeType': 'application/json',
          },
        };
        return (
          uri: uri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        );

      case LlmProvider.openaiCompatible:
        final String endpoint;
        if (base.endsWith('/chat/completions')) {
          endpoint = base;
        } else if (base.endsWith('/v1')) {
          endpoint = '$base/chat/completions';
        } else {
          endpoint = '$base/v1/chat/completions';
        }
        final headers = <String, String>{
          'Content-Type': 'application/json',
          if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
        };
        final payload = {
          'model': model,
          'temperature': 0.2,
          'messages': [
            {'role': 'system', 'content': systemPrompt},
            {'role': 'user', 'content': userPrompt},
          ],
        };
        return (
          uri: Uri.parse(endpoint),
          headers: headers,
          body: jsonEncode(payload),
        );

      case LlmProvider.ollama:
        final endpoint = base.endsWith('/api/chat') ? base : '$base/api/chat';
        final headers = <String, String>{
          'Content-Type': 'application/json',
          if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
        };
        final payload = {
          'model': model,
          'stream': false,
          'format': 'json',
          'messages': [
            {'role': 'system', 'content': systemPrompt},
            {'role': 'user', 'content': userPrompt},
          ],
        };
        return (
          uri: Uri.parse(endpoint),
          headers: headers,
          body: jsonEncode(payload),
        );

      case LlmProvider.none:
        throw StateError('Cannot build HTTP request for LlmProvider.none');
    }
  }

  static String? _extractProviderText(LlmProvider provider, String rawBody) {
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is! Map<String, dynamic>) return null;
      switch (provider) {
        case LlmProvider.gemini:
          final candidates = decoded['candidates'];
          if (candidates is! List || candidates.isEmpty) return null;
          final first = candidates.first;
          if (first is! Map<String, dynamic>) return null;
          final content = first['content'];
          if (content is! Map<String, dynamic>) return null;
          final parts = content['parts'];
          if (parts is! List) return null;
          final buffer = StringBuffer();
          for (final part in parts) {
            if (part is Map<String, dynamic> && part['text'] is String) {
              buffer.write(part['text']);
            }
          }
          return buffer.toString();

        case LlmProvider.openaiCompatible:
          final choices = decoded['choices'];
          if (choices is! List || choices.isEmpty) return null;
          final first = choices.first;
          if (first is! Map<String, dynamic>) return null;
          final message = first['message'];
          if (message is Map<String, dynamic> && message['content'] is String) {
            return message['content'] as String;
          }
          return null;

        case LlmProvider.ollama:
          final message = decoded['message'];
          if (message is Map<String, dynamic> && message['content'] is String) {
            return message['content'] as String;
          }
          if (decoded['response'] is String) {
            return decoded['response'] as String;
          }
          return null;

        case LlmProvider.none:
          return null;
      }
    } catch (_) {
      return null;
    }
  }

  static List<AgentAnswer>? _tryParseJsonAnswers({
    required String cleaned,
    required List<NotebookPassage> passages,
    required int totalPages,
  }) {
    final jsonSlice = _extractJsonSubstring(cleaned);
    if (jsonSlice == null) return null;

    Object? decoded;
    try {
      decoded = jsonDecode(jsonSlice);
    } catch (_) {
      return null;
    }

    final List<Object?> items;
    if (decoded is Map<String, dynamic>) {
      final list = decoded['answers'];
      if (list is List) {
        items = list;
      } else if (decoded.containsKey('text') || decoded.containsKey('answer')) {
        items = [decoded];
      } else {
        return const [];
      }
    } else if (decoded is List) {
      items = decoded;
    } else {
      return const [];
    }

    final validPages = <int>{for (final p in passages) p.pageNumber};
    final maxPage = math.max(
      totalPages,
      validPages.isEmpty ? 0 : validPages.reduce(math.max),
    );
    final results = <AgentAnswer>[];

    for (var i = 0; i < items.length; i++) {
      final entry = items[i];
      if (entry is! Map<String, dynamic>) continue;

      final text = ((entry['text'] ?? entry['answer']) as String?)?.trim();
      if (text == null || text.isEmpty) continue;

      int? pageNum = _parsePageNumber(
        entry['page'] ?? entry['pageNumber'] ?? entry['page_number'],
      );
      String? quote = (entry['quote'] as String?)?.trim();

      final nestedSource = entry['source'];
      if (nestedSource is Map<String, dynamic>) {
        pageNum ??= _parsePageNumber(
          nestedSource['page'] ??
              nestedSource['pageNumber'] ??
              nestedSource['page_number'],
        );
        quote ??= (nestedSource['quote'] as String?)?.trim();
      }

      if (pageNum == null || pageNum <= 0) continue;
      if (maxPage > 0 && pageNum > maxPage && !validPages.contains(pageNum)) {
        continue;
      }
      if (quote == null || quote.isEmpty) continue;

      final suggestionRaw = (entry['suggestion'] as String?)?.trim();
      final matched = _matchPassage(passages, pageNum, quote);
      final source = AgentSource(
        pageNumber: pageNum,
        quote: quote,
        pageName: matched?.pageName,
        elementId: matched?.elementId,
        areaName: matched?.areaName,
        bounds: matched?.bounds,
      );
      if (!source.isValid) continue;

      final answer = AgentAnswer(
        id: 'llm-$i-p$pageNum',
        text: text,
        source: source,
        suggestion: (suggestionRaw != null && suggestionRaw.isNotEmpty)
            ? suggestionRaw
            : null,
      );
      if (answer.hasValidSource) {
        results.add(answer);
      }
    }
    return results;
  }

  static List<AgentAnswer> _tryParseCitedLines({
    required String cleaned,
    required List<NotebookPassage> passages,
    required int totalPages,
  }) {
    final validPages = <int>{for (final p in passages) p.pageNumber};
    final maxPage = math.max(
      totalPages,
      validPages.isEmpty ? 0 : validPages.reduce(math.max),
    );
    final citationPattern = RegExp(
      r'(?:\(|\[)?(?:page|p\.?|стр\.?)\s*(\d+)\s*[:·,\-]\s*["«]([^"»]+)["»](?:\)|\])?',
      caseSensitive: false,
    );

    final results = <AgentAnswer>[];
    final lines = cleaned.split(RegExp(r'\r?\n+'));
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final match = citationPattern.firstMatch(line);
      if (match == null) continue;

      final pageNum = int.tryParse(match.group(1) ?? '');
      final quote = match.group(2)?.trim() ?? '';
      if (pageNum == null || pageNum <= 0 || quote.isEmpty) continue;
      if (maxPage > 0 && pageNum > maxPage && !validPages.contains(pageNum)) {
        continue;
      }

      final bodyText = line
          .replaceRange(match.start, match.end, '')
          .replaceAll(RegExp(r'^[-*•\d.)\s]+'), '')
          .trim();
      if (bodyText.isEmpty) continue;

      final matched = _matchPassage(passages, pageNum, quote);
      final source = AgentSource(
        pageNumber: pageNum,
        quote: quote,
        pageName: matched?.pageName,
        elementId: matched?.elementId,
        areaName: matched?.areaName,
        bounds: matched?.bounds,
      );
      if (!source.isValid) continue;

      results.add(
        AgentAnswer(
          id: 'llm-text-$i-p$pageNum',
          text: bodyText,
          source: source,
        ),
      );
    }
    return results;
  }

  static NotebookPassage? _matchPassage(
    List<NotebookPassage> passages,
    int pageNumber,
    String quote,
  ) {
    final samePage = passages.where((p) => p.pageNumber == pageNumber).toList();
    if (samePage.isEmpty) return null;
    final normQuote = quote.toLowerCase().trim();
    for (final p in samePage) {
      if (p.text.toLowerCase().contains(normQuote)) {
        return p;
      }
    }
    final words = normQuote
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 3)
        .toList();
    if (words.isNotEmpty) {
      NotebookPassage? best;
      var bestHits = 0;
      for (final p in samePage) {
        final hay = p.text.toLowerCase();
        var hits = 0;
        for (final w in words) {
          if (hay.contains(w)) hits++;
        }
        if (hits > bestHits) {
          bestHits = hits;
          best = p;
        }
      }
      if (best != null) return best;
    }
    return samePage.first;
  }

  static int? _parsePageNumber(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) {
      final m = RegExp(r'\d+').firstMatch(raw);
      if (m != null) return int.tryParse(m.group(0)!);
    }
    return null;
  }

  static String _stripCodeFences(String raw) {
    final trimmed = raw.trim();
    final fenceMatch = RegExp(
      r'^```(?:json)?\s*([\s\S]*?)\s*```$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    return fenceMatch != null ? fenceMatch.group(1)!.trim() : trimmed;
  }

  static String? _extractJsonSubstring(String text) {
    final objStart = text.indexOf('{');
    final arrStart = text.indexOf('[');
    if (objStart == -1 && arrStart == -1) return null;

    final bool useObject;
    if (objStart == -1) {
      useObject = false;
    } else if (arrStart == -1) {
      useObject = true;
    } else {
      useObject = objStart < arrStart;
    }

    final start = useObject ? objStart : arrStart;
    final end = useObject ? text.lastIndexOf('}') : text.lastIndexOf(']');
    if (end <= start) return null;
    return text.substring(start, end + 1);
  }

  static String _trimTrailingSlashes(String url) {
    var out = url.trim();
    while (out.endsWith('/')) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  static Future<LlmHttpResponse> _defaultHttpPost(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
    required Duration timeout,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.postUrl(uri).timeout(timeout);
      headers.forEach(request.headers.set);
      request.add(utf8.encode(body));
      final response = await request.close().timeout(timeout);
      final responseBody = await utf8.decodeStream(response).timeout(timeout);
      return LlmHttpResponse(
        statusCode: response.statusCode,
        body: responseBody,
      );
    } finally {
      client.close(force: true);
    }
  }
}

/// Opens the NoteColors-styled BYOK / local LLM configuration dialog and saves
/// changes into [LlmSettingsStore.instance] (or the provided [store]).
Future<LlmConfig?> showLlmSettingsDialog(
  BuildContext context, {
  LlmSettingsStore? store,
}) {
  return showDialog<LlmConfig>(
    context: context,
    builder: (ctx) =>
        _LlmSettingsDialog(store: store ?? LlmSettingsStore.instance),
  );
}

class _LlmSettingsDialog extends StatefulWidget {
  final LlmSettingsStore store;

  const _LlmSettingsDialog({required this.store});

  @override
  State<_LlmSettingsDialog> createState() => _LlmSettingsDialogState();
}

class _LlmSettingsDialogState extends State<_LlmSettingsDialog> {
  late LlmProvider _provider;
  late final TextEditingController _baseUrlController;
  late final TextEditingController _modelController;
  late final TextEditingController _apiKeyController;
  bool _obscureApiKey = true;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    final current = widget.store.current;
    _provider = current.provider;
    _baseUrlController = TextEditingController(
      text: current.baseUrl.isNotEmpty
          ? current.baseUrl
          : current.provider.defaultBaseUrl,
    );
    _modelController = TextEditingController(
      text: current.model.isNotEmpty
          ? current.model
          : current.provider.defaultModel,
    );
    _apiKeyController = TextEditingController(text: current.apiKey);

    if (!widget.store.isLoaded) {
      unawaited(_hydrateFromStore());
    }
  }

  Future<void> _hydrateFromStore() async {
    final loaded = await widget.store.ensureLoaded();
    if (!mounted || _dirty) return;
    setState(() {
      _provider = loaded.provider;
      _baseUrlController.text = loaded.baseUrl.isNotEmpty
          ? loaded.baseUrl
          : loaded.provider.defaultBaseUrl;
      _modelController.text = loaded.model.isNotEmpty
          ? loaded.model
          : loaded.provider.defaultModel;
      _apiKeyController.text = loaded.apiKey;
    });
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _modelController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  void _selectProvider(LlmProvider next) {
    if (_provider == next) return;
    final previous = _provider;
    _dirty = true;
    setState(() {
      _provider = next;
      final currentUrl = _baseUrlController.text.trim();
      if (currentUrl.isEmpty || currentUrl == previous.defaultBaseUrl) {
        _baseUrlController.text = next.defaultBaseUrl;
      }
      final currentModel = _modelController.text.trim();
      if (currentModel.isEmpty || currentModel == previous.defaultModel) {
        _modelController.text = next.defaultModel;
      }
    });
  }

  Future<void> _handleSave() async {
    final next = _provider == LlmProvider.none
        ? LlmConfig.offline
        : LlmConfig(
            provider: _provider,
            baseUrl: _baseUrlController.text.trim(),
            model: _modelController.text.trim(),
            apiKey: _apiKeyController.text.trim(),
          );
    await widget.store.save(next);
    if (!mounted) return;
    Navigator.of(context).pop(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = NoteColors.of(context);
    final isRu =
        Localizations.maybeLocaleOf(context)?.languageCode.toLowerCase() ==
        'ru';

    return Dialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  PhosphorIcon(
                    PhosphorIconsLight.gear,
                    size: 18,
                    color: colors.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isRu ? 'Настройки ИИ-читалки' : 'Reader AI settings',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('llm-settings-close'),
                    tooltip: MaterialLocalizations.of(context)
                        .closeButtonTooltip,
                    constraints: const BoxConstraints.tightFor(
                      width: 30,
                      height: 30,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: PhosphorIcon(
                      PhosphorIconsLight.x,
                      size: 16,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                isRu
                    ? 'Подключите свой API-ключ или локальную Ollama. Все ответы остаются строго со ссылками на страницы.'
                    : 'Bring your own API key or local Ollama server. Every answer stays strictly cited to notebook pages.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                isRu ? 'Провайдер' : 'Provider',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final provider in LlmProvider.values)
                    _ProviderChip(
                      key: Key('llm-provider-${provider.wireName}'),
                      label: provider.displayName(isRu: isRu),
                      selected: _provider == provider,
                      colors: colors,
                      onTap: () => _selectProvider(provider),
                    ),
                ],
              ),
              if (_provider != LlmProvider.none) ...[
                const SizedBox(height: 14),
                _buildFieldLabel(
                  isRu ? 'URL эндпоинта' : 'Endpoint URL',
                  colors,
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('llm-base-url-input'),
                  controller: _baseUrlController,
                  onChanged: (_) => _dirty = true,
                  autocorrect: false,
                  style: TextStyle(fontSize: 13, color: colors.textPrimary),
                  decoration: _inputDecoration(
                    colors: colors,
                    hint: _provider.defaultBaseUrl,
                  ),
                ),
                const SizedBox(height: 12),
                _buildFieldLabel(isRu ? 'Модель' : 'Model', colors),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('llm-model-input'),
                  controller: _modelController,
                  onChanged: (_) => _dirty = true,
                  autocorrect: false,
                  style: TextStyle(fontSize: 13, color: colors.textPrimary),
                  decoration: _inputDecoration(
                    colors: colors,
                    hint: _provider.defaultModel,
                  ),
                ),
                const SizedBox(height: 12),
                _buildFieldLabel(
                  _provider == LlmProvider.ollama
                      ? (isRu
                            ? 'API-ключ (необязательно)'
                            : 'API key (optional)')
                      : (isRu ? 'API-ключ' : 'API key'),
                  colors,
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('llm-api-key-input'),
                  controller: _apiKeyController,
                  onChanged: (_) => _dirty = true,
                  obscureText: _obscureApiKey,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: TextStyle(fontSize: 13, color: colors.textPrimary),
                  decoration: _inputDecoration(
                    colors: colors,
                    hint: _provider == LlmProvider.ollama
                        ? (isRu ? 'Не требуется локально' : 'Optional locally')
                        : 'sk-…',
                    suffixIcon: IconButton(
                      key: const Key('llm-api-key-visibility'),
                      onPressed: () =>
                          setState(() => _obscureApiKey = !_obscureApiKey),
                      icon: PhosphorIcon(
                        _obscureApiKey
                            ? PhosphorIconsLight.eye
                            : PhosphorIconsLight.eyeSlash,
                        size: 16,
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    key: const Key('llm-settings-cancel'),
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.textSecondary,
                      side: BorderSide(color: colors.border),
                    ),
                    child: Text(isRu ? 'Отмена' : 'Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('llm-settings-save'),
                    onPressed: _handleSave,
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.accent,
                      foregroundColor: colors.surface,
                      elevation: 0,
                    ),
                    child: Text(isRu ? 'Сохранить' : 'Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFieldLabel(String text, NoteColors colors) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: colors.textPrimary,
      ),
    );
  }

  InputDecoration _inputDecoration({
    required NoteColors colors,
    required String hint,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: TextStyle(fontSize: 13, color: colors.textTertiary),
      filled: true,
      fillColor: colors.surfaceSunken,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      suffixIcon: suffixIcon,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: colors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: colors.accent),
      ),
    );
  }
}

class _ProviderChip extends StatelessWidget {
  final String label;
  final bool selected;
  final NoteColors colors;
  final VoidCallback onTap;

  const _ProviderChip({
    super.key,
    required this.label,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : colors.surfaceSunken,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? colors.accent : colors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? colors.accent : colors.textSecondary,
          ),
        ),
      ),
    );
  }
}
