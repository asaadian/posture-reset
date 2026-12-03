// lib/features/access/data/supabase_entitlements_repository.dart

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_env.dart';
import '../domain/access_models.dart';
import '../domain/entitlements_repository.dart';

class SupabaseEntitlementsRepository implements EntitlementsRepository {
  const SupabaseEntitlementsRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<AccessSnapshot> fetchActiveEntitlements(String userId) async {
    try {
      Future<List<Map<String, dynamic>>> loadRows() async => await _client
          .from('user_entitlements')
          .select('entitlement_key,status,expires_at,product_id')
          .eq('user_id', userId);

      var rows = await loadRows();
      if (AppEnv.monthlyAccessEnabled &&
          rows.any(
            (row) => row['product_id'] == AppEnv.monthlyAccessProductId,
          )) {
        try {
          await _client.functions
              .invoke(
                'verify_purchase',
                body: {'platform': 'android', 'refreshMonthly': true},
              )
              .timeout(const Duration(seconds: 5));
          rows = await loadRows();
        } catch (_) {
          // Keep the last verified access until its recorded expiry.
        }
      }

      final entitlements = <Entitlement>{};
      DateTime? coreExpiry;

      for (final row in rows) {
        if (!const ['active', 'granted'].contains(row['status'])) continue;
        final expiry = row['expires_at'];
        final expiresAt = expiry == null
            ? null
            : DateTime.tryParse(expiry.toString());
        if (expiry != null) {
          if (expiresAt == null || !expiresAt.isAfter(DateTime.now().toUtc())) {
            continue;
          }
        }
        final entitlement = Entitlement.fromKey(
          row['entitlement_key'] as String?,
        );

        if (entitlement != null) {
          entitlements.add(entitlement);
          if (entitlement == Entitlement.coreAccess) coreExpiry = expiresAt;
        }
      }

      return AccessSnapshot(
        userId: userId,
        entitlements: entitlements,
        coreAccessExpiresAt: coreExpiry,
      );
    } on PostgrestException catch (error, stackTrace) {
      debugPrint('fetchActiveEntitlements failed: ${error.message}');
      debugPrintStack(stackTrace: stackTrace);
      return AccessSnapshot(userId: userId, entitlements: const {});
    } catch (error, stackTrace) {
      debugPrint('fetchActiveEntitlements failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      return AccessSnapshot(userId: userId, entitlements: const {});
    }
  }
}
