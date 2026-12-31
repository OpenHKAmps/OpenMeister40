/// A control shared by the GrandMeister editor and its model profiles.
///
/// All values here are seven-bit MIDI data. The numbers displayed on the
/// physical amp, packed SysEx values and file formats have different units.
/// See docs/parameters.md for the confidence level of each transformation.
final class AmpParameter {
  const AmpParameter._(
    this.cc,
    this.id,
    this.label, {
    this.choices = const [],
    this.isTransient = false,
    this.initial = 0,
    this._sectors = const [],
  });

  /// Power Soak uses five MIDI sectors on both GrandMeister models.
  /// The two highest wattages differ. The precise GM36 boundaries are inferred.
  const AmpParameter._powerSoak(List<String> levels)
    : this._(
        30,
        'powerSoak',
        'Power Soak',
        choices: levels,
        sectors: const [0, 26, 52, 78, 102],
      );

  static const powerSoak36 = AmpParameter._powerSoak([
    'Silent',
    '1 W',
    '5 W',
    '18 W',
    '36 W',
  ]);

  /// Decimal MIDI controller from the corresponding model's MIDI chart.
  final int cc;
  final String id;
  final String label;

  /// An empty list means this parameter is continuous.
  final List<String> choices;

  /// Not stored independently in a GrandMeister SysEx preset. Still usable live.
  final bool isTransient;

  /// A starting value for the offline editor, unrelated to factory settings.
  final int initial;
  final List<int> _sectors;

  bool get isSwitch => choices.length == 2;

  /// Converts a received value to a choice index or a continuous value.
  int indexFor(int raw) {
    RangeError.checkValueInInterval(raw, 0, 127, 'raw');
    if (choices.isEmpty) return raw;
    if (_sectors.isNotEmpty) {
      return _sectors.lastIndexWhere((low) => raw >= low);
    }
    return (raw * choices.length) ~/ 128;
  }

  /// Selects a representative value within a sector. For modulation type
  /// this selects the first rate. Use [modulationControl] to retain speed.
  int rawFor(int index) {
    if (choices.isEmpty) {
      return RangeError.checkValueInInterval(index, 0, 127, 'index');
    }
    RangeError.checkValidIndex(index, choices, 'index');
    return switch (cc) {
      12 => index * 32,
      30 => index * 31,
      31 => index * 42,
      _ => index * 127,
    };
  }

  String display(int raw) {
    final index = indexFor(raw);
    if (choices.isNotEmpty) return choices[index];
    if (cc == 4) return '${delayMsForRaw(raw)} ms';
    return raw.toString();
  }
}

const _switch = ['Off', 'On'];

/// Parameters in manual order. Physical Master and gate threshold have no CC.
const List<AmpParameter> parameters = [
  AmpParameter._(1, 'modIntensity', 'Mod intensity'),
  AmpParameter._(4, 'delayTime', 'Delay time', initial: 44),
  AmpParameter._(
    7,
    'softVolume',
    'Volume pedal',
    isTransient: true,
    initial: 127,
  ),
  AmpParameter._(9, 'mute', 'Mute', choices: _switch, isTransient: true),
  AmpParameter._(
    12,
    'modType',
    'Modulation type',
    choices: ['Chorus', 'Flanger', 'Phaser', 'Tremolo'],
  ),
  AmpParameter._(20, 'softGain', 'Gain pedal', isTransient: true, initial: 127),
  AmpParameter._(21, 'bass', 'Bass', initial: 64),
  AmpParameter._(22, 'mid', 'Mid', initial: 64),
  AmpParameter._(23, 'treble', 'Treble', initial: 64),
  AmpParameter._(24, 'resonance', 'Resonance', initial: 64),
  AmpParameter._(25, 'presence', 'Presence', initial: 64),
  AmpParameter._(26, 'modRate', 'Mod speed', initial: 32),
  AmpParameter._(27, 'feedback', 'Feedback', initial: 32),
  AmpParameter._(28, 'delayLevel', 'Delay level'),
  AmpParameter._(29, 'reverbLevel', 'Reverb level', initial: 18),
  AmpParameter._powerSoak(['Silent', '1 W', '5 W', '20 W', '40 W']),
  AmpParameter._(
    31,
    'channel',
    'Channel',
    choices: ['Clean', 'Crunch', 'Lead', 'Ultra'],
  ),
  AmpParameter._(
    52,
    'modOn',
    'Modulation',
    choices: _switch,
    isTransient: true,
  ),
  AmpParameter._(53, 'delayOn', 'Delay', choices: _switch, isTransient: true),
  AmpParameter._(
    54,
    'reverbOn',
    'Reverb',
    choices: _switch,
    isTransient: true,
    initial: 127,
  ),
  AmpParameter._(55, 'fxLoop', 'FX loop', choices: _switch),
  AmpParameter._(56, 'gain', 'Gain', initial: 36),
  AmpParameter._(57, 'volume', 'Volume', initial: 48),
  AmpParameter._(63, 'noiseGate', 'Noise gate', choices: _switch),
  AmpParameter._(64, 'boost', 'Boost', choices: _switch),
];

final Map<int, AmpParameter> byCc = Map.unmodifiable({
  for (final parameter in parameters) parameter.cc: parameter,
});

final Map<int, int> defaultValues = Map.unmodifiable({
  for (final parameter in parameters) parameter.cc: parameter.initial,
});

/// Linear CC scale based on the manual's 128 steps and two endpoints.
/// Milliseconds are estimates, not measurements of the attached amplifier.
int delayMsForRaw(int raw) {
  RangeError.checkValueInInterval(raw, 0, 127, 'raw');
  return 51 + (1309 * raw / 127).round();
}

/// Saturates out-of-range intervals. Callers should reject stale taps first.
int delayRawForMs(int ms) => ((ms.clamp(51, 1360) - 51) * 127 / 1309).round();

/// CC12 spans four quarters. Only five bits of speed fit in a quarter.
/// CC26 provides finer adjustment within the current type.
int modulationControl(int typeIndex, int speed) {
  RangeError.checkValueInInterval(speed, 0, 127, 'speed');
  return byCc[12]!.rawFor(typeIndex) | (speed >> 2);
}

/// The GM40 may report a different seven-bit value in the same CC30
/// sector (93 sent, 95 reported on firmware 1.16). A compatible report
/// is not a substitute for reading the current panel.
bool matchesPowerSoakReport(int requested, int reported) {
  if (reported < 0 || reported > 127) return false;
  final soak = byCc[30]!;
  return soak.indexFor(requested) == soak.indexFor(reported);
}
