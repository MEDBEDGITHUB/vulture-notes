import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Default 1-finger pan and pen-only input behavior', () {
    test('InputMappingDefault.touch defaults to 1-finger hand pan', () {
      expect(
        InputMappingDefault.touch,
        const InputMapping(InputMapping.handToolValue),
      );
      expect(
        InputMappingDefault.touch.getCategory(),
        InputMappingCategory.handTool,
      );

      const config = InputConfiguration();
      expect(
        config.getPointerMapping(PointerDeviceKind.touch, 0),
        const InputMapping(InputMapping.handToolValue),
      );
    });

    test('stylus still defaults to active tool drawing/placement', () {
      expect(
        InputMappingDefault.pen,
        const InputMapping(InputMapping.activeToolValue),
      );

      const config = InputConfiguration();
      expect(
        config.getPointerMapping(PointerDeviceKind.stylus, 0),
        const InputMapping(InputMapping.activeToolValue),
      );
    });

    test('toggling session pen-only off enables finger drawing and toggling back on restores 1-finger pan', () async {
      final prefs = await SharedPreferences.getInstance();
      final settingsCubit = SettingsCubit(prefs);
      final inputCubit = EditorInputCubit(settingsCubit);
      addTearDown(() async {
        await inputCubit.close();
        await settingsCubit.close();
      });

      // Fresh default: touch pans, stylus draws.
      expect(
        settingsCubit.state.inputConfiguration.touch,
        const InputMapping(InputMapping.handToolValue),
      );

      // Stylus detected in auto mode -> pen-only active, touch still pans.
      inputCubit.detectPen(true);
      expect(inputCubit.effectivePenOnlyInput, isTrue);
      expect(
        settingsCubit.state.inputConfiguration.touch,
        const InputMapping(InputMapping.handToolValue),
      );

      // User toggles PenOnlyToggle OFF -> finger drawing enabled.
      inputCubit.setSessionPenOnlyInput(false);
      expect(inputCubit.effectivePenOnlyInput, isFalse);
      expect(
        settingsCubit.state.inputConfiguration.touch,
        const InputMapping(InputMapping.activeToolValue),
      );

      // User toggles PenOnlyToggle ON -> 1-finger pan restored.
      inputCubit.setSessionPenOnlyInput(true);
      expect(inputCubit.effectivePenOnlyInput, isTrue);
      expect(
        settingsCubit.state.inputConfiguration.touch,
        const InputMapping(InputMapping.handToolValue),
      );
    });

    test('explicit SettingsCubit.changePenOnlyInput toggles touch mapping without overriding custom mappings', () async {
      final prefs = await SharedPreferences.getInstance();
      final settingsCubit = SettingsCubit(prefs);
      addTearDown(settingsCubit.close);

      await settingsCubit.changePenOnlyInput(false);
      expect(settingsCubit.state.penOnlyInput, isFalse);
      expect(
        settingsCubit.state.inputConfiguration.touch,
        const InputMapping(InputMapping.activeToolValue),
      );

      await settingsCubit.changePenOnlyInput(true);
      expect(settingsCubit.state.penOnlyInput, isTrue);
      expect(
        settingsCubit.state.inputConfiguration.touch,
        const InputMapping(InputMapping.handToolValue),
      );

      // Custom toolbar-index mapping must be preserved.
      await settingsCubit.changeInputConfiguration(
        settingsCubit.state.inputConfiguration.copyWith(
          touch: const InputMapping(2),
        ),
      );
      await settingsCubit.changePenOnlyInput(false);
      expect(
        settingsCubit.state.inputConfiguration.touch,
        const InputMapping(2),
      );
    });
  });
}
