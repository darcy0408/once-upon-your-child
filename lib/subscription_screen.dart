import 'package:flutter/material.dart';
import 'package:story_weaver_app/models/subscription_status.dart';
import '../widgets/gift_code_redeem_dialog.dart';
import '../widgets/subscribe_button.dart';
import '../widgets/subscription_status_banner.dart';
import 'theme/age_band_theme.dart';
import 'widgets/app_card.dart';
import 'theme/app_theme.dart';

/// Example screen showing how to use the SubscribeButton widget
class SubscriptionScreen extends StatelessWidget {
  const SubscriptionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final band =
        Theme.of(context).extension<AgeBandThemeData>() ?? explorerTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose Your Plan'),
        backgroundColor: Colors.white,
        foregroundColor: Colors.green.shade800,
        // The theme's title ink is for dark app bars; this one is white.
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.bold,
          color: Colors.green.shade800,
        ),
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SubscriptionStatusBanner(),
            const SizedBox(height: 16),
            Text(
              'Upgrade Your Story Experience',
              // Sits on the dark scaffold; with no colour it rendered
              // near-black on dark purple (seen at 360x740).
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: band.quietOnDark,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),
            
            // Premium Tier
            Card(
              color: band.cardColor,
              child: CardInk(
                  child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.star, color: band.onCard),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Premium — for the whole family',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: band.onCard,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text('\$9.99/month — or \$59.99/year (save 50%)'),
                    const SizedBox(height: 8),
                    const Text(
                      'Once Upon YOUR Child for the whole family. Every kid, plus mom, dad, even grandma can be in the story together.',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '• 6 heroes — siblings, an adult relative, a pet, a magical companion\n'
                      '• Up to 10 stories every day, illustrated on every page\n'
                      '• Custom AI avatars that look like your child\n'
                      '• "Whose turn is it?" rotating hero between siblings\n'
                      '• Premium voice narration & continuing sagas\n'
                      '• All themes & companions unlocked',
                    ),
                    const SizedBox(height: 16),
                    SubscribeButton(
                      tier: SubscriptionTier.premium,
                      onSuccess: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Premium subscription initiated!'),
                            backgroundColor: Colors.green,
                          ),
                        );
                        // Navigate to success screen or update UI
                      },
                    ),
                  ],
                ),
              )),
            ),
            const SizedBox(height: 16),
            Center(
              child: TextButton(
                onPressed: () => showGiftCodeRedeemDialog(context),
                child: Text(
                  'Have a gift code?',
                  style: TextStyle(
                    color: band.quietOnDark,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
