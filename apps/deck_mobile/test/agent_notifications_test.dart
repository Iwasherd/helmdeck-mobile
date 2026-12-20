import 'package:deck_mobile/src/agent_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('notifies when a background agent finishes', () {
    expect(
      shouldShowAgentFinishedNotification(
        wasBusy: true,
        isBusy: false,
        appIsActive: false,
        activeConversationIsVisible: true,
      ),
      true,
    );
  });

  test('does not notify while viewing the completed conversation', () {
    expect(
      shouldShowAgentFinishedNotification(
        wasBusy: true,
        isBusy: false,
        appIsActive: true,
        activeConversationIsVisible: true,
      ),
      false,
    );
  });

  test('notifies for another project while the app is active', () {
    expect(
      shouldShowAgentFinishedNotification(
        wasBusy: true,
        isBusy: false,
        appIsActive: true,
        activeConversationIsVisible: false,
      ),
      true,
    );
  });

  test('does not notify without a busy to idle transition', () {
    expect(
      shouldShowAgentFinishedNotification(
        wasBusy: false,
        isBusy: false,
        appIsActive: false,
        activeConversationIsVisible: false,
      ),
      false,
    );
  });
}
