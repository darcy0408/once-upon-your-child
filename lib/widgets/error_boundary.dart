import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/age_band_theme.dart';
import '../theme/app_theme.dart';

class ErrorBoundary extends StatefulWidget {
  final Widget child;
  final Widget Function(
          BuildContext context, Object error, StackTrace? stackTrace)?
      fallbackBuilder;
  final VoidCallback? onRetry;
  final void Function(Object error, StackTrace stackTrace)? onError;

  /// Whether to catch errors even when running in a test environment.
  /// Defaults to false to avoid interfering with flutter_test.
  static bool shouldCatchInTests = false;

  const ErrorBoundary({
    super.key,
    required this.child,
    this.fallbackBuilder,
    this.onRetry,
    this.onError,
  });

  @override
  State<ErrorBoundary> createState() => _ErrorBoundaryState();
}

class _ErrorBoundaryState extends State<ErrorBoundary> {
  Object? _error;
  StackTrace? _stackTrace;
  FlutterExceptionHandler? _previousHandler;

  bool get _shouldOverrideHandler {
    if (ErrorBoundary.shouldCatchInTests) return true;
    // On web, Platform.environment is not available, so just check kDebugMode
    if (kIsWeb) return !kDebugMode;
    return !kDebugMode || !Platform.environment.containsKey('FLUTTER_TEST');
  }

  @override
  void initState() {
    super.initState();
    if (_shouldOverrideHandler) {
      _previousHandler = FlutterError.onError;
      FlutterError.onError = _handleFlutterError;
    }
  }

  @override
  void dispose() {
    if (_shouldOverrideHandler) {
      FlutterError.onError = _previousHandler;
    }
    super.dispose();
  }

  void _handleFlutterError(FlutterErrorDetails details) {
    // _previousHandler?.call(details); // Consumed by ErrorBoundary

    if (!mounted || _error != null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          _error = details.exception;
          _stackTrace = details.stack;
        });
      }
    });

    widget.onError?.call(
      details.exception,
      details.stack ?? StackTrace.empty,
    );
    _logError(details);
  }

  void _logError(FlutterErrorDetails details) {
    debugPrint('Caught error in ErrorBoundary: ${details.exception}');
    debugPrintStack(stackTrace: details.stack);
  }

  void _resetError() {
    if (!mounted) return;
    setState(() {
      _error = null;
      _stackTrace = null;
    });
    if (widget.onRetry != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => widget.onRetry?.call());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      final fallback = widget.fallbackBuilder?.call(
        context,
        _error!,
        _stackTrace,
      );
      if (fallback != null) return fallback;

      // The scaffold is the band's dark one; headlineSmall keeps a dark ink.
      final ink = Theme.of(context).extension<AgeBandThemeData>()?.quietOnDark;

      return Scaffold(
        body: Center(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, color: Colors.red, size: 48),
                  const SizedBox(height: 16),
                  Text(
                    'Oops! Something went wrong.',
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(color: ink),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: Text(
                      _error.toString(),
                      style: const TextStyle(color: Colors.grey),
                      textAlign: TextAlign.center,
                      softWrap: true,
                    ),
                  ),
                  if (_stackTrace != null) ...[
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text('Details (for debugging)',
                            style: TextStyle(color: ink)),
                        iconColor: ink,
                        collapsedIconColor: ink,
                        children: [
                          Text(
                            (_stackTrace ?? StackTrace.empty).toString(),
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.grey,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  ElevatedButton.icon(
                    onPressed: _resetError,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Try Again'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return widget.child;
  }
}
