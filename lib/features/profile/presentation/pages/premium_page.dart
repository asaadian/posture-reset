// lib/features/profile/presentation/pages/premium_page.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/analytics/analytics_event.dart';
import '../../../../core/analytics/analytics_providers.dart';
import '../../../../core/localization/app_text.dart';
import '../../../../shared/layout/responsive_page_scaffold.dart';
import '../../../access/application/access_providers.dart';
import '../../../access/domain/access_models.dart';
import '../../../billing/application/billing_controller.dart';
import '../../../billing/application/billing_providers.dart';
import '../../../billing/application/billing_state.dart';
import '../../../billing/domain/billing_models.dart';

DateTime? _lastPremiumPaywallViewedTrackedAt;

class PremiumPage extends ConsumerStatefulWidget {
  const PremiumPage({super.key});

  @override
  ConsumerState<PremiumPage> createState() => _PremiumPageState();
}

class _PremiumPageState extends ConsumerState<PremiumPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(billingControllerProvider).loadProducts());
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppText.of(context);
    final accessAsync = ref.watch(accessSnapshotProvider);
    final billingController = ref.watch(billingControllerProvider);
    final billingState = billingController.state;

    ref.listen<BillingController>(billingControllerProvider, (previous, next) {
      final previousStatus = previous?.state.status;
      final nextState = next.state;

      if (previousStatus == nextState.status) return;

      if (nextState.status == BillingPurchaseStatus.purchased ||
          nextState.status == BillingPurchaseStatus.restored) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t.get(
                nextState.status == BillingPurchaseStatus.restored
                    ? 'premium_restore_success'
                    : 'premium_purchase_success',
                fallback: nextState.status == BillingPurchaseStatus.restored
                    ? 'Core Access restored successfully.'
                    : 'Core Access unlocked successfully.',
              ),
            ),
          ),
        );
      }

      if (nextState.status == BillingPurchaseStatus.cancelled) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t.get(
                'premium_purchase_cancelled',
                fallback: 'Purchase was cancelled.',
              ),
            ),
          ),
        );
      }

      if (nextState.status == BillingPurchaseStatus.failed) {
        final failureCode = nextState.failure?.code;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              failureCode == 'restore_no_purchase_found'
                  ? t.get(
                      'premium_restore_no_purchase_found',
                      fallback:
                          'No previous Core Access purchase was found for this Google Play account.',
                    )
                  : t.get(
                      'premium_purchase_failed',
                      fallback:
                          'Purchase could not be completed. Please try again.',
                    ),
            ),
          ),
        );
      }
    });

    return ResponsivePageScaffold(
      title: const Text('Premium'),
      bodyBuilder: (context, pageInfo) {
        final accessSnapshot = accessAsync.maybeWhen(
          data: (value) => value,
          orElse: () => AccessSnapshot.guest,
        );

        final hasCoreAccess = accessSnapshot.hasCoreAccess;
        final isSignedIn = accessSnapshot.isAuthenticated;
        final isBusy = accessAsync.isLoading || billingState.isBusy;

        Future<void> handleUnlock() async {
          unawaited(
            ref.read(analyticsServiceProvider).track(
                  const AnalyticsEvent(
                    eventName: AnalyticsEvents.unlockTapped,
                    sourceSurface: AnalyticsSurfaces.premium,
                    featureKey: 'core_access_paywall',
                    entitlementKey: 'core_access',
                    productId: 'core_access_lifetime',
                  ),
                ),
          );

          if (!isSignedIn) {
            final redirect = Uri.encodeComponent('/app/profile/premium');
            context.push('/auth?mode=signin&redirect=$redirect');
            return;
          }

          await billingController.purchaseCoreAccess(
            sourceSurface: AnalyticsSurfaces.premium,
          );
        }

        Future<void> handleRestore() async {
          unawaited(
            ref.read(analyticsServiceProvider).track(
                  const AnalyticsEvent(
                    eventName: AnalyticsEvents.restoreTapped,
                    sourceSurface: AnalyticsSurfaces.premium,
                    featureKey: 'core_access_paywall',
                    entitlementKey: 'core_access',
                    productId: 'core_access_lifetime',
                  ),
                ),
          );

          if (!isSignedIn) {
            final redirect = Uri.encodeComponent('/app/profile/premium');
            context.push('/auth?mode=signin&redirect=$redirect');
            return;
          }

          await billingController.restorePurchases(
            sourceSurface: AnalyticsSurfaces.premium,
          );
        }

        return RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(accessSnapshotProvider);
            await billingController.loadProducts();
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(bottom: pageInfo.isCompact ? 118 : 42),
            children: [
              const _PaywallViewedTracker(),
              _PremiumHeroCard(
                hasCoreAccess: hasCoreAccess,
                isBusy: isBusy,
              ),
              const SizedBox(height: 8),
              _PremiumPurchaseCard(
                hasCoreAccess: hasCoreAccess,
                isSignedIn: isSignedIn,
                isBusy: isBusy,
                billingState: billingState,
                onUnlockPressed: handleUnlock,
                onRestorePressed: handleRestore,
              ),
              if (billingState.failure != null) ...[
                const SizedBox(height: 8),
                _BillingFailureBanner(failure: billingState.failure!),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _PaywallViewedTracker extends ConsumerStatefulWidget {
  const _PaywallViewedTracker();

  @override
  ConsumerState<_PaywallViewedTracker> createState() =>
      _PaywallViewedTrackerState();
}

class _PaywallViewedTrackerState extends ConsumerState<_PaywallViewedTracker> {
  bool _tracked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    if (_tracked) return;
    _tracked = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final now = DateTime.now().toUtc();
      final lastTracked = _lastPremiumPaywallViewedTrackedAt;

      if (lastTracked != null &&
          now.difference(lastTracked) < const Duration(minutes: 5)) {
        return;
      }

      _lastPremiumPaywallViewedTrackedAt = now;

      unawaited(
        ref.read(analyticsServiceProvider).track(
              const AnalyticsEvent(
                eventName: AnalyticsEvents.paywallViewed,
                sourceSurface: AnalyticsSurfaces.premium,
                featureKey: 'core_access_paywall',
                entitlementKey: 'core_access',
                productId: 'core_access_lifetime',
              ),
            ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox.shrink();
  }
}

class _PremiumHeroCard extends StatelessWidget {
  const _PremiumHeroCard({required this.hasCoreAccess, required this.isBusy});

  final bool hasCoreAccess;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0xFF66DCC5).withValues(alpha: 0.45)),
        gradient: const LinearGradient(
          colors: [Color(0xFF092C29), Color(0xFF12635B), Color(0xFF087F79)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Stack(
            alignment: Alignment.topRight,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(24)),
                  child: const Icon(
                    Icons.workspace_premium_rounded,
                    color: Color(0xFF9FF4DC),
                    size: 42,
                  ),
                ),
              ),
              if (isBusy)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            hasCoreAccess ? AppText.get(context, key: 'premium_is_active', fallback: 'Premium is active') : 'Desk Workout Premium',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            hasCoreAccess
                ? AppText.get(context, key: 'premium_toolkit_ready', fallback: 'Your complete recovery toolkit is ready.')
                : AppText.get(context, key: 'premium_hero_subtitle', fallback: 'One payment. More ways to feel better at your desk.'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFFD2E6E7),
              fontSize: 12.5,
              height: 1.4,
            ),
          ),

        ],
      ),
    );
  }
}

