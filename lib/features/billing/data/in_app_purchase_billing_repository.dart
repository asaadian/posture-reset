// lib/features/billing/data/in_app_purchase_billing_repository.dart

import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import '../../../core/config/app_env.dart';

import '../domain/billing_models.dart';
import '../domain/billing_repository.dart';

class InAppPurchaseBillingRepository implements BillingRepository {
  InAppPurchaseBillingRepository({InAppPurchase? inAppPurchase})
    : _iap = inAppPurchase ?? InAppPurchase.instance;

  final InAppPurchase _iap;

  @override
  Future<bool> isAvailable() {
    return _iap.isAvailable();
  }

  @override
  Stream<List<PurchaseDetails>> get purchaseUpdates {
    return _iap.purchaseStream;
  }

  @override
  Future<List<BillingProductDetails>> loadProducts({
    required Set<String> productIds,
  }) async {
    final response = await _iap.queryProductDetails(productIds);

    if (response.error != null) {
      throw StateError(response.error!.message);
    }

    return response.productDetails
        .where(_isSupportedPlan)
        .map((product) {
          return BillingProductDetails(
            id: product.id,
            title: product.title,
            description: product.description,
            price: product.price,
            rawPrice: product.rawPrice,
            currencyCode: product.currencyCode,
          );
        })
        .toList(growable: false);
  }

  @override
  Future<void> buyNonConsumable({
    required String productId,
    String? applicationUserName,
  }) async {
    final response = await _iap.queryProductDetails({productId});

    if (response.error != null) {
      throw StateError(response.error!.message);
    }

    final products = response.productDetails.where(_isSupportedPlan);
    if (products.isEmpty) {
      throw StateError('Product not found: $productId');
    }

    final product = products.first;
    final purchaseParam = PurchaseParam(
      productDetails: product,
      applicationUserName: applicationUserName,
    );

    final started = await _iap.buyNonConsumable(purchaseParam: purchaseParam);

    if (!started) {
      throw StateError('Purchase flow could not be started.');
    }
  }

  bool _isSupportedPlan(ProductDetails product) {
    if (product.id != AppEnv.monthlyAccessProductId) return true;
    if (product is! GooglePlayProductDetails) return false;

    final index = product.subscriptionIndex;
    final offers = product.productDetails.subscriptionOfferDetails;
    if (index == null || offers == null) return false;

    final offer = offers[index];
    if (offer.offerId != null || offer.pricingPhases.length != 1) return false;

    final phase = offer.pricingPhases.single;
    return phase.billingPeriod == 'P1M' &&
        phase.recurrenceMode == RecurrenceMode.infiniteRecurring &&
        offer.installmentPlanDetails == null;
  }

  @override
  Future<void> restorePurchases() {
    return _iap.restorePurchases();
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) {
    return _iap.completePurchase(purchase);
  }
}
