import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

abstract interface class AgentNotificationSink {
  Future<void> initialize();

  Future<void> showAgentFinished({
    required String computerId,
    required String computerName,
    required String projectId,
    required String projectName,
  });
}

class NoopAgentNotifications implements AgentNotificationSink {
  const NoopAgentNotifications();

  @override
  Future<void> initialize() async {}

  @override
  Future<void> showAgentFinished({
    required String computerId,
    required String computerName,
    required String projectId,
    required String projectName,
  }) async {}
}

class LocalAgentNotifications implements AgentNotificationSink {
  LocalAgentNotifications({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  @override
  Future<void> initialize() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          iOS: DarwinInitializationSettings(
            requestAlertPermission: true,
            requestBadgePermission: false,
            requestSoundPermission: true,
            defaultPresentAlert: true,
            defaultPresentBanner: true,
            defaultPresentList: true,
            defaultPresentSound: true,
          ),
        ),
      );
      _initialized = true;
    } catch (error) {
      debugPrint('Could not initialize agent notifications: $error');
    }
  }

  @override
  Future<void> showAgentFinished({
    required String computerId,
    required String computerName,
    required String projectId,
    required String projectName,
  }) async {
    if (!_initialized) return;
    try {
      await _plugin.show(
        id: Object.hash(computerId, projectId) & 0x7fffffff,
        title: 'Agent finished',
        body: '$projectName · $computerName',
        notificationDetails: const NotificationDetails(
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBanner: true,
            presentList: true,
            presentSound: true,
            threadIdentifier: 'deck-agent-finished',
          ),
        ),
        payload: jsonEncode({'computerId': computerId, 'projectId': projectId}),
      );
    } catch (error) {
      debugPrint('Could not show agent notification: $error');
    }
  }
}

bool shouldShowAgentFinishedNotification({
  required bool wasBusy,
  required bool isBusy,
  required bool appIsActive,
  required bool activeConversationIsVisible,
}) {
  return wasBusy && !isBusy && (!appIsActive || !activeConversationIsVisible);
}
