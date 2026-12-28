enum NeuraModelProvider { openAi, anthropic }

final class NeuraModelProfile {
  const NeuraModelProfile({
    required this.provider,
    required this.model,
    required this.reasoningEffort,
    required this.displayName,
    this.defaultForProvider = false,
  });

  final NeuraModelProvider provider;
  final String model;
  final String reasoningEffort;
  final String displayName;
  final bool defaultForProvider;

  Map<String, Object?> toJson() => {
        'provider': provider.name,
        'model': model,
        'reasoning_effort': reasoningEffort,
        'display_name': displayName,
        'default_for_provider': defaultForProvider,
      };
}

const kNeuraOpenAiDefaultProfile = NeuraModelProfile(
  provider: NeuraModelProvider.openAi,
  model: 'gpt-5.6-luna',
  reasoningEffort: 'low',
  displayName: 'GPT-5.6 Luna',
  defaultForProvider: true,
);

const kNeuraOpenAiGpt6LunaProfile = NeuraModelProfile(
  provider: NeuraModelProvider.openAi,
  model: 'gpt-6-luna',
  reasoningEffort: 'low',
  displayName: 'GPT-6 Luna',
);

const kNeuraOpenAiGpt61SolProfile = NeuraModelProfile(
  provider: NeuraModelProvider.openAi,
  model: 'gpt-6.1-sol',
  reasoningEffort: 'medium',
  displayName: 'GPT-6.1 Sol',
);

const kNeuraAnthropicDefaultProfile = NeuraModelProfile(
  provider: NeuraModelProvider.anthropic,
  model: kNeuraAnthropicModel,
  reasoningEffort: kNeuraAnthropicEffort,
  displayName: 'Claude Opus 5.5',
  defaultForProvider: true,
);

abstract final class NeuraModelProfiles {
  static const openAiComparisonProfiles = <NeuraModelProfile>[
    kNeuraOpenAiDefaultProfile,
    kNeuraOpenAiGpt6LunaProfile,
    kNeuraOpenAiGpt61SolProfile,
  ];

  static const allApproved = <NeuraModelProfile>[
    ...openAiComparisonProfiles,
    kNeuraAnthropicDefaultProfile,
  ];

  static NeuraModelProfile defaultFor(NeuraModelProvider provider) =>
      switch (provider) {
        NeuraModelProvider.openAi => kNeuraOpenAiDefaultProfile,
        NeuraModelProvider.anthropic => kNeuraAnthropicDefaultProfile,
      };

  static List<NeuraModelProfile> comparisonProfilesFor(
    NeuraModelProvider provider,
  ) =>
      allApproved
          .where((profile) => profile.provider == provider)
          .toList(growable: false);
}

/// The one place the Anthropic model is chosen, shared by the streaming and
/// non-streaming transports.
const String kNeuraAnthropicModel = 'claude-opus-5-5';

/// Opus 5.5 always thinks adaptively; effort is the only depth control (it
/// defaults to `medium` on this model, but is set explicitly). Chat is spoken
/// aloud, so keep the wait before the first word short.
const String kNeuraAnthropicEffort = 'medium';

/// If a safety classifier declines a request, the API re-runs it server-side
/// on Anthropic's recommended fallback model instead of returning a refusal.
const String kNeuraAnthropicFallbackBeta = 'server-side-fallback-2026-07-01';
const String kNeuraAnthropicFallbacks = 'default';

/// Anthropic Messages API version header, shared by every transport.
const String kNeuraAnthropicApiVersion = '2023-06-01';

/// Reply budget for a streamed cloud chat turn. Adaptive thinking shares this
/// ceiling with the visible reply, so it is deliberately roomy; only tokens
/// actually produced are billed. Spoken-only replies may pass a lower cap.
const int kNeuraCloudChatMaxTokens = 16000;

/// Total outbound attempts per provider for one request (first try + exact
/// retries). Each attempt still needs its own visible approval.
const int kNeuraMaxModelAttempts = 3;

/// Network time limits for cloud model calls. Connecting and first byte are
/// separate from the gap between streamed chunks, because adaptive thinking
/// can pause for a while before the first word arrives.
abstract final class NeuraModelTimeouts {
  /// Request sent and response headers received.
  static const connect = Duration(seconds: 15);

  /// Longest silence allowed before the first streamed event (thinking).
  static const firstEvent = Duration(seconds: 90);

  /// Longest silence allowed between streamed events once flowing.
  static const idleBetweenEvents = Duration(seconds: 45);

  /// A whole non-streaming completion.
  static const completion = Duration(seconds: 60);
}

