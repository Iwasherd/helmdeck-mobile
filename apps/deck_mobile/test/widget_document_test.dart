import "package:deck_mobile/src/widget_document.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("builds a themed widget page that blocks network access", () {
    final page = buildWidgetDocument(
      "<div class=\"card\">Hi</div>",
      dark: true,
    );
    expect(page, contains("default-src \x27none\x27"));
    expect(page, contains("<div class=\"card\">Hi</div>"));
    expect(page, contains("class=\"dark\""));
    expect(buildWidgetDocument("x", dark: false), contains("class=\"light\""));
  });
}
