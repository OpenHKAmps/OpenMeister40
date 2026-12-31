import 'package:material_ui/material_ui.dart';

import '../amp/parameters.dart';
import 'amp_help.dart';

/// Model-specific presentation and knob conversions for the shared layout.
/// The base profile is the Deluxe 40. Other editors provide their own profile
/// instead of changing behavior globally or inspecting a connected device.
class AmpFaceplate {
  const AmpFaceplate();

  Map<int, AmpParameter> get controls => byCc;
  int delayValue(int ms) => delayRawForMs(ms);
  int delayTime(int raw) => delayMsForRaw(raw);
  int selectModulation(int type, int speed) => modulationControl(type, speed);

  Color get ink => const Color(0xff3778bf);
  Color get rule => const Color(0xff146caf);
  Gradient? get background => null;
  bool get bottomRules => true;
  bool get showJackAtRest => true;
  bool get supportsGlobalSoak => true;
  bool get showChangeMarker => false;
  bool get grainyDisplay => false;
  AmpHelpCopy? get help => null;
}