class _PremiumPurchaseCard extends StatelessWidget {
  const _PremiumPurchaseCard({
    required this.hasCoreAccess,
    required this.isSignedIn,
    required this.isBusy,
    required this.billingState,
    required this.onUnlockPressed,
    required this.onRestorePressed,
  });

  final bool hasCoreAccess;
  final bool isSignedIn;
  final bool isBusy;
  final BillingState billingState;
  final VoidCallback onUnlockPressed;
  final VoidCallback onRestorePressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final t = AppText.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final benefits = [
      AppText.get(context, key: 'premium_benefit_sessions', fallback: 'Every recovery session'),
      AppText.get(context, key: 'premium_benefit_programs', fallback: 'All guided programs'),
      AppText.get(context, key: 'premium_benefit_quick_fix', fallback: 'Full Quick Fix recommendations'),
      AppText.get(context, key: 'premium_benefit_insights', fallback: 'Insights, history and saved sessions'),
    ];
    final product = billingState.selectedProduct;
    const campaign = bool.fromEnvironment('DESK_LAUNCH_OFFER_ENABLED');
    final showDiscount = campaign && !hasCoreAccess &&
        product != null && product.currencyCode == 'EUR' &&
        (product.rawPrice - 24.99).abs() < 0.001;
    final price = billingState.selectedProduct?.price ??
        t.get(
          'premium_product_price_unavailable',
          fallback: 'Checking Google Play price...',
        );

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          colors: isDark
              ? [
                  colors.primary.withValues(alpha: 0.18),
                  colors.tertiary.withValues(alpha: 0.08),
                  colors.surfaceContainerHigh.withValues(alpha: 0.92),
                ]
              : [
                  colors.primary.withValues(alpha: 0.09),
                  colors.tertiary.withValues(alpha: 0.055),
                  colors.surfaceContainerLowest.withValues(alpha: 0.98),
                ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(
          color: colors.primary.withValues(alpha: isDark ? 0.28 : 0.20),
        ),
        boxShadow: [
          BoxShadow(
            color: colors.primary.withValues(alpha: isDark ? 0.18 : 0.10),
            blurRadius: 28,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PurchaseHeader(
            hasCoreAccess: hasCoreAccess,
            price: price,
            showDiscount: showDiscount,
          ),
          const SizedBox(height: 10),
          Text(
            hasCoreAccess
                ? AppText.get(context, key: 'premium_access_ready', fallback: 'Your Premium access is ready.')
                : AppText.get(context, key: 'premium_no_subscription', fallback: 'Pay once. Keep access. No subscription.'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.3,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          const _PlanSignalLine(),
          const SizedBox(height: 10),
          ...benefits.asMap().entries.map((entry) => Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: colors.surface.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(16), border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.45))),
            child: Row(
              children: [
                Icon(
                  [Icons.play_circle_outline_rounded, Icons.calendar_month_rounded, Icons.bolt_rounded, Icons.insights_rounded][entry.key],
                  color: colors.primary,
                  size: 23,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    entry.value,
                    style: TextStyle(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          )),

          const SizedBox(height: 10),
          _PrimaryPurchaseButton(
            hasCoreAccess: hasCoreAccess,
            isBusy: isBusy,
            billingState: billingState,
            onPressed: onUnlockPressed,
          ),
          const SizedBox(height: 10),
          _RestoreButton(
            isBusy: isBusy,
            onPressed: onRestorePressed,
          ),
          if (!isSignedIn && !hasCoreAccess) ...[
            const SizedBox(height: 9),
            Text(
              t.get(
                'premium_sign_in_hint',
                fallback: 'Sign in first so access can be restored later.',
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.25,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PurchaseHeader extends StatelessWidget {
  const _PurchaseHeader({
    required this.hasCoreAccess,
    required this.price,
    required this.showDiscount,
  });

  final bool hasCoreAccess;
  final String price;
  final bool showDiscount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _PlanDot(active: hasCoreAccess),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            hasCoreAccess ? AppText.get(context, key: 'premium_active_label', fallback: 'Premium active') : AppText.get(context, key: 'premium_lifetime_label', fallback: 'Premium lifetime'),

            style: theme.textTheme.titleLarge?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w900,
              height: 1.05,
            ),
          ),
        ),
          ],
        ),
        const SizedBox(height: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: colors.primary.withValues(alpha: 0.12),
                border: Border.all(
                  color: colors.primary.withValues(alpha: 0.20),
                ),
              ),
              child: Text(
                AppText.get(context, key: 'premium_pay_once', fallback: 'Pay once'),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(height: 7),
            if (showDiscount)
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(AppText.get(context, key: 'premium_previous_price', fallback: '€30.00'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colors.onSurfaceVariant, decoration: TextDecoration.lineThrough)),
                  Text(AppText.get(context, key: 'premium_discount_17', fallback: '17% off'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colors.primary, fontWeight: FontWeight.w800)),
                ],
              ),
            Text(
              price,
              style: theme.textTheme.displayMedium?.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w900,
                letterSpacing: -0.4,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PlanSignalLine extends StatelessWidget {
  const _PlanSignalLine();

  @override
  Widget build(BuildContext context) {
    final t = AppText.of(context);

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _SignalPill(
          icon: Icons.all_inclusive_rounded,
          label: t.get(
            'premium_signal_lifetime',
            fallback: 'Lifetime',
          ),
        ),
        _SignalPill(
          icon: Icons.restore_rounded,
          label: t.get(
            'premium_signal_restore',
            fallback: 'Restore supported',
          ),
        ),
        _SignalPill(
          icon: Icons.block_rounded,
          label: t.get(
            'premium_signal_no_subscription',
            fallback: 'No subscription',
          ),
        ),
      ],
    );
  }
}







String _purchaseButtonLabel(BuildContext context, BillingState state) {
  final t = AppText.of(context);
  if (state.status == BillingPurchaseStatus.loadingProducts) {
    return t.get('premium_loading_products', fallback: 'Loading price...');
  }
  if (state.status == BillingPurchaseStatus.purchasing ||
      state.status == BillingPurchaseStatus.verifying) {
    return t.get('premium_purchase_processing', fallback: 'Processing...');
  }
  if (!state.isStoreAvailable || state.selectedProduct == null) {
    return t.get('premium_product_unavailable', fallback: 'Premium unavailable');
  }
  return '${t.get('premium_unlock_label', fallback: 'Unlock Premium')} · ${state.selectedProduct!.price}';
}

String _billingFailureMessage(BuildContext context, BillingFailure failure) {
  final message = failure.message.trim();
  if (message.isNotEmpty) return message;
  return AppText.of(context).get(
    'premium_purchase_failed',
    fallback: 'Purchase could not be completed. Please try again.',
  );
}

class _PrimaryPurchaseButton extends StatelessWidget {
  const _PrimaryPurchaseButton({
    required this.hasCoreAccess,
    required this.isBusy,
    required this.billingState,
    required this.onPressed,
  });

  final bool hasCoreAccess;
  final bool isBusy;
  final BillingState billingState;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = AppText.of(context);

    return SizedBox(
      width: double.infinity,
      height: 56,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: const Color(0xFF08766B), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
        onPressed: hasCoreAccess || isBusy ? null : onPressed,
        icon: isBusy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                hasCoreAccess
                    ? Icons.check_circle_rounded
                    : Icons.lock_open_rounded,
              ),
        label: Text(
          hasCoreAccess
              ? t.get(
                  'premium_already_unlocked_cta',
                  fallback: 'Already unlocked',
                )
              : _purchaseButtonLabel(context, billingState),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

class _RestoreButton extends StatelessWidget {
  const _RestoreButton({
    required this.isBusy,
    required this.onPressed,
  });

  final bool isBusy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = AppText.of(context);

    return SizedBox(
      width: double.infinity,
      height: 48,
      child: OutlinedButton.icon(
        onPressed: isBusy ? null : onPressed,
        icon: const Icon(Icons.restore_rounded),
        label: Text(
          t.get(
            'premium_restore_cta',
            fallback: 'Restore',
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

class _BillingFailureBanner extends StatelessWidget {
  const _BillingFailureBanner({required this.failure});

  final BillingFailure failure;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.78),
        border: Border.all(
          color: theme.colorScheme.error.withValues(alpha: 0.24),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 20,
            color: theme.colorScheme.onErrorContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _billingFailureMessage(context, failure),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onErrorContainer,
                height: 1.3,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SignalPill extends StatelessWidget {
  const _SignalPill({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final foreground = colors.primary;

    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: isDark
            ? colors.surfaceContainerHighest.withValues(alpha: 0.42)
            : colors.surface.withValues(alpha: 0.72),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: isDark ? 0.68 : 0.52),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: foreground),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanDot extends StatelessWidget {
  const _PlanDot({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Container(
      width: 27,
      height: 27,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: active ? colors.primary : colors.outlineVariant,
          width: 2,
        ),
      ),
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: active ? 13 : 0,
          height: active ? 13 : 0,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.primary,
          ),
        ),
      ),
    );
  }
}

