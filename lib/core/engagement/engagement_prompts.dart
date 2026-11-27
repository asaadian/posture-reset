import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../localization/app_text.dart';

/// Local, per-account prompt cadence. Opening Play is not proof of a review.
class EngagementPrompts {
  EngagementPrompts._();

  static const testMode = bool.fromEnvironment('DESK_ENGAGEMENT_TEST_MODE');
  static const offerInterval = testMode ? Duration(minutes: 2) : Duration(days: 3);
  static const ratingInterval = testMode ? Duration(minutes: 2) : Duration(days: 14);
  static const afterRatingOfferDelay = testMode ? Duration(seconds: 30) : Duration(hours: 1);

  static bool _ratingShowing = false;

  static String offerKey(String userId) => 'launch_offer_v2_$userId';
  static String ratingKey(String userId) => 'rate_prompt_v2_$userId';
  static String pendingKey(String userId) => 'rate_pending_v2_$userId';

  static bool isDue(int now, int? previous, Duration interval) =>
      previous == null || now < previous || now - previous >= interval.inMilliseconds;

  static Future<void> markCompleted(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(pendingKey(userId), true);
  }

  static Future<bool> maybeRate(
    BuildContext context, {
    required String userId,
    required bool hasCompletedSession,
  }) async {
    if (_ratingShowing) return false;
    _ratingShowing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return false;
      if (prefs.getBool('play_store_rating_opened_v1') == true) return false;
      if (!hasCompletedSession && prefs.getBool(pendingKey(userId)) != true) return false;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (!isDue(now, prefs.getInt(ratingKey(userId)), ratingInterval)) return false;

      final t = AppText.of(context);
      // Start the route before recording the impression. A skipped eligibility
      // check or a disposed page must not consume the cooldown.
      final dialog = showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.star_outline_rounded),
          title: Text(t.get('engagement_rate_title', fallback: 'Rate Desk Workout')),
          content: Text(t.get('engagement_rate_body', fallback: 'Share your experience on Google Play.')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(t.get('engagement_later', fallback: 'Not now')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(t.get('engagement_rate_action', fallback: 'Rate app')),
            ),
          ],
        ),
      );
      await prefs.setInt(ratingKey(userId), now);
      await prefs.setBool(pendingKey(userId), false);
      final open = await dialog;
      if (open == true) {
        final opened = await launchUrl(
          Uri.parse('https://play.google.com/store/apps/details?id=com.weglabs.posturereset'),
          mode: LaunchMode.externalApplication,
        );
        if (opened) await prefs.setBool('play_store_rating_opened_v1', true);
      }
      return true;
    } catch (error) {
      debugPrint('Rating prompt failed: $error');
      return false;
    } finally {
      _ratingShowing = false;
    }
  }
}
