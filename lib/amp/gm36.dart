/// GrandMeister 36 manual 1.4, sections 3–5 and 8.2.
///
/// Only controller numbers and value conversions belong here. Model identity,
/// wire framing, preset packing and authorization belong to higher layers.
/// The Deluxe 40 measurements do not verify these mappings.
library;

import 'conversion.dart';
import 'parameters.dart';

/// Pin the GM36 chart independently so later GM40-only additions cannot
/// become eligible for use on this model. Shared definitions are immutable.
const _chart = [
  1,
  4,
  7,
  9,
  12,
  20,
  21,
  22,
  23,
  24,
  25,
  26,
  27,
  28,
  29,
  30,
  31,
  52,
  53,
  54,
  55,
  56,
  57,
  63,
  64,
];

final List<AmpParameter> gm36Parameters = List.unmodifiable([
  for (final cc in _chart) cc == 30 ? AmpParameter.powerSoak36 : byCc[cc]!,
]);

final Map<int, AmpParameter> gm36ByCc = Map.unmodifiable({
  for (final parameter in gm36Parameters) parameter.cc: parameter,
});

/// A synthetic starting tone. Never use these as device or factory defaults.
final Map<int, int> gm36DefaultValues = Map.unmodifiable({
  for (final parameter in gm36Parameters) parameter.cc: parameter.initial,
});

/// Convert a single parameter report or a whole decoded GM36 preset. A
/// packed modulation byte produces two controls, type (12) and speed (26).
Map<int, int> gm36SysexToCc(Map<int, int> raw) =>
    sysexToCc(raw, controls: gm36ByCc);

/// Merge seven-bit edits into a decoded preset while retaining its low bits.
/// Store the original GM36 record separately to preserve reserved bytes.
Map<int, int> gm36CcToSysex(
  Map<int, int> values, {
  Map<int, int> original = const {},
}) => ccToSysex(values, original: original, controls: gm36ByCc);

/// Same endpoints as GM40. The intermediate linear scale is an estimate.
int gm36DelayMsForRaw(int raw) => delayMsForRaw(raw);

/// Clamp to the supported range and select the nearest seven-bit step.
int gm36DelayRawForMs(int ms) => delayRawForMs(ms);
