import 'package:flutter/widgets.dart';

/// Builder for the app: a tap outside a text field hides the keyboard.
///
/// It acts when the finger goes up, so the layout does not move under a button
/// that is being pressed.
Widget hideKeyboardOnTapOutside(BuildContext context, Widget? child) => Actions(
  actions: {
    EditableTextTapUpOutsideIntent:
        CallbackAction<EditableTextTapUpOutsideIntent>(
          onInvoke: (intent) {
            intent.focusNode.unfocus();
            return null;
          },
        ),
  },
  child: child!,
);
