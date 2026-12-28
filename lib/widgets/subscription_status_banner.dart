import 'package:flutter/material.dart';

import '../models/subscription_status.dart';
import '../services/subscription_service.dart';
import '../theme/age_band_theme.dart';
import '../theme/app_theme.dart';
import 'app_card.dart';

class SubscriptionStatusBanner extends StatelessWidget {
  final Stream<SubscriptionStatus>? statusStream;
  final SubscriptionStatus? initialStatus;
  final SubscriptionService? subscriptionService;

  const SubscriptionStatusBanner({
    super.key,
    this.statusStream,
    this.initialStatus,
    this.subscriptionService,
  });

  @override
  Widget build(BuildContext context) {
    final service = subscriptionService ?? SubscriptionService();
    final stream = statusStream ?? service.statusStream;
    final seed = initialStatus ?? service.currentStatus;

    return StreamBuilder<SubscriptionStatus>(
      stream: stream,
      initialData: seed,
      builder: (context, snapshot) {
        final status = snapshot.data;
        if (status == null) {
          return _buildPlaceholder(context);
        }
        return _buildBanner(context, status);
      },
    );
  }

  Widget _buildPlaceholder(BuildContext context) {
    return Card(
      color: AppColors.deepSurface,
      child: const Padding(
        padding: EdgeInsets.all(16),
        child: Row(
          children: [
            CircularProgressIndicator(strokeWidth: 2),
            SizedBox(width: 12),
            Text('Syncing subscription status...',
                style: TextStyle(color: AppColors.lilacOnDark)),
          ],
        ),
      ),
    );
  }

  Widget _buildBanner(BuildContext context, SubscriptionStatus status) {
    final tierColor = status.tier.color;
    final textTheme = Theme.of(context).textTheme;
    final periodLabel = status.cancelAtPeriodEnd
        ? 'Cancels on ${_formatDate(status.currentPeriodEnd)}'
        : 'Renews on ${_formatDate(status.currentPeriodEnd)}';

    final band =
        Theme.of(context).extension<AgeBandThemeData>() ?? explorerTheme;

    return Card(
      color: band.cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: CardInk(
          child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 60,
              decoration: BoxDecoration(
                color: tierColor,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Current plan: ${status.tier.displayName}',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: band.onCard,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Status: ${_formatStatus(status.status)}',
                    style: textTheme.bodyMedium?.copyWith(color: band.onCard),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    periodLabel,
                    style: textTheme.bodySmall
                        ?.copyWith(color: band.onCard.withValues(alpha: 0.8)),
                  ),
                ],
              ),
            ),
          ],
        ),
      )),
    );
  }

  String _formatStatus(String raw) {
    if (raw.isEmpty) return 'Unknown';
    final parts = raw.split('_');
    return parts
        .map((part) =>
            part.isEmpty ? part : part[0].toUpperCase() + part.substring(1))
        .join(' ');
  }

  String _formatDate(DateTime? date) {
    if (date == null) return 'TBD';
    final local = date.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }
}
