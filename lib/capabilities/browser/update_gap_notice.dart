import 'package:flutter/material.dart';

import 'update_gap.dart';

/// One compact, explainable row for the capability API's `updating` state.
///
/// The capability browser must make every essential state readable, including
/// the ones the current backend cannot provide. This row states that updates
/// are not reconciled, how many installations carry stored settings that such
/// a change would leave unreconciled, and why there is no Update/Reconcile
/// control — so the user is never left guessing at a missing action and no
/// dead action is rendered.
class UpdateGapNotice extends StatelessWidget {
  const UpdateGapNotice({super.key, required this.gap});

  final UpdateGap gap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: UpdateGap.explanation,
      child: Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.update,
                  size: 18, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(UpdateGap.label,
                        style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(gap.summary,
                        style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 4),
                    const Text(
                      UpdateGap.explanation,
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
