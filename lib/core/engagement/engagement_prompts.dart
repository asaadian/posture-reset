import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:in_app_review/in_app_review.dart';

/// Local, per-account prompt cadence. Opening Play is not proof of a review.
class EngagementPrompts {
  EngagementPrompts._();

  static const testMode = bool.fromEnvironment('DESK_ENGAGEMENT_TEST_MODE');
  static const offerInterval = testMode ? Duration(minutes: 2) : Duration(days: 3);
  static const ratingInterval = testMode ? Duration(minutes: 2) : Duration(days: 14);
  static const afterRatingOfferDelay = testMode ? Duration(seconds: 30) : Duration(hours: 1);

  static bool _ratingShowing = false;

  static String offerKey(String userId) => 'launch_offer_v2_$userId';
  static String ratingKey(String userId) => 'rate_native_v3_$userId';
  static String pendingKey(String userId) => 'rate_pending_v2_$userId';

  static bool isDue(int now, int? previous, Duration interval) =>
      previous == null || now < previous || now - previous >= interval.inMilliseconds;

  static Future<void> markCompleted(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(pendingKey(userId), true);
    if (testMode) debugPrint('[DeskReview] Session completed; review pending.');
  }

  static Future<bool> maybeRate(
    BuildContext context, {
    required String userId,
    required bool hasCompletedSession,
  }) async {
    if (_ratingShowing) {
      if (testMode) debugPrint('[DeskReview] Request already in progress.');
      return false;
    }
    _ratingShowing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
        if (testMode) debugPrint('[DeskReview] Route not ready; keeping pending request.');
        return false;
      }
      if (!hasCompletedSession && prefs.getBool(pendingKey(userId)) != true) return false;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (!isDue(now, prefs.getInt(ratingKey(userId)), ratingInterval)) {
        if (testMode) debugPrint('[DeskReview] Local cooldown active.');
        return false;
      }

      final review = InAppReview.instance;
      final available = await review.isAvailable();
      if (testMode) debugPrint('[DeskReview] Native review available: $available');
      if (!available) return false;
      if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
        if (testMode) debugPrint('[DeskReview] Route not ready; keeping pending request.');
        return false;
      }
      // Record an attempt, not a displayed dialog or a submitted review.
      await prefs.setInt(ratingKey(userId), now);
      await prefs.setBool(pendingKey(userId), false);
      if (testMode) debugPrint('[DeskReview] Calling requestReview().');
      await review.requestReview();
      if (testMode) debugPrint('[DeskReview] Native request returned; display/submission unknown.');
      return true;
    } catch (error) {
      debugPrint('Rating prompt failed: $error');
      return false;
    } finally {
      _ratingShowing = false;
    }
  }
}
