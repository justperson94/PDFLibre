import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../theme/app_theme.dart';

/// Cancel token -- checked periodically by the task to abort
class CancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// Runs the task immediately and shows the existing progress dialog if needed.
///
/// [showDelay] avoids flashing a dialog for short tasks. A displayed dialog can
/// remain visible for [minVisibleDuration], without delaying the actual task.
/// Cancellation sets the token before invoking [onCancel] and waits for the task
/// to finish before removing the dialog. The callback may cancel a native task.
///
/// Returns true on completion, false on cancel/error.
Future<bool> runWithProgressDialog({
  required BuildContext context,
  required String title,
  Duration showDelay = Duration.zero,
  Duration minVisibleDuration = Duration.zero,
  VoidCallback? onCancel,
  required Future<void> Function(
    void Function(int current, int total) onProgress,
    CancelToken cancelToken,
  )
  task,
}) async {
  if (!context.mounted) return false;
  final navigator = Navigator.of(context, rootNavigator: true);
  final cancelToken = CancelToken();
  final progress = ValueNotifier(const _ProgressState());
  DialogRoute<void>? route;
  Timer? showTimer;
  Timer? minimumTimer;
  Completer<void>? minimumVisible;
  var taskFinished = false;
  var succeeded = false;

  void finishMinimumWait() {
    minimumTimer?.cancel();
    final wait = minimumVisible;
    if (wait != null && !wait.isCompleted) wait.complete();
  }

  void cancel() {
    if (cancelToken.isCancelled) return;
    cancelToken.cancel();
    final before = progress.value;
    progress.value = _ProgressState(
      current: before.current,
      total: before.total,
      cancelling: true,
    );
    try {
      if (context.mounted) onCancel?.call();
    } catch (error, stack) {
      debugPrint('[PDFLibre] Progress cancellation failed: $error\n$stack');
    }
  }

  void showProgress() {
    if (taskFinished) return;
    if (!context.mounted || !navigator.mounted) {
      cancelToken.cancel();
      return;
    }
    final themes = InheritedTheme.capture(from: context, to: navigator.context);
    final dialog = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      barrierColor:
          DialogTheme.of(context).barrierColor ??
          Theme.of(context).dialogTheme.barrierColor ??
          Colors.black54,
      themes: themes,
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      builder: (_) => ValueListenableBuilder<_ProgressState>(
        valueListenable: progress,
        builder: (context, state, _) => _ProgressDialog(
          title: title,
          current: state.current,
          total: state.total,
          cancelling: state.cancelling,
          onCancel: cancel,
        ),
      ),
    );
    route = dialog;
    if (minVisibleDuration > Duration.zero) {
      minimumVisible = Completer<void>();
      minimumTimer = Timer(minVisibleDuration, finishMinimumWait);
    }
    unawaited(
      navigator.push<void>(dialog).then((_) {
        // A parent navigator may remove this route while the task is active.
        // Never treat a result from that abandoned dialog as successful.
        if (!taskFinished) cancelToken.cancel();
        finishMinimumWait();
      }),
    );
  }

  if (showDelay > Duration.zero) {
    showTimer = Timer(showDelay, showProgress);
  } else {
    showProgress();
  }

  try {
    await task((current, total) {
      if (taskFinished || cancelToken.isCancelled) return;
      progress.value = _ProgressState(current: current, total: total);
    }, cancelToken);
    succeeded = true;
  } catch (error, stack) {
    debugPrint('[PDFLibre] Progress task failed: $error\n$stack');
  } finally {
    taskFinished = true;
    showTimer?.cancel();
    final dialog = route;
    if (dialog != null && dialog.isActive && minimumVisible != null) {
      await minimumVisible!.future;
    }
    // Remove only our route, even if another dialog is now above it.
    if (navigator.mounted && dialog != null && dialog.isActive) {
      navigator.removeRoute(dialog);
    }
    finishMinimumWait();
    progress.dispose();
  }
  return succeeded && !cancelToken.isCancelled && context.mounted;
}

class _ProgressState {
  const _ProgressState({
    this.current = 0,
    this.total = 1,
    this.cancelling = false,
  });

  final int current;
  final int total;
  final bool cancelling;
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({
    required this.title,
    required this.current,
    required this.total,
    required this.cancelling,
    required this.onCancel,
  });

  final String title;
  final int current;
  final int total;
  final bool cancelling;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final progress = total > 0 ? (current / total).clamp(0.0, 1.0) : 0.0;
    final percent = (progress * 100).round();

    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: context.colors.surfacePrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.roundedXl),
          side: BorderSide(color: context.colors.borderSubtle),
        ),
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(AppTheme.spacingXl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: context.colors.foregroundPrimary,
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacingLg),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              AppTheme.roundedSm,
                            ),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 6,
                              backgroundColor: context.colors.borderSubtle,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                context.colors.accentPrimary,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppTheme.spacingMd),
                        Text(
                          '$percent%',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: context.colors.accentPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppTheme.spacingSm),
                    Text(
                      cancelling
                          ? s.cancelling
                          : s.progressText(current, total),
                      style: TextStyle(
                        fontSize: 13,
                        color: context.colors.foregroundMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: context.colors.borderSubtle),
              Container(
                height: 52,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.spacingLg,
                ),
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(80, 36),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.roundedMd),
                    ),
                    side: BorderSide(color: context.colors.borderSubtle),
                  ),
                  onPressed: cancelling ? null : onCancel,
                  child: Text(
                    cancelling ? s.cancelling : s.cancel,
                    style: TextStyle(color: context.colors.foregroundSecondary),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
