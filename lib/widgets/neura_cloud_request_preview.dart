import '../companion_tools/companion_locale.dart';
import 'package:flutter/material.dart';

import '../services/neura_model_router.dart';
import '../services/neura_model_types.dart';

Future<bool> showNeuraCloudRequestPreview(
  BuildContext context,
  NeuraCloudRequestPreview preview,
) async {
  if (!context.mounted) return false;
  final decision = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: Text(ct("Send to {p0}?", {"p0": preview.provider.label})),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(ct("Nothing is sent unless you approve this request.")),
            const SizedBox(height: 12),
            Text(ct("Approval state: {p0}",
                {"p0": ct(preview.approvalState.name)})),
            Text(ct("Destination: {p0}", {"p0": preview.audience.host})),
            Text(ct('Model: {name} ({model}, {effort})', {
              'name': preview.modelProfile.displayName,
              'model': preview.modelProfile.model,
              'effort': preview.modelProfile.reasoningEffort
            })),
            Text(
              preview.retryCount == 0
                  ? ct("Attempt: initial request")
                  : ct("Attempt: exact retry {p0}", {"p0": preview.retryCount}),
            ),
            Text(ct('Request fingerprint: {digest}',
                {'digest': '${preview.promptDigest.substring(0, 12)}…'})),
            Text(ct('Shared caching: {state}', {
              'state':
                  ct(preview.privateCacheProhibited ? 'Prohibited' : 'Allowed')
            })),
            const SizedBox(height: 12),
            Text(ct("Purpose: {p0}", {"p0": ct(preview.purpose)})),
            Text(ct("Messages: {p0}", {"p0": preview.messageCount})),
            if (preview.omittedMessageCount > 0)
              Text(ct('Older messages omitted for reliability: {count}',
                  {'count': preview.omittedMessageCount})),
            Text(ct("Approximate characters: {p0}",
                {"p0": preview.characterCount})),
            Text(ct("Includes an image: {p0}",
                {"p0": ct(preview.includesImage ? "Yes" : "No")})),
            Text(ct('Includes private context: {state}',
                {'state': ct(preview.includesPrivateContext ? 'Yes' : 'No')})),
            if (preview.webSearch)
              Text(ct('Web search: the provider searches the web once with '
                  'these words. The search service sees them too.')),
            if (preview.textPreview.isNotEmpty)
              ExpansionTile(
                title: Text(ct("Review text and context")),
                children: [SelectableText(preview.textPreview)],
              ),
            const SizedBox(height: 12),
            Text(
              ct("Approval applies once. An exact retry or fallback provider requires another preview and approval."),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(ct("Keep local")),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(ct("Approve once")),
        ),
      ],
    ),
  );
  return decision == true;
}
