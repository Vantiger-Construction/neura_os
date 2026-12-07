import 'neura_model_stream.dart';
import 'neura_model_types.dart';

/// Shared health counters for Neura's primary LLM responder.
///
/// Counters are intentionally process-local and contain no conversation text.
/// They are safe to surface in a diagnostics UI or log snapshot.
class NeuraLlmDiagnostics {
  NeuraLlmDiagnostics._();
  static final NeuraLlmDiagnostics instance = NeuraLlmDiagnostics._();

  int attempts = 0;
  int successes = 0;
  int failures = 0;
  int retries = 0;
  int cancellations = 0;
  int toolDrops = 0;
  int fallbacks = 0;
  int providerFallbacks = 0;
  int contextMessagesOmitted = 0;
  DateTime? lastAttemptAt;
  DateTime? lastSuccessAt;
  DateTime? lastFailureAt;
  String? lastError;
  int? lastFirstTokenMs;
  int? lastCompletionMs;

  /// Token totals since Neura started, per cloud provider. Counts only.
  final Map<NeuraModelProvider, NeuraTokenUsage> usageByProvider = {};

  /// Estimated spend since Neura started (USD), from published prices.
  double estimatedCostUsd = 0;

  /// Replies that ended early (token ceiling, refusal, pause, context full).
  int incompleteReplies = 0;

  NeuraTokenUsage get totalUsage => usageByProvider.values
      .fold(NeuraTokenUsage.zero, (sum, usage) => sum + usage);

  /// Share of input tokens served from the provider's prompt cache (0..1).
  double get cacheHitRatio {
    final usage = totalUsage;
    final input =
        usage.inputTokens + usage.cacheReadTokens + usage.cacheWriteTokens;
    return input == 0 ? 0 : usage.cacheReadTokens / input;
  }

  void recordUsage(
    NeuraModelProvider provider,
    NeuraTokenUsage usage, {
    String? model,
  }) {
    if (usage.isEmpty) return;
    usageByProvider[provider] =
        (usageByProvider[provider] ?? NeuraTokenUsage.zero) + usage;
    final pricing = NeuraModelPricing.forModel(
      model ?? NeuraModelProfiles.defaultFor(provider).model,
    );
    if (pricing != null) estimatedCostUsd += pricing.estimateUsd(usage);
  }

  void recordIncompleteReply() => incompleteReplies += 1;

  /// One readable line for the diagnostics card, e.g.
  /// "12.4k tokens · ≈ \$0.06 · 71% from cache".
  String usageSummary() {
    final usage = totalUsage;
    if (usage.isEmpty) return 'No cloud tokens used since Neura started.';
    final parts = <String>['${_compact(usage.totalTokens)} tokens'];
    if (estimatedCostUsd > 0) {
      parts.add(
          '≈ \$${estimatedCostUsd.toStringAsFixed(estimatedCostUsd < 1 ? 3 : 2)}');
    }
    final ratio = cacheHitRatio;
    if (ratio > 0) parts.add('${(ratio * 100).round()}% from cache');
    return '${parts.join(' · ')} since Neura started.';
  }

  static String _compact(int value) {
    if (value < 1000) return '$value';
    if (value < 1000000) return '${(value / 1000).toStringAsFixed(1)}k';
    return '${(value / 1000000).toStringAsFixed(2)}M';
  }

  bool get healthy =>
      failures == 0 ||
      (lastSuccessAt != null &&
          (lastFailureAt == null || lastSuccessAt!.isAfter(lastFailureAt!)));

  void recordAttempt() {
    attempts += 1;
    lastAttemptAt = DateTime.now();
  }

  void recordSuccess() {
    successes += 1;
    lastSuccessAt = DateTime.now();
    lastError = null;
  }

  void recordFailure(Object error) {
    failures += 1;
    lastFailureAt = DateTime.now();
    // Provider exceptions may echo prompts, credentials, URLs, or local
    // paths. Diagnostics only needs a stable classification; arbitrary
    // exception text must never cross into logs or the UI. A model failure's
    // kind and provider error type are fixed vocabularies, so they are kept.
    if (error is NeuraStreamFailure) {
      final type = error.errorType;
      final safeType = type != null && RegExp(r'^[a-z_]{1,40}$').hasMatch(type)
          ? type
          : null;
      lastError = 'NeuraStreamFailure ${error.kind.name}'
          '${safeType == null ? '' : ' ($safeType)'}.';
      return;
    }
    lastError = '${error.runtimeType} details withheld.';
  }

  void recordRetry() => retries += 1;
  void recordCancellation() => cancellations += 1;
  void recordToolDrop() => toolDrops += 1;
  void recordFallback() => fallbacks += 1;
  void recordProviderFallback() => providerFallbacks += 1;

  void recordContextOmission(int count) {
    if (count > 0) contextMessagesOmitted += count;
  }

  void recordFirstToken(Duration elapsed) {
    lastFirstTokenMs = elapsed.inMilliseconds;
  }

  void recordCompletion(Duration elapsed) {
    lastCompletionMs = elapsed.inMilliseconds;
  }

  Map<String, dynamic> snapshot() {
    final isHealthy = healthy;
    return {
      'healthy': isHealthy,
      'attempts': attempts,
      'successes': successes,
      'failures': failures,
      'retries': retries,
      'cancellations': cancellations,
      'tool_drops': toolDrops,
      'fallbacks': fallbacks,
      'provider_fallbacks': providerFallbacks,
      'context_messages_omitted': contextMessagesOmitted,
      'last_first_token_ms': lastFirstTokenMs,
      'last_completion_ms': lastCompletionMs,
      'last_attempt_at': lastAttemptAt?.toIso8601String(),
      'last_success_at': lastSuccessAt?.toIso8601String(),
      'last_failure_at': lastFailureAt?.toIso8601String(),
      'last_error': lastError,
      'usage': {
        for (final entry in usageByProvider.entries)
          entry.key.name: entry.value.toJson(),
      },
      'estimated_cost_usd': double.parse(estimatedCostUsd.toStringAsFixed(4)),
      'cache_hit_ratio': double.parse(cacheHitRatio.toStringAsFixed(3)),
      'incomplete_replies': incompleteReplies,
      'remedy': isHealthy
          ? 'LLM responder is healthy.'
          : 'Check network access and configured model credentials, then retry.',
    };
  }

  /// Test-only convenience. Production code should never need to clear health
  /// history during a process lifetime.
  void resetForTesting() {
    resetAfterDataWipe();
  }

  void resetAfterDataWipe() {
    attempts = 0;
    successes = 0;
    failures = 0;
    retries = 0;
    cancellations = 0;
    toolDrops = 0;
    fallbacks = 0;
    providerFallbacks = 0;
    contextMessagesOmitted = 0;
    lastAttemptAt = null;
    lastSuccessAt = null;
    lastFailureAt = null;
    lastError = null;
    lastFirstTokenMs = null;
    lastCompletionMs = null;
    usageByProvider.clear();
    estimatedCostUsd = 0;
    incompleteReplies = 0;
  }
}
