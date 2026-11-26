import 'package:flutter/material.dart';

import 'availability_impact.dart';

/// Makes the lifecycle blast radius of the app edit form's Available switch
/// readable at the point of change.
///
/// Without this note the switch silently moved every installation of the
/// capability into the unavailable state — installations and history stayed,
/// settings became inactive, and enable was withheld — while the form looked
/// like a plain metadata toggle. The short notice names that consequence for
/// the switch's current value; the shared backend gap is one tooltip away, so
/// the editor cannot disagree with the lifecycle badge in the browser.
class AvailabilityNotice extends StatelessWidget {
  const AvailabilityNotice({super.key, required this.impact});

  final AvailabilityImpact impact;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Tooltip(
        message: AvailabilityImpact.backendGap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.info_outline,
                  size: 14, color: Theme.of(context).colorScheme.primary),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                impact.notice,
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
