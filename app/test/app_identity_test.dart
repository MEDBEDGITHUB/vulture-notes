import 'package:butterfly/main.dart';
import 'package:flutter_test/flutter_test.dart';

const _nightlyFlavors = {'nightly', 'development', 'dev'};

void main() {
  test('application name follows the selected build variant', () {
    const expectedFlavor = String.fromEnvironment('expected_flavor');
    const hasExpectedFlavor = bool.hasEnvironment('expected_flavor');
    if (hasExpectedFlavor) {
      expect(flavor, expectedFlavor);
    }

    final expectedNightly = _nightlyFlavors.contains(flavor);
    expect(isNightly, expectedNightly);

    final expectedName = expectedNightly
        ? 'Vulture Notes Nightly'
        : 'Vulture Notes';
    expect(shortApplicationName, expectedName);
    expect(applicationName, expectedName);
    expect(applicationName, shortApplicationName);
    expect(applicationName, isNot(contains('Linwood')));
    expect(applicationName, isNot(contains('Butterfly')));
    expect(
      logoAsset,
      expectedNightly ? 'images/nightly.png' : 'images/logo.png',
    );
  });
}
