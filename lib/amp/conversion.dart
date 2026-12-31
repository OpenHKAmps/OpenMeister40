import 'parameters.dart';

/// Effect level CC to independent on/off CC. Delay time, feedback,
/// modulation rate and modulation type do not operate the bypass switches.
const effectLevelSwitch = {1: 52, 28: 53, 29: 54};

/// Projects decoded preset fields or individual SysEx reports into the
/// editor's seven-bit domain. Unknown fields have no editor representation.
/// Keep the source payload alongside the projection for lossless storage.
Map<int, int> sysexToCc(
  Map<int, int> values, {
  Map<int, AmpParameter>? controls,
}) {
  final definitions = controls ?? byCc;
  final result = <int, int>{};
  for (final entry in values.entries) {
    final id = entry.key;
    final parameter = definitions[id];
    if (parameter == null) continue;
    final value = entry.value;
    final max = parameter.choices.isNotEmpty && id != 12 ? 127 : 255;
    if (value < 0 || value > max) {
      throw FormatException('Invalid SysEx value $value for parameter $id');
    }
    if (id == 12) {
      // Use a canonical sector start for the type and a separate rate.
      result[12] = parameter.rawFor(value >> 6);
      result[26] = modulationRateControl(value & 63);
    } else if (parameter.isSwitch) {
      result[id] = value == 0 ? 0 : 127;
    } else if (parameter.choices.isNotEmpty) {
      result[id] = parameter.rawFor(parameter.indexFor(value));
    } else {
      result[id] = value >> 1;
    }
  }
  return result;
}

/// Produces GrandMeister preset fields, excluding performance controls. A live CC is
/// not a preset write. In particular, effect bypass switches have no slot.
///
/// Pass [original] when editing an existing preset. This retains low bits
/// that the seven-bit editor cannot represent and keeps untouched fields.
/// An explicit speed takes precedence over the coarse rate embedded in CC12.
Map<int, int> ccToSysex(
  Map<int, int> values, {
  Map<int, int> original = const {},
  Map<int, AmpParameter>? controls,
}) {
  final definitions = controls ?? byCc;
  final result = {...original};
  final previous = sysexToCc(original, controls: definitions);
  for (final entry in values.entries) {
    final id = entry.key;
    final parameter = definitions[id];
    if (parameter == null || parameter.isTransient) continue;
    final value = RangeError.checkValueInInterval(entry.value, 0, 127, 'value');
    if (id == 12 || id == 26 || previous[id] == value) continue;
    if (parameter.choices.isNotEmpty) {
      result[id] = parameter.rawFor(parameter.indexFor(value));
    } else {
      // Nearest full-scale value. A physical CC report can differ by one
      // step depending on the controller's least significant bit.
      result[id] = (value * 255 / 127).round();
    }
  }
  if (values.containsKey(12) || values.containsKey(26)) {
    final type = values[12] ?? previous[12];
    if (type == null) {
      throw ArgumentError(
        'Modulation speed needs a type or an original preset',
      );
    }
    final speed = values[26] ?? previous[26] ?? ((type & 31) << 2);
    result[12] = (definitions[12]!.indexFor(type) << 6) | (speed >> 1);
  }
  return result;
}

/// Apply one wire message to the GM40's shared modulation byte. On firmware
/// 1.16, CC12 leaves the low bit intact and CC26 keeps the two type bits.
/// Unlike [ccToSysex], this consumes a received controller, not a draft.
int modulationFromControl(int cc, int value, int previous) {
  RangeError.checkValueInInterval(value, 0, 127, 'value');
  RangeError.checkValueInInterval(previous, 0, 255, 'previous');
  return switch (cc) {
    12 => (value << 1) | (previous & 1),
    26 => (previous & 0xc0) | (value >> 1),
    _ => throw ArgumentError.value(cc, 'cc', 'Expected CC12 or CC26'),
  };
}

/// Decode the FSM-432's reported CC4/CC36 high/low pair into an eight-bit
/// delay value. The low controller's top bit supplies the extra step.
int delayFromControllers(int high, int low) {
  RangeError.checkValueInInterval(high, 0, 127, 'high');
  RangeError.checkValueInInterval(low, 0, 127, 'low');
  return high * 2 + (low >> 6);
}

/// Identify the faceplate controls that differ from a comparison source.
/// Keep transient switch changes from the controller domain, plus exact
/// eight-bit knob changes that disappear in a seven-bit projection.
/// The shared modulation byte addresses separate type and speed controls.
Set<int> changedControls({
  required Map<int, int> current,
  required Map<int, int> currentRaw,
  required Map<int, int>? stored,
  required Map<int, int>? storedRaw,
}) {
  if (stored == null || storedRaw == null) return const {};
  final changed = <int>{};
  for (final entry in stored.entries) {
    final value = current[entry.key];
    // Adjacent CC26 values can represent the same stored rate.
    if (entry.key == 26 && value != null && value >> 1 == entry.value >> 1) {
      continue;
    }
    if (value != entry.value) changed.add(entry.key);
  }
  for (final entry in storedRaw.entries) {
    final id = entry.key;
    final raw = currentRaw[id];
    if (raw == null || raw == entry.value) continue;
    if (id == 12) {
      if (raw >> 6 != entry.value >> 6) changed.add(12);
      if ((raw & 63) != (entry.value & 63)) changed.add(26);
    } else {
      changed.add(id);
    }
  }
  return changed;
}