/// Published per-million-token prices (USD) used for the local cost estimate.
/// Only an estimate: the provider's own invoice is authoritative.
final class NeuraModelPricing {
  const NeuraModelPricing({
    required this.inputPerMTok,
    required this.outputPerMTok,
    required this.cacheWritePerMTok,
    required this.cacheReadPerMTok,
  });

  final double inputPerMTok;
  final double outputPerMTok;
  final double cacheWritePerMTok;
  final double cacheReadPerMTok;

  double estimateUsd(NeuraTokenUsage usage) =>
      (usage.inputTokens * inputPerMTok +
          usage.outputTokens * outputPerMTok +
          usage.cacheWriteTokens * cacheWritePerMTok +
          usage.cacheReadTokens * cacheReadPerMTok) /
      1000000;

  /// Known prices by model id; unknown models (and local ones) cost nothing.
  static NeuraModelPricing? forModel(String model) => _byModel[model];

  static const _byModel = <String, NeuraModelPricing>{
    'claude-opus-5-5': NeuraModelPricing(
      inputPerMTok: 4,
      outputPerMTok: 20,
      cacheWritePerMTok: 5,
      cacheReadPerMTok: 0.20,
    ),
  };
}

/// Token counts reported by a provider for one completed model call.
final class NeuraTokenUsage {
  const NeuraTokenUsage({
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.cacheWriteTokens = 0,
    this.cacheReadTokens = 0,
  });

  static const zero = NeuraTokenUsage();

  /// Uncached input tokens.
  final int inputTokens;
  final int outputTokens;
  final int cacheWriteTokens;
  final int cacheReadTokens;

  int get totalTokens =>
      inputTokens + outputTokens + cacheWriteTokens + cacheReadTokens;

  bool get isEmpty => totalTokens == 0;

  NeuraTokenUsage operator +(NeuraTokenUsage other) => NeuraTokenUsage(
        inputTokens: inputTokens + other.inputTokens,
        outputTokens: outputTokens + other.outputTokens,
        cacheWriteTokens: cacheWriteTokens + other.cacheWriteTokens,
        cacheReadTokens: cacheReadTokens + other.cacheReadTokens,
      );

  /// Reads an Anthropic `usage` object; absent fields keep [fallback] values
  /// (a `message_delta` repeats only the counts that changed).
  static NeuraTokenUsage fromAnthropic(
    Map<dynamic, dynamic> json, {
    NeuraTokenUsage fallback = zero,
  }) {
    int read(String key, int current) {
      final value = json[key];
      return value is int && value >= 0 ? value : current;
    }

    return NeuraTokenUsage(
      inputTokens: read('input_tokens', fallback.inputTokens),
      outputTokens: read('output_tokens', fallback.outputTokens),
      cacheWriteTokens:
          read('cache_creation_input_tokens', fallback.cacheWriteTokens),
      cacheReadTokens:
          read('cache_read_input_tokens', fallback.cacheReadTokens),
    );
  }

  /// Reads an OpenAI Responses `usage` object (cached tokens are a subset of
  /// input tokens there, so they are split out).
  static NeuraTokenUsage fromOpenAi(Map<dynamic, dynamic> json) {
    final input = json['input_tokens'] is int ? json['input_tokens'] as int : 0;
    final output =
        json['output_tokens'] is int ? json['output_tokens'] as int : 0;
    final details = json['input_tokens_details'];
    final cached = details is Map && details['cached_tokens'] is int
        ? details['cached_tokens'] as int
        : 0;
    final cachedClamped = cached.clamp(0, input).toInt();
    return NeuraTokenUsage(
      inputTokens: input - cachedClamped,
      outputTokens: output,
      cacheReadTokens: cachedClamped,
    );
  }

  Map<String, int> toJson() => {
        'input_tokens': inputTokens,
        'output_tokens': outputTokens,
        'cache_write_tokens': cacheWriteTokens,
        'cache_read_tokens': cacheReadTokens,
      };
}

/// How a cloud reply stopped, beyond a normal finish.
enum NeuraReplyStop {
  /// Finished normally (end of turn, tool call or stop sequence).
  complete,

  /// Hit the reply token ceiling; the text shown so far is kept.
  truncated,

  /// The model declined (after any server-side fallback also declined).
  refused,

  /// The provider paused a long turn; it can be resumed by asking again.
  paused,

  /// The conversation no longer fits in the model's context window.
  contextFull,
}

extension NeuraModelProviderLabel on NeuraModelProvider {
  String get label {
    return switch (this) {
      NeuraModelProvider.openAi => 'OpenAI',
      NeuraModelProvider.anthropic => 'Anthropic',
    };
  }
}
