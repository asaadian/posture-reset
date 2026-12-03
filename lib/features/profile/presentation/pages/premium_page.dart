// lib/features/profile/presentation/pages/premium_page.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/analytics/analytics_event.dart';
import '../../../../core/analytics/analytics_providers.dart';
import '../../../../core/localization/app_text.dart';
import '../../../../core/config/app_env.dart';
import '../../../access/application/access_providers.dart';
import '../../../access/domain/access_models.dart';
import '../../../billing/application/billing_providers.dart';
import '../../../billing/application/billing_state.dart';
import '../../../billing/domain/billing_models.dart';

DateTime? _lastPremiumPaywallViewedTrackedAt;

class PremiumPage extends ConsumerWidget {
  const PremiumPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppText.of(context);
    final accessAsync = ref.watch(accessSnapshotProvider);
    final billingController = ref.watch(billingControllerProvider);
    final billingState = billingController.state;

    ref.listen(
      billingControllerProvider.select((controller) => controller.state.status),
      (previous, next) {
        final nextState = ref.read(billingControllerProvider).state;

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
      },
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        body: Builder(
          builder: (context) {
            final accessSnapshot = accessAsync.maybeWhen(
              data: (value) => value,
              orElse: () => AccessSnapshot.guest,
            );

            final hasCoreAccess = accessSnapshot.hasCoreAccess;
            final isSignedIn = accessSnapshot.isAuthenticated;
            final isBusy = accessAsync.isLoading || billingState.isBusy;

            Future<void> handleUnlock(String productId) async {
              unawaited(
                ref
                    .read(analyticsServiceProvider)
                    .track(
                      AnalyticsEvent(
                        eventName: AnalyticsEvents.unlockTapped,
                        sourceSurface: AnalyticsSurfaces.premium,
                        featureKey: 'core_access_paywall',
                        entitlementKey: 'core_access',
                        productId: productId,
                      ),
                    ),
              );

              if (!isSignedIn) {
                final redirect = Uri.encodeComponent('/app/profile/premium');
                context.push('/auth?mode=signin&redirect=$redirect');
                return;
              }

              await billingController.purchaseCoreAccess(
                productId: productId,
                sourceSurface: AnalyticsSurfaces.premium,
              );
            }

            Future<void> handleRestore() async {
              unawaited(
                ref
                    .read(analyticsServiceProvider)
                    .track(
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
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewPaddingOf(context).bottom + 8,
                ),
                children: [
                  const _PaywallViewedTracker(),
                  _PremiumHeroCard(
                    hasCoreAccess: hasCoreAccess,
                    isBusy: isBusy,
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: _PremiumPurchaseCard(
                      hasCoreAccess: hasCoreAccess,
                      isSignedIn: isSignedIn,
                      isBusy: isBusy,
                      billingState: billingState,
                      onUnlockPressed: () =>
                          handleUnlock(AppEnv.coreAccessProductId),
                      onSubscribePressed: () =>
                          handleUnlock(AppEnv.monthlyAccessProductId),
                      onRestorePressed: handleRestore,
                    ),
                  ),
                  if (AppEnv.monthlyAccessEnabled) const _SubscriptionLinks(),
                  if (billingState.failure != null) ...[
                    const SizedBox(height: 8),
                    _BillingFailureBanner(failure: billingState.failure!),
                  ],
                ],
              ),
            );
          },
        ),
      ),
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
        ref
            .read(analyticsServiceProvider)
            .track(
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
    final theme = Theme.of(context);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
      child: Stack(
        children: [
          Positioned.fill(
            child: Image.asset(
              'assets/images/premium.png',
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              errorBuilder: (_, __, ___) =>
                  const ColoredBox(color: Color(0xFF123D36)),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    const Color(0xFF082D29).withValues(alpha: 0.96),
                  ],
                  stops: const [0.35, 1],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.viewPaddingOf(context).top + 155,
              16,
              14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasCoreAccess
                      ? AppText.get(
                          context,
                          key: 'premium_is_active',
                          fallback: 'Premium is active',
                        )
                      : 'Desk Workout Premium',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  hasCoreAccess
                      ? AppText.get(
                          context,
                          key: 'premium_toolkit_ready',
                          fallback: 'Your complete recovery toolkit is ready.',
                        )
                      : AppText.get(
                          context,
                          key: 'premium_hero_subtitle',
                          fallback: 'Unlock every session and guided program.',
                        ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: const Color(0xFFE0F5EC),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            top: MediaQuery.viewPaddingOf(context).top + 6,
            left: 12,
            child: Material(
              color: const Color(0xB309302A),
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.goNamed('dashboard');
                  }
                },
                icon: const Icon(Icons.close_rounded, color: Colors.white),
              ),
            ),
          ),
          if (isBusy)
            Positioned(
              top: MediaQuery.viewPaddingOf(context).top + 14,
              right: 14,
              child: const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PlanWaveClipper extends CustomClipper<Path> {
  const _PlanWaveClipper();
  @override
  Path getClip(Size size) {
    final w = size.width;
    final h = size.height;
    return Path()
      ..moveTo(0, 27)
      ..quadraticBezierTo(0, 0, 27, 0)
      ..lineTo(w * .43, 0)
      ..cubicTo(w * .57, 0, w * .55, 22, w * .70, 22)
      ..lineTo(w - 26, 22)
      ..quadraticBezierTo(w, 22, w, 48)
      ..lineTo(w, h - 26)
      ..quadraticBezierTo(w, h, w - 26, h)
      ..lineTo(26, h)
      ..quadraticBezierTo(0, h, 0, h - 26)
      ..close();
  }

  @override
  bool shouldReclip(covariant _PlanWaveClipper oldClipper) => false;
}

class _MonthlyPlanCard extends StatelessWidget {
  const _MonthlyPlanCard({
    required this.product,
    required this.isBusy,
    required this.onPressed,
  });

  final BillingProductDetails? product;
  final bool isBusy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = AppText.of(context);
    const foreground = Color(0xFF103C31);
    final price = product?.price;
    final priceLabel = price == null
        ? t.get(
            isBusy ? 'premium_loading_products' : 'premium_product_unavailable',
            fallback: isBusy ? 'Loading price…' : 'Premium unavailable',
          )
        : '$price ${t.get('premium_per_month', fallback: '/ month')}';

    return ClipPath(
      clipper: const _PlanWaveClipper(),
      child: Container(
        color: Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFFBCEBCB)
            : const Color(0xFFD8E1ED),
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 45),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t.get('premium_plan_monthly', fallback: 'Monthly'),
              style: const TextStyle(
                color: foreground,
                fontSize: 17,
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              priceLabel,
              style: const TextStyle(
                color: foreground,
                fontSize: 22,
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              t.get(
                'premium_monthly_renewal',
                fallback: 'Renews monthly. Cancel anytime in Google Play.',
              ),
              style: const TextStyle(color: foreground),
            ),
            const SizedBox(height: 7),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: foreground,
                foregroundColor: Colors.white,
              ),
              onPressed: isBusy || price == null ? null : onPressed,
              child: Text(t.get('premium_subscribe', fallback: 'Subscribe')),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubscriptionLinks extends StatelessWidget {
  const _SubscriptionLinks();

  @override
  Widget build(BuildContext context) {
    final t = AppText.of(context);
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        TextButton(
          onPressed: () => context.pushNamed('legal-terms'),
          child: Text(t.get('settings_terms_title', fallback: 'Terms of Use')),
        ),
        TextButton(
          onPressed: () => context.pushNamed('legal-privacy'),
          child: Text(
            t.get('settings_privacy_policy_title', fallback: 'Privacy Policy'),
          ),
        ),
        TextButton(
          onPressed: () async {
            final opened = await launchUrl(
              Uri.https('play.google.com', '/store/account/subscriptions', {
                'sku': AppEnv.monthlyAccessProductId,
                'package': AppEnv.androidPackageName,
              }),
              mode: LaunchMode.externalApplication,
            );
            if (!opened && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    t.get(
                      'premium_manage_unavailable',
                      fallback: 'Open Google Play to manage your subscription.',
                    ),
                  ),
                ),
              );
            }
          },
          child: Text(
            t.get(
              'premium_manage_subscription',
              fallback: 'Manage subscription',
            ),
          ),
        ),
      ],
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
    required this.onSubscribePressed,
    required this.onRestorePressed,
  });

  final bool hasCoreAccess;
  final bool isSignedIn;
  final bool isBusy;
  final BillingState billingState;
  final VoidCallback onUnlockPressed;
  final VoidCallback onSubscribePressed;
  final VoidCallback onRestorePressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppText.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final benefits = [
      AppText.get(
        context,
        key: 'premium_benefit_sessions',
        fallback: 'Every recovery session',
      ),
      AppText.get(
        context,
        key: 'premium_benefit_programs',
        fallback: 'All guided programs',
      ),
      AppText.get(
        context,
        key: 'premium_benefit_quick_fix',
        fallback: 'Full Quick Fix recommendations',
      ),
      AppText.get(
        context,
        key: 'premium_benefit_insights',
        fallback: 'Insights, history and saved sessions',
      ),
    ];
    final product = billingState.selectedProduct;
    final showMonthly = AppEnv.monthlyAccessEnabled && !hasCoreAccess;
    final monthlyProduct = billingState.products
        .where((product) => product.id == AppEnv.monthlyAccessProductId)
        .firstOrNull;
    const campaign = bool.fromEnvironment('DESK_LAUNCH_OFFER_ENABLED');
    final showDiscount =
        campaign &&
        !hasCoreAccess &&
        product != null &&
        product.currencyCode == 'EUR' &&
        (product.rawPrice - 24.99).abs() < 0.001;
    final price =
        billingState.selectedProduct?.price ??
        t.get(
          'premium_product_price_unavailable',
          fallback: 'Checking Google Play price...',
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showMonthly)
          _MonthlyPlanCard(
            product: monthlyProduct,
            isBusy: isBusy,
            onPressed: onSubscribePressed,
          ),
        Transform.translate(
          offset: Offset(0, showMonthly ? -34 : 0),
          child: ClipPath(
            clipper: const _PlanWaveClipper(),
            child: Theme(
              data: isDark
                  ? theme
                  : ThemeData.dark().copyWith(
                      colorScheme: const ColorScheme.dark(
                        primary: Color(0xFFA8DFCF),
                        onSurface: Color(0xFFF5FAFC),
                        onSurfaceVariant: Color(0xFFCADCE5),
                        outline: Color(0xFF7892A2),
                      ),
                    ),
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 26, 14, 12),
                color: isDark
                    ? const Color(0xFF102E2A)
                    : const Color(0xFF223B50),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _PurchaseHeader(
                      hasCoreAccess: hasCoreAccess,
                      price: price,
                      showDiscount: showDiscount,
                    ),
                    const SizedBox(height: 8),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final tileWidth = (constraints.maxWidth - 8) / 2;
                        return Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: benefits
                              .asMap()
                              .entries
                              .map(
                                (entry) => SizedBox(
                                  width: tileWidth,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          [
                                            Icons.play_circle_outline_rounded,
                                            Icons.calendar_month_rounded,
                                            Icons.bolt_rounded,
                                            Icons.insights_rounded,
                                          ][entry.key],
                                          color: const Color(0xFFA8DFCF),
                                          size: 17,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            entry.value,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: const Color(
                                                    0xFFF5FAFC,
                                                  ),
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    _PrimaryPurchaseButton(
                      hasCoreAccess: hasCoreAccess,
                      isBusy: isBusy,
                      billingState: billingState,
                      onPressed: onUnlockPressed,
                    ),
                    const SizedBox(height: 10),
                    _RestoreButton(isBusy: isBusy, onPressed: onRestorePressed),
                    if (!isSignedIn && !hasCoreAccess) ...[
                      const SizedBox(height: 9),
                      Text(
                        t.get(
                          'premium_sign_in_hint',
                          fallback:
                              'Sign in first so access can be restored later.',
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: const Color(0xFFCADCE5),
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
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
    final accent = theme.brightness == Brightness.dark
        ? const Color(0xFF9FE9CC)
        : const Color(0xFF075C49);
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
                hasCoreAccess
                    ? AppText.get(
                        context,
                        key: 'premium_active_label',
                        fallback: 'Premium active',
                      )
                    : AppText.get(
                        context,
                        key: 'premium_lifetime_label',
                        fallback: 'Premium lifetime',
                      ),

                style: theme.textTheme.titleLarge?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w900,
                  height: 1.05,
                ),
              ),
            ),
          ],
        ),
        if (!hasCoreAccess) const SizedBox(height: 8),
        if (!hasCoreAccess)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: accent.withValues(alpha: 0.12),
                  border: Border.all(color: accent.withValues(alpha: 0.20)),
                ),
                child: Text(
                  AppText.get(
                    context,
                    key: 'premium_pay_once',
                    fallback: 'Pay once',
                  ),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: accent,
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
                    Text(
                      AppText.get(
                        context,
                        key: 'premium_previous_price',
                        fallback: '€30.00',
                      ),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                    Text(
                      AppText.get(
                        context,
                        key: 'premium_discount_17',
                        fallback: '17% off',
                      ),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: accent,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              Text(
                price,
                style: theme.textTheme.displayMedium?.copyWith(
                  color: accent,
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
    return t.get(
      'premium_product_unavailable',
      fallback: 'Premium unavailable',
    );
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
      height: 48,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF08766B),
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        onPressed: hasCoreAccess || !billingState.canPurchase || isBusy
            ? null
            : onPressed,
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
  const _RestoreButton({required this.isBusy, required this.onPressed});

  final bool isBusy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = AppText.of(context);

    return SizedBox(
      width: double.infinity,
      height: 42,
      child: OutlinedButton.icon(
        onPressed: isBusy ? null : onPressed,
        icon: const Icon(Icons.restore_rounded),
        label: Text(
          t.get('premium_restore_cta', fallback: 'Restore'),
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
