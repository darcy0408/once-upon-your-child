import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';

import '../models/api_error.dart';
import '../services/api_service_manager.dart';
import '../services/app_tts_service.dart';
import '../services/consent_age.dart';
import '../services/parental_consent_service.dart';
import '../theme/app_theme.dart';
import '../widgets/parental_gate_dialog.dart';
import 'privacy_policy_screen.dart';
import 'terms_of_service_screen.dart';

/// COPPA launch gate (MT-213). When true, the under-13 email-verification
/// round-trip is skipped: under-13 parents get the same simple checkbox consent
/// screen as 13+, and self-attested consent is recorded directly (method
/// 'self_attested', verified=false — honest, NOT mislabelled 'email_verified').
///
/// Self-attestation is NOT COPPA-verifiable consent, so it is gated to
/// non-release builds only: `!kReleaseMode` is true in debug/profile (developer
/// + Playwright/QA convenience) and false in release. RELEASE builds therefore
/// always enforce the verifiable email round-trip
/// (`POST /api/user/<id>/consent/request-verification` + `/verify`).
///
/// Do NOT hard-code this back to `true` — that would skip verifiable consent in
/// production and reopen the COPPA gap.
const bool _kSkipEmailConsent = !kReleaseMode;

/// M-15 (CWE-489) — Consent test bypass.
///
/// Compile-time flag, default OFF. The COPPA consent gate is auto-completed
/// ONLY when the app is built with `--dart-define=CONSENT_TEST_BYPASS=true`
/// (used by Playwright smoke tests, which cannot satisfy the scroll gate in
/// Flutter web canvas mode). Because this is resolved at compile time, a
/// normal release/QA build CANNOT enable it via a URL query parameter or any
/// other runtime input — the previous `?bypass_consent=1` runtime bypass is
/// removed entirely.
const bool _kConsentTestBypass =
    bool.fromEnvironment('CONSENT_TEST_BYPASS', defaultValue: false);

/// Shown when the submitted code was simply wrong — the one rejection a parent
/// can fix by re-reading the email, rather than by requesting a new code.
const String _kCodeMismatchMessage =
    'That code did not match. Check your email and try again.';

/// Maps a rejection from the consent-verify endpoint to what the parent should
/// actually do next.
///
/// The endpoint returns one identical body for every rejection so it never
/// reveals which check failed, leaving the HTTP status as the only signal. 410
/// covers both an expired code and one that no longer exists; 429 means the
/// per-code attempt cap killed it. Neither is recoverable by retyping, so both
/// point at Resend. Anything else is treated as a transient fault.
String consentVerifyErrorMessage(int? statusCode) {
  switch (statusCode) {
    case 400:
      return _kCodeMismatchMessage;
    case 410:
      return 'That code has expired. Tap "Resend email" for a new one.';
    case 429:
      return 'Too many tries. Tap "Resend email" for a new code.';
    default:
      return 'Could not verify right now. Please try again.';
  }
}

class ParentalConsentScreen extends StatefulWidget {
  const ParentalConsentScreen({
    super.key,
    required this.consentService,
    required this.declaredAge,
  });

  final ParentalConsentService consentService;
  final int declaredAge;

  @override
  State<ParentalConsentScreen> createState() => _ParentalConsentScreenState();
}

/// Phases of the consent flow.
///  - notice:       parent reads the notice + (under-13) enters email.
///  - awaitingCode: under-13 only — verification email sent, parent enters the
///                  code they received. Child has NOT been granted access yet.
enum _ConsentPhase { notice, awaitingCode }

class _ParentalConsentScreenState extends State<ParentalConsentScreen> {
  String? _parentEmail;
  bool _consentGiven = false;
  bool _allowPhotoAvatar = false; // COPPA: parent must explicitly opt in
  // H-4 (amended COPPA §312.5 separability): analytics opt-in is its OWN
  // optional toggle, independent of the required consent checkbox below.
  // Defaults OFF. See docs/DECISION_D1_D2_KIDS_CATEGORY_ANALYTICS_2026-07-13.md.
  bool _allowAnalytics = false;
  bool _submitting = false;
  final _scrollController = ScrollController();
  double _scrollProgress = 0.0;

  /// CMP-6 — COPPA §312.5 requires reasonable effort to ensure the consent
  /// action is taken by a parent, not the child. The parent must clear a
  /// `ParentalGateDialog` (multiplication challenge) before the consent
  /// checkbox/email entry becomes available. Until then only the child-facing
  /// explainer and a "hand this to a parent/guardian" prompt are shown.
  bool _parentGatePassed = false;

  // ── Email round-trip verification state (under-13 only) ──────────────────
  _ConsentPhase _phase = _ConsentPhase.notice;
  final _codeController = TextEditingController();
  // The email field moves between the scroll body (13+, optional) and the
  // sticky footer (below the consent age, required) once the consent age
  // resolves, so its text lives in a controller rather than the element tree.
  final _emailController = TextEditingController();
  bool _verifying = false;
  String? _verifyError;

  /// How long the emailed code stays valid, as reported by the backend when it
  /// sent the code. Shown to the parent so an expired code is an explainable
  /// event rather than a mystery. Null until a code has been requested.
  int? _codeExpiryMinutes;

  /// The digital-consent age for this session, resolved from the caller's
  /// country (GDPR Art. 8). Defaults to the COPPA floor (13) and is updated by
  /// [_loadConsentAge] once the backend-provided country is known. A child
  /// below this age needs verifiable parental consent; at/above it, 13+
  /// self-attestation applies (the COPPA under-13 rule is the floor and always
  /// holds in the US, where this resolves to 13).
  int _consentAge = kDefaultConsentAge;

  /// True when the declared age is below the resolved digital-consent age, so
  /// verifiable parental consent (the email round-trip) is required. In the US
  /// this is exactly "under 13"; in some EEA states it is under 14/15/16.
  bool get _belowConsentAge => widget.declaredAge < _consentAge;

  /// Whether the verifiable email round-trip applies. True below the consent
  /// age unless the pre-launch [_kSkipEmailConsent] flag is set (see its doc).
  bool get _requiresEmailVerification =>
      _belowConsentAge && !_kSkipEmailConsent;

  /// For under-13, a properly-formatted parent email is REQUIRED — it is the
  /// destination of the COPPA verifiable-consent round trip. For 13+ the email
  /// is optional and any non-empty value must still be well-formed.
  bool get _emailValid {
    final email = _parentEmail?.trim() ?? '';
    if (_requiresEmailVerification) {
      return ParentalConsentService.isValidEmail(email);
    }
    // 13+: optional — empty is fine, but if provided it must be valid.
    return email.isEmpty || ParentalConsentService.isValidEmail(email);
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    // GDPR Art. 8: resolve the digital-consent age from the caller's country.
    // Defaults to 13 until this returns, so the gate fails safe (US-equivalent)
    // if the country is slow/unavailable, then tightens for higher-age states.
    _loadConsentAge();
    // CMP-6: the consent action is parent-directed. No child-directed TTS and
    // no gamified framing on the consent step itself — the only spoken/animated
    // cue here would be aimed at a child, which §312.5 says it must not be.
    // M-15: test-only consent bypass for Playwright smoke tests. Flutter web
    // canvas mode rejects programmatic scrolling, so the "scroll-to-bottom"
    // gate cannot be satisfied from automation. This is driven by the
    // compile-time `_kConsentTestBypass` flag (`--dart-define`), default OFF —
    // it cannot be triggered by a URL query parameter or any runtime input.
    if (_kConsentTestBypass) {
      debugPrint('🔓 COPPA consent bypassed (CONSENT_TEST_BYPASS build flag)');
      // Schedule after first frame so Navigator/context are ready.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _debugBypassConsent();
      });
    }
  }

  /// Resolves the digital-consent age from the backend-provided country.
  /// `getUserId()` ensures the anonymous-auth call has run (which is what
  /// persists the CF-IPCountry value); `getCountry()` then reads it. Best
  /// effort — any failure leaves [_consentAge] at the safe 13 default.
  Future<void> _loadConsentAge() async {
    try {
      final api = ApiServiceManager();
      await api.getUserId();
      final country = await api.getCountry();
      final resolved = consentAgeForCountry(country);
      if (mounted && resolved != _consentAge) {
        setState(() => _consentAge = resolved);
      }
    } catch (_) {
      // Keep the COPPA-floor default on any error.
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _codeController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final pos = _scrollController.position;
    if (pos.maxScrollExtent > 0) {
      setState(() {
        _scrollProgress = (pos.pixels / pos.maxScrollExtent).clamp(0.0, 1.0);
      });
    } else if (_scrollProgress < 1.0) {
      // Notice fits without scrolling — nothing to read past, so the
      // "scroll-to-bottom" gate is already satisfied.
      setState(() => _scrollProgress = 1.0);
    }
  }

  /// The parent has read far enough down the notice to unlock the consent
  /// controls. Drives both the footer's locked-state hint and the bottom-edge
  /// "keep scrolling" cue, so the two can never disagree.
  bool get _readEnough => _scrollProgress >= 0.95;

  /// On tall/desktop viewports the notice can fit entirely (maxScrollExtent
  /// == 0), so [_onScroll] never fires and the read-gate would otherwise be
  /// impossible to satisfy. Mark it read once we know nothing can scroll.
  void _markReadIfNotScrollable() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      if (_scrollController.position.maxScrollExtent <= 0 &&
          _scrollProgress < 1.0) {
        setState(() => _scrollProgress = 1.0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    const textWhite70 = TextStyle(color: Colors.white70);

    return Scaffold(
      backgroundColor: AppColors.gradientStart,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          'Parental Consent Required',
          style: GoogleFonts.fredoka(color: Colors.white, fontSize: 20),
        ),
        iconTheme: const IconThemeData(color: Colors.white),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: LinearProgressIndicator(
            value: _scrollProgress,
            backgroundColor: Colors.white.withAlpha(30),
            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFFFD700)),
            minHeight: 4,
          ),
        ),
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppColors.gradientStart, Color(0xFF1E0A3C)],
          ),
        ),
        child: SafeArea(
          child: _phase == _ConsentPhase.awaitingCode
              ? _buildVerificationStep()
              : !_parentGatePassed
                  ? _buildHandoffStep()
                  : Column(
                      children: [
                        Expanded(
                          child: Stack(
                            children: [
                              SingleChildScrollView(
                                controller: _scrollController,
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.fromLTRB(
                                  AppSpacing.lg,
                                  AppSpacing.md,
                                  AppSpacing.lg,
                                  AppSpacing.md,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Parent-directed legal notice. The child-facing
                                    // intro and kid summary are shown on the prior
                                    // hand-off step (CMP-6); this section is for the
                                    // parent/guardian who has cleared the parental gate.
                                    Text(
                                      'Notice to Parents & Guardians',
                                      style: GoogleFonts.fredoka(
                                        color: Colors.white,
                                        fontSize: 26,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: AppSpacing.sm),
                                    Text(
                                      'Your child (age ${widget.declaredAge}) would like to use Once Upon YOUR Child. '
                                      'As required by COPPA, we need your verifiable consent before your child can use this app.',
                                      style: GoogleFonts.fredoka(
                                          color: Colors.white, fontSize: 16),
                                    ),
                                    const SizedBox(height: AppSpacing.sm),
                                    // AI-transparency notice at consent time (STORE-6 /
                                    // PP-6): parents must know content is AI-generated.
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text('✨',
                                            style: TextStyle(fontSize: 16)),
                                        const SizedBox(width: AppSpacing.xs),
                                        Expanded(
                                          child: Text(
                                            'Please note: stories, illustrations, and avatars are created by AI from your child\'s inputs. AI content can be imperfect and is not human-authored or pre-reviewed.',
                                            style: GoogleFonts.fredoka(
                                              color: Colors.white,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: AppSpacing.sm),
                                    // Not-therapy boundary + crisis resource
                                    // (parent-facing). The product touches feelings
                                    // ("big feelings", Life Quests, the older-band
                                    // "secret" mechanic), so a parent must understand
                                    // it is NOT therapeutic and where real help lives.
                                    Container(
                                      padding:
                                          const EdgeInsets.all(AppSpacing.md),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withAlpha(15),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                            color: const Color(0xFFC9A678)
                                                .withAlpha(150)),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              const Icon(Icons.favorite_rounded,
                                                  size: 18,
                                                  color: Color(0xFFC9A678)),
                                              const SizedBox(
                                                  width: AppSpacing.xs),
                                              Text(
                                                'For stories — not therapy',
                                                style: GoogleFonts.fredoka(
                                                  color:
                                                      const Color(0xFFC9A678),
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: AppSpacing.xs),
                                          const Text(
                                            'Once Upon YOUR Child is for fun and imagination. It is not therapy, counseling, or medical advice, and is not a substitute for professional care. If your child is struggling with their feelings or safety, please reach out to a professional.',
                                            style: textWhite70,
                                          ),
                                          const SizedBox(height: AppSpacing.xs),
                                          const Text(
                                            'Free, confidential help is available 24/7 — call or text 988 (Suicide & Crisis Lifeline), or text HOME to 741741.',
                                            style: textWhite70,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: AppSpacing.sm),
                                    // Notice to Parents box
                                    Container(
                                      padding:
                                          const EdgeInsets.all(AppSpacing.md),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withAlpha(15),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                            color: const Color(0xFFFFD700)
                                                .withAlpha(120)),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'What We Collect & Why',
                                            style: GoogleFonts.fredoka(
                                              color: const Color(0xFFFFD700),
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: AppSpacing.xs),
                                          const Text(
                                              '• Child\'s first name and age — to personalize stories',
                                              style: textWhite70),
                                          const Text(
                                              '• Character choices and avatar selections — saved for your child\'s stories',
                                              style: textWhite70),
                                          const Text(
                                              '• Story preferences and any "big feelings" your child chooses to share — used to personalize that story. This emotional-state text is sent to our AI provider as part of generating the story. It is not a health or therapy record and is not used to build a profile of your child.',
                                              style: textWhite70),
                                          const Text(
                                              '• Usage data — to improve the app (no personal identifiers)',
                                              style: textWhite70),
                                          const SizedBox(height: AppSpacing.sm),
                                          Text(
                                            'What We Do NOT Do',
                                            style: GoogleFonts.fredoka(
                                              color: const Color(0xFFFFD700),
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: AppSpacing.xs),
                                          const Text(
                                              "• Never sell or share your child's personal information",
                                              style: textWhite70),
                                          const Text(
                                              '• No behavioral advertising or third-party tracking',
                                              style: textWhite70),
                                          const Text(
                                              '• Your child can choose a premade avatar instead of creating a cartoon image from a photo',
                                              style: textWhite70),
                                          const Text(
                                              "• Your child's stories and characters are saved on our secure servers — you can view or delete them any time from Parent Controls",
                                              style: textWhite70),
                                          const Text(
                                              '• Photo-based avatars are optional and off by default — if you turn them on, a photo is sent securely to create the cartoon avatar and is used for nothing else',
                                              style: textWhite70),
                                          const SizedBox(height: AppSpacing.sm),
                                          Text(
                                            'Third-Party Services',
                                            style: GoogleFonts.fredoka(
                                              color: const Color(0xFFFFD700),
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: AppSpacing.xs),
                                          const Text(
                                              '• Anthropic (Claude) — AI story-text generation. Receives a pseudonymized hero token, story details, themes, and any "big feelings" text shared. Does not receive photos.',
                                              style: textWhite70),
                                          const Text(
                                              '• OpenAI — AI story-text generation and character-avatar generation. Receives a pseudonymized hero token, story details, themes, any "big feelings" text shared, and image/avatar prompts; on the photo-avatar path, the child\'s photo.',
                                              style: textWhite70),
                                          const Text(
                                              '• Cloudflare Workers AI — AI story-page illustrations (primary). Receives image prompts.',
                                              style: textWhite70),
                                          const Text(
                                              '• Google Gemini — fallback for story illustrations, and a voice-narration option (Gemini Flash TTS). Receives image prompts or generated story text.',
                                              style: textWhite70),
                                          const Text(
                                              "• OpenRouter, Replicate — additional AI image/avatar generation (fallback). Receive image prompts, and on the photo-avatar path the child's photo.",
                                              style: textWhite70),
                                          const Text(
                                              '• Microsoft (Azure AI Speech / Edge) and Google (Gemini Flash TTS) — voice narration. Receive generated story text to convert it to spoken audio.',
                                              style: textWhite70),
                                          const Text(
                                              '• ElevenLabs — premium/character voice narration (ages 13+ only; never for children under 13). Receives generated story text.',
                                              style: textWhite70),
                                          const Text(
                                              '• Stripe — payment processing. Receives parent payment info; never child data.',
                                              style: textWhite70),
                                          const Text(
                                              '• Railway — secure cloud hosting. Stores profiles, stories, and preferences (United States).',
                                              style: textWhite70),
                                          const Text(
                                              '• Firebase / Google Analytics — app analytics. Anonymized usage events only; off by default and not enabled for children under 13.',
                                              style: textWhite70),
                                          const Text(
                                              '• Sentry — error monitoring. Receives crash and error diagnostics.',
                                              style: textWhite70),
                                          const Text(
                                              "• Resend — sends this consent verification email. Receives the parent/guardian email address.",
                                              style: textWhite70),
                                          const SizedBox(height: AppSpacing.xs),
                                          const Text(
                                              'Each provider receives only the minimum data needed and is governed by its own privacy policy. The full list also appears in our Privacy Policy.',
                                              style: textWhite70),
                                          const SizedBox(height: AppSpacing.sm),
                                          Text(
                                            'Voice Input (optional)',
                                            style: GoogleFonts.fredoka(
                                              color: const Color(0xFFFFD700),
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: AppSpacing.xs),
                                          const Text(
                                              '• Some screens offer a microphone button instead of typing. It is always optional — every one of those screens also accepts typed input, and the microphone never opens unless it is tapped.',
                                              style: textWhite70),
                                          const Text(
                                              "• When it is used, the speech is turned into text by the speech-recognition service built into your device's browser or operating system — Google's on Chrome and Android, Apple's on Safari and iOS — under that platform's own privacy policy.",
                                              style: textWhite70),
                                          const Text(
                                              "• We receive only the resulting text, never the audio. We do not record, store, or transmit your child's voice, and we never use voice to identify anyone.",
                                              style: textWhite70),
                                          const Text(
                                              '• If you would rather your child\'s voice never reach a platform speech service, just type instead — no feature is lost.',
                                              style: textWhite70),
                                          const SizedBox(height: AppSpacing.sm),
                                          Text(
                                            'Who Operates This App',
                                            style: GoogleFonts.fredoka(
                                              color: const Color(0xFFFFD700),
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: AppSpacing.xs),
                                          // CMP-11 / COPPA §312.4(d): the direct notice
                                          // to parents must name the operator and give
                                          // a postal address and phone number.
                                          const Text(
                                              '• Operator: Once Upon YOUR Child! LLC',
                                              style: textWhite70),
                                          const Text(
                                              '• Postal address: 2816 Orchard Ave, Grand Junction, CO 81501',
                                              style: textWhite70),
                                          const Text('• Phone: 970-462-9994',
                                              style: textWhite70),
                                          const Text(
                                              '• Email: darcy@onceuponyourchild.app',
                                              style: textWhite70),
                                          const SizedBox(height: AppSpacing.xs),
                                          const Text(
                                              'Contact us using the details above to review, delete, or stop further collection of your child\'s information.',
                                              style: textWhite70),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: AppSpacing.sm),
                                    // When the email is REQUIRED (below the consent
                                    // age) the field lives in the sticky footer,
                                    // right above the button that sends the code —
                                    // buried up here it read as optional and people
                                    // could not tell why the button stayed disabled.
                                    if (!_requiresEmailVerification) ...[
                                      _buildParentEmailField(),
                                      const SizedBox(height: AppSpacing.sm),
                                    ],
                                    // ── Photo avatar opt-out ───────────────────────────────────
                                    Container(
                                      decoration: BoxDecoration(
                                        color: Colors.white.withAlpha(20),
                                        borderRadius: BorderRadius.circular(12),
                                        border:
                                            Border.all(color: Colors.white38),
                                      ),
                                      child: SwitchListTile(
                                        title: const Text(
                                          'Allow photo-based avatar creation',
                                          style: TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600),
                                        ),
                                        subtitle: const Text(
                                          'Leaving this OFF does not stop your child from making an avatar — they can still pick a premade hero or design their own. '
                                          'This setting only controls the extra option to turn a photo into a cartoon avatar. '
                                          'If turned on, the photo is sent securely to generate the avatar and is used for nothing else. Off by default.',
                                          style: TextStyle(
                                              color: Colors.white70,
                                              fontSize: 13),
                                        ),
                                        activeThumbColor:
                                            const Color(0xFFFFD700),
                                        value: _allowPhotoAvatar,
                                        onChanged: (value) => setState(
                                            () => _allowPhotoAvatar = value),
                                      ),
                                    ),
                                    const SizedBox(height: AppSpacing.sm),
                                    // ── Analytics opt-in (H-4) ─────────────────────────────
                                    // A SEPARATE, optional toggle from the required consent
                                    // checkbox below — amended COPPA §312.5 requires
                                    // consent-to-collect and consent-to-disclose-to-third-
                                    // parties to be separable choices. Off by default;
                                    // even when on, analytics never actually turns on for a
                                    // declared minor (PrivacyDefaults.adultAge = 18) — this
                                    // just records the parent's choice honestly. Can be
                                    // changed anytime in Parent Controls.
                                    Container(
                                      decoration: BoxDecoration(
                                        color: Colors.white.withAlpha(20),
                                        borderRadius: BorderRadius.circular(12),
                                        border:
                                            Border.all(color: Colors.white38),
                                      ),
                                      child: SwitchListTile(
                                        title: const Text(
                                          'Allow anonymous usage analytics',
                                          style: TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600),
                                        ),
                                        subtitle: const Text(
                                          'Optional, and separate from the consent above — helps us see which '
                                          'features are used. Off by default. Analytics is never enabled for '
                                          'anyone under 18, regardless of this choice, and you can change it '
                                          'anytime in Parent Controls.',
                                          style: TextStyle(
                                              color: Colors.white70,
                                              fontSize: 13),
                                        ),
                                        activeThumbColor:
                                            const Color(0xFFFFD700),
                                        value: _allowAnalytics,
                                        onChanged: (value) => setState(
                                            () => _allowAnalytics = value),
                                      ),
                                    ),
                                    const SizedBox(height: AppSpacing.sm),
                                    Row(
                                      children: [
                                        TextButton(
                                          onPressed: () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    const PrivacyPolicyScreen(),
                                              ),
                                            );
                                          },
                                          child: const Text('Privacy Policy',
                                              style: TextStyle(
                                                  color: Color(0xFFFFD700))),
                                        ),
                                        TextButton(
                                          onPressed: () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    const TermsOfServiceScreen(),
                                              ),
                                            );
                                          },
                                          child: const Text('Terms of Service',
                                              style: TextStyle(
                                                  color: Color(0xFFFFD700))),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              if (!_readEnough) _buildScrollMoreCue(),
                            ],
                          ),
                        ),
                        _buildStickyFooter(),
                      ],
                    ),
        ),
      ),
    );
  }

  /// Bottom-edge "there is more below" cue for the notice.
  ///
  /// The notice is long, and on a phone the scroll body is clipped flush
  /// against the sticky footer — a paragraph that happens to end near that
  /// seam reads as the end of the document, so parents did not realise they
  /// had to keep scrolling (reported on-device 2026-08-05). Fading the last
  /// strip into the footer colour shows the text continues *underneath* the
  /// footer, and the chevron names the gesture.
  ///
  /// Shown only while [_readEnough] is false, so once the read-gate is
  /// satisfied nothing overlays the closing lines of the notice. Deliberately
  /// static — CMP-6 keeps animated, child-directed cues off the consent step.
  Widget _buildScrollMoreCue() {
    const footerColor = Color(0xFF1E0A3C);
    const accent = Color(0xFFFFD700);

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        child: Container(
          height: 76,
          alignment: Alignment.bottomCenter,
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x001E0A3C), Color(0xE61E0A3C), footerColor],
              stops: [0.0, 0.6, 1.0],
            ),
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: footerColor,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: accent, width: 1.5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Keep scrolling',
                  style: GoogleFonts.fredoka(
                    color: accent,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.keyboard_double_arrow_down_rounded,
                    size: 18, color: accent),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _shareToGrownUp() async {
    final message =
        "Hi! I want to try Once Upon YOUR Child, an app that makes me the hero of my own stories. "
        "It needs a grown-up to say yes before I can play. "
        "Could you look at this together with me? It takes about a minute. "
        "Thanks!";
    await SharePlus.instance.share(ShareParams(text: message));
  }

  /// CMP-6 — parental gate guarding the consent action. The parent must solve
  /// the multiplication challenge before the legal notice, email entry and
  /// consent checkbox become available, so a child cannot complete consent
  /// alone. Reuses the shared [ParentalGateDialog].
  Future<void> _runParentGate() async {
    final passed = await ParentalGateDialog.show(
      context,
      // Consent continues IN the app — don't reuse the default
      // "opens an external website" wording (UX walkthrough 2026-07-15).
      message: 'Quick check that a grown-up is holding the device. '
          'Solve this to unlock the consent form.',
    );
    if (!mounted) return;
    if (passed) {
      setState(() => _parentGatePassed = true);
      // The notice builds on this frame; if it fits without scrolling, the
      // read-gate must be satisfied automatically (see _markReadIfNotScrollable).
      _markReadIfNotScrollable();
    }
  }

  /// CMP-6 — the "hand this to a parent/guardian" interstitial shown before the
  /// consent action. It keeps the child-facing explainer (so a child can read
  /// what the app does), but the action that follows — the parental gate, then
  /// the legal notice and consent checkbox — is unambiguously parent-directed.
  Widget _buildHandoffStep() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Child-facing intro — explains the hand-off in kid-friendly terms.
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.md),
            margin: const EdgeInsets.only(bottom: AppSpacing.md),
            decoration: BoxDecoration(
              color: const Color(0xFFFFD700).withAlpha(30),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: const Color(0xFFFFD700).withAlpha(180),
                width: 2,
              ),
            ),
            child: Column(
              children: [
                const Text('🌟', style: TextStyle(fontSize: 36)),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Time to get a grown-up!',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.fredoka(
                    color: const Color(0xFFFFD700),
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'A parent or guardian needs to say yes before you can play. '
                  'Hand them the device — they will answer a quick question to continue.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.fredoka(
                    color: Colors.white,
                    fontSize: 15,
                  ),
                ),
              ],
            ),
          ),
          const _KidSummaryCard(),
          const SizedBox(height: AppSpacing.md),
          // Parent-directed gate panel — plain styling, no gamification.
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: Colors.white.withAlpha(15),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFFD700).withAlpha(120)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'For the parent or guardian',
                  style: GoogleFonts.fredoka(
                    color: const Color(0xFFFFD700),
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                const Text(
                  'This app is for a child under your care. As required by the '
                  "Children's Online Privacy Protection Act (COPPA), the next "
                  'steps — reviewing what is collected and giving consent — must '
                  'be completed by a parent or legal guardian. Please take the '
                  'device and tap below to continue.',
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                ),
                const SizedBox(height: AppSpacing.md),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _runParentGate,
                    icon: const Icon(Icons.lock_outline),
                    label: const Text("I'm the parent/guardian — continue"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFFD700),
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      textStyle: GoogleFonts.fredoka(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          // Kid's escape hatch — message a grown-up who is not nearby.
          Center(
            child: TextButton.icon(
              onPressed: _shareToGrownUp,
              icon: const Icon(Icons.ios_share,
                  color: Color(0xFFFFD700), size: 16),
              label: Text(
                'Send this to a grown-up',
                style: GoogleFonts.fredoka(
                  color: const Color(0xFFFFD700),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The parent/guardian email field. Rendered in the scroll body when the
  /// email is optional (13+), and in the sticky footer when it is required —
  /// see the call sites. [emphasized] draws the resting border in the accent
  /// gold so the required field is obviously an input that needs filling in.
  Widget _buildParentEmailField({bool emphasized = false}) {
    final required = _requiresEmailVerification;
    final showError = _parentEmail != null &&
        (_parentEmail!.trim().isNotEmpty || required) &&
        !_emailValid;
    final restingBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: emphasized
          ? const BorderSide(color: Color(0xFFFFD700), width: 2)
          : const BorderSide(color: Colors.white54),
    );

    return TextField(
      controller: _emailController,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: required
            ? 'Parent/Guardian Email (required)'
            : 'Your Email (optional)',
        labelStyle: TextStyle(
            color: emphasized ? const Color(0xFFFFD700) : Colors.white70),
        floatingLabelStyle: TextStyle(
            color: emphasized ? const Color(0xFFFFD700) : Colors.white70),
        hintText: 'parent@example.com',
        hintStyle: TextStyle(color: Colors.white.withAlpha(120)),
        helperText: required
            ? 'We email a code here to confirm you are the parent.'
            : 'Recommended — allows us to send you account confirmations.',
        helperStyle: const TextStyle(color: Colors.white54, fontSize: 12),
        helperMaxLines: 3,
        errorText: showError ? 'Enter a valid email address' : null,
        errorStyle: const TextStyle(color: Color(0xFFFF8A80), fontSize: 12),
        prefixIcon: Icon(Icons.email_outlined,
            color: emphasized ? const Color(0xFFFFD700) : Colors.white70),
        filled: true,
        fillColor: Colors.white.withAlpha(25),
        isDense: emphasized,
        border: restingBorder,
        enabledBorder: restingBorder,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFFFD700), width: 2),
        ),
      ),
      keyboardType: TextInputType.emailAddress,
      textInputAction: TextInputAction.done,
      autofillHints: const [AutofillHints.email],
      onChanged: (value) => setState(() => _parentEmail = value),
    );
  }

  Widget _buildStickyFooter() {
    final bool readEnough = _readEnough;
    final bool canSubmit =
        _consentGiven && _emailValid && !_submitting && readEnough;
    // A disabled button with no explanation reads as "broken". Once everything
    // else is satisfied, say plainly that the empty email is what is left. A
    // malformed address is not covered here — the field's own errorText
    // ("Enter a valid email address") already answers that case.
    final bool emailIsTheBlocker = _requiresEmailVerification &&
        readEnough &&
        _consentGiven &&
        !_submitting &&
        (_parentEmail?.trim().isEmpty ?? true);

    return Container(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.md + MediaQuery.of(context).padding.bottom,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF1E0A3C),
        border: Border(
          top: BorderSide(color: Colors.white.withAlpha(30), width: 1),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(80),
            blurRadius: 12,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Says why the controls below are locked. The *direction* to scroll
          // is carried by _buildScrollMoreCue() at the bottom of the notice —
          // this line previously used an up-arrow next to the word "scroll",
          // which pointed away from the gesture the parent actually needs.
          if (!readEnough)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.lock_outline,
                      color: Color(0xFFFFD700), size: 16),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Read to the end to unlock consent',
                      style: GoogleFonts.fredoka(
                        color: const Color(0xFFFFD700),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          // Required email sits with the action it feeds, not buried in the
          // notice above.
          if (_requiresEmailVerification) ...[
            _buildParentEmailField(emphasized: true),
            const SizedBox(height: AppSpacing.sm),
          ],
          Container(
            decoration: BoxDecoration(
              color: _consentGiven
                  ? const Color(0xFFFFD700).withValues(alpha: 0.12)
                  : Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _consentGiven ? const Color(0xFFFFD700) : Colors.white70,
                width: _consentGiven ? 2 : 1.5,
              ),
            ),
            child: CheckboxListTile(
              dense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
              title: const Text(
                'I am a parent/guardian and give permission',
                style:
                    TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
              ),
              checkColor: Colors.black,
              fillColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return const Color(0xFFFFD700);
                }
                return Colors.white.withValues(alpha: 0.25);
              }),
              side: const BorderSide(color: Colors.white70, width: 2),
              value: _consentGiven,
              onChanged: readEnough
                  ? (value) => setState(() => _consentGiven = value ?? false)
                  : null,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (emailIsTheBlocker)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.arrow_upward_rounded,
                      color: Color(0xFFFFD700), size: 16),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Enter your email above to continue',
                      style: GoogleFonts.fredoka(
                        color: const Color(0xFFFFD700),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: canSubmit ? _submitConsent : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFFD700),
                foregroundColor: Colors.black,
                disabledBackgroundColor: Colors.white.withAlpha(30),
                disabledForegroundColor: Colors.white54,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              child: Text(
                _submitting
                    ? (_requiresEmailVerification
                        ? 'Sending email...'
                        : 'Saving...')
                    : (_requiresEmailVerification
                        ? 'Send Verification Email ✉️'
                        : 'Give Permission ✓'),
                style: GoogleFonts.fredoka(
                    fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _submitConsent() async {
    if (_requiresEmailVerification) {
      await _startEmailVerification();
      return;
    }
    // 13+ — COPPA verifiable consent is not required. Self-attested consent is
    // recorded truthfully (not labelled 'email_verified', not marked verified).
    setState(() => _submitting = true);
    try {
      await widget.consentService.recordConsent(
        age: widget.declaredAge,
        parentEmail: _parentEmail?.trim(),
        method: 'self_attested',
        allowPhotoAvatar: _allowPhotoAvatar,
        allowAnalytics: _allowAnalytics,
        verified: false,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save consent. Please try again.'),
          backgroundColor: AppColors.errorDeep,
        ),
      );
    }
  }

  /// Test-only consent bypass for Playwright smoke tests. Records an HONEST,
  /// clearly test-only consent method ('debug_bypass') — it does NOT mislabel
  /// consent as 'email_verified'. Reachable only when the build sets the
  /// compile-time `_kConsentTestBypass` flag (`--dart-define`), default OFF.
  Future<void> _debugBypassConsent() async {
    assert(_kConsentTestBypass,
        'consent bypass must only run when CONSENT_TEST_BYPASS is set');
    setState(() => _submitting = true);
    try {
      await widget.consentService.recordConsent(
        age: widget.declaredAge,
        method: 'debug_bypass',
        allowPhotoAvatar: _allowPhotoAvatar,
        allowAnalytics: _allowAnalytics,
        verified: false,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitting = false);
    }
  }

  /// Under-13: ask the backend to email a verification code to the parent, and
  /// move to the code-entry phase. Consent is recorded locally as PENDING
  /// (method 'email_pending', verified=false) — the child does NOT yet have
  /// full access. The screen pops `true` only after the code is verified.
  Future<void> _startEmailVerification() async {
    final email = _parentEmail?.trim() ?? '';
    if (!ParentalConsentService.isValidEmail(email)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid parent/guardian email.'),
          backgroundColor: AppColors.errorDeep,
        ),
      );
      return;
    }
    setState(() => _submitting = true);
    try {
      final result = await widget.consentService.requestEmailVerification(
        age: widget.declaredAge,
        parentEmail: email,
        allowPhotoAvatar: _allowPhotoAvatar,
        allowAnalytics: _allowAnalytics,
      );
      if (!mounted) return;
      if (!result.queued) {
        setState(() => _submitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Could not send the verification email. Please try again.'),
            backgroundColor: AppColors.errorDeep,
          ),
        );
        return;
      }
      setState(() {
        _submitting = false;
        _phase = _ConsentPhase.awaitingCode;
        _verifyError = null;
        _codeExpiryMinutes = result.expiresInMinutes;
      });
      AppTtsService.instance.stop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('Could not send the verification email. Please try again.'),
          backgroundColor: AppColors.errorDeep,
        ),
      );
    }
  }

  /// Submits the code the parent received by email. On success the local
  /// record is promoted to verified ('email_verified', verified=true) and the
  /// screen pops `true` — only now does the child get full access.
  Future<void> _submitVerificationCode() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() => _verifyError = 'Enter the code from your email.');
      return;
    }
    setState(() {
      _verifying = true;
      _verifyError = null;
    });
    try {
      final ok = await widget.consentService.verifyEmailConsent(code: code);
      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _verifying = false;
          _verifyError = _kCodeMismatchMessage;
        });
      }
    } on ApiError catch (error) {
      // The verify endpoint deliberately returns one identical body for every
      // rejection so it never reveals which check failed; the HTTP status is
      // the only thing that separates them. Reading it costs no extra
      // disclosure — the status is already visible to anyone calling the
      // endpoint — but it is the difference between a parent retyping a dead
      // code forever and being told to tap Resend.
      if (!mounted) return;
      setState(() {
        _verifying = false;
        _verifyError = consentVerifyErrorMessage(error.statusCode);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _verifying = false;
        _verifyError = 'Could not verify right now. Please try again.';
      });
    }
  }

  /// Re-sends the verification email to the same parent address.
  Future<void> _resendVerificationEmail() async {
    final email = _parentEmail?.trim() ?? '';
    if (!ParentalConsentService.isValidEmail(email)) return;
    setState(() {
      _verifying = true;
      _verifyError = null;
    });
    try {
      final result = await widget.consentService.requestEmailVerification(
        age: widget.declaredAge,
        parentEmail: email,
        allowPhotoAvatar: _allowPhotoAvatar,
        allowAnalytics: _allowAnalytics,
      );
      if (!mounted) return;
      setState(() {
        _verifying = false;
        _codeExpiryMinutes = result.expiresInMinutes;
        // The old code is dead the moment a new one is issued. Leaving it in
        // the field invites the parent to submit it again, which spends one of
        // the new code's limited attempts on a code that cannot ever match.
        _codeController.clear();
        _verifyError = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _codeExpiryMinutes == null
                ? 'New code sent. Enter the newest code from your email.'
                : 'New code sent — it is good for $_codeExpiryMinutes minutes. '
                    'Enter the newest code from your email.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _verifying = false;
        _verifyError = 'Could not resend right now. Please try again.';
      });
    }
  }

  /// Code-entry phase shown to the parent after the verification email is sent.
  Widget _buildVerificationStep() {
    final email = _parentEmail?.trim() ?? '';
    // This step is the only one the parent cannot scroll past, and its content
    // grows with the parent's email address, the expiry line and any error
    // text — on a short screen or at a large text scale a plain Column would
    // overflow and strand the Confirm button off-screen. LayoutBuilder +
    // IntrinsicHeight keeps the footnote pinned to the bottom on tall screens
    // while letting the whole step scroll once it no longer fits.
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: IntrinsicHeight(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('✉️',
                      style: TextStyle(fontSize: 44),
                      textAlign: TextAlign.center),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'Check your email',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.fredoka(
                      color: const Color(0xFFFFD700),
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'We sent a verification code to:\n$email\n\n'
                    'Enter the code below to confirm you are the parent or guardian. '
                    'Your child cannot start playing until this step is complete.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.fredoka(
                        color: Colors.white70, fontSize: 15),
                  ),
                  if (_codeExpiryMinutes != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'The code expires $_codeExpiryMinutes minutes after it was sent. '
                      'If it stops working, tap "Resend email" for a new one.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.fredoka(
                        color: const Color(0xFFFFD700),
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.lg),
                  TextField(
                    controller: _codeController,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 22, letterSpacing: 4),
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.text,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: 'Verification code',
                      labelStyle: const TextStyle(color: Colors.white70),
                      hintText: 'e.g. 4F2A9C',
                      hintStyle: TextStyle(color: Colors.white.withAlpha(120)),
                      errorText: _verifyError,
                      errorStyle: const TextStyle(
                          color: Color(0xFFFF8A80), fontSize: 12),
                      filled: true,
                      fillColor: Colors.white.withAlpha(25),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Colors.white54),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Colors.white54),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                            color: Color(0xFFFFD700), width: 2),
                      ),
                    ),
                    onChanged: (_) {
                      if (_verifyError != null) {
                        setState(() => _verifyError = null);
                      }
                    },
                  ),
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _verifying ? null : _submitVerificationCode,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFFD700),
                        foregroundColor: Colors.black,
                        disabledBackgroundColor: Colors.white.withAlpha(30),
                        disabledForegroundColor: Colors.white54,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16)),
                      ),
                      child: Text(
                        _verifying ? 'Verifying...' : 'Confirm Consent ✓',
                        style: GoogleFonts.fredoka(
                            fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: _verifying
                            ? null
                            : () => setState(() {
                                  _phase = _ConsentPhase.notice;
                                  _verifyError = null;
                                  _codeController.clear();
                                }),
                        child: const Text('Change email',
                            style: TextStyle(color: Colors.white54)),
                      ),
                      TextButton(
                        onPressed: _verifying ? null : _resendVerificationEmail,
                        child: const Text('Resend email',
                            style: TextStyle(color: Color(0xFFFFD700))),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    'Consent is recorded as pending until verification '
                    'completes.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: Colors.white.withAlpha(120), fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Collapsible "What this means for me" card written at a 4th-grade reading level.
/// Sits between the child-facing intro and the parent legal notice, so the child
/// can read it while waiting for a grown-up to handle the rest.
class _KidSummaryCard extends StatefulWidget {
  const _KidSummaryCard();

  @override
  State<_KidSummaryCard> createState() => _KidSummaryCardState();
}

class _KidSummaryCardState extends State<_KidSummaryCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF7C4DFF).withAlpha(25),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF7C4DFF).withAlpha(120)),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  const Text('🧒', style: TextStyle(fontSize: 22)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'What this means for me',
                      style: GoogleFonts.fredoka(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: Colors.white54,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Divider(color: Colors.white24, height: 1),
                  const SizedBox(height: 10),
                  _kidPoint('📖',
                      'Stories are made just for YOU — your name is the hero!'),
                  _kidPoint('🔒',
                      'Your stories are saved safely — a grown-up can see or delete them any time.'),
                  _kidPoint('🚫', 'No ads will pop up or follow you around.'),
                  _kidPoint('📸',
                      'A grown-up decides if you can use a photo for your character.'),
                  _kidPoint('🛡️',
                      'A grown-up can change or delete everything, any time.'),
                  _kidPoint(
                      '✅', 'Once a grown-up says yes, your adventure begins!'),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _kidPoint(String emoji, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 16)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: GoogleFonts.fredoka(
                color: Colors.white70,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
