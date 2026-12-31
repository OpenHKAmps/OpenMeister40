/// Offline expectations only. No production imports, captures or driver code.
library;

// Manual 1.3 §8.3, keyed by decimal controller. The names identify editor
// bindings, so swapping two similarly named controls must fail the matrix.
const chart = {
  1: 'modIntensity',
  4: 'delayTime',
  7: 'softVolume',
  9: 'mute',
  12: 'modType',
  20: 'softGain',
  21: 'bass',
  22: 'mid',
  23: 'treble',
  24: 'resonance',
  25: 'presence',
  26: 'modRate',
  27: 'feedback',
  28: 'delayLevel',
  29: 'reverbLevel',
  30: 'powerSoak',
  31: 'channel',
  52: 'modOn',
  53: 'delayOn',
  54: 'reverbOn',
  55: 'fxLoop',
  56: 'gain',
  57: 'volume',
  63: 'noiseGate',
  64: 'boost',
};

// Editor conventions from docs/parameters.md. Bypass and pedals are absent
// from the inferred preset layout. CC26 shares the low bits of field 12.
const transient = {7, 9, 20, 52, 53, 54};
const switches = {9, 52, 53, 54, 55, 63, 64};
const labels = {
  12: ['Chorus', 'Flanger', 'Phaser', 'Tremolo'],
  30: ['Silent', '1 W', '5 W', '20 W', '40 W'],
  31: ['Clean', 'Crunch', 'Lead', 'Ultra'],
};
const representatives = {
  12: [0, 32, 64, 96],
  30: [0, 31, 62, 93, 124],
  31: [0, 42, 84, 126],
};

int choice(int cc, int value) {
  if (switches.contains(cc)) return value < 64 ? 0 : 1;
  if (cc == 30) return [25, 51, 77, 101, 127].indexWhere((n) => n >= value);
  if (cc == 12 || cc == 31) return value ~/ 32;
  return value;
}

// docs/protocol.md, offsets from the first byte of the 32-byte record.
const pairOffset = {
  56: 0,
  21: 2,
  22: 4,
  57: 6,
  23: 8,
  24: 10,
  25: 12,
  29: 14,
  28: 16,
  4: 18,
  27: 20,
  1: 22,
  12: 24,
};

/// Distinct data per slot, including opaque bits and noncanonical low bits.
List<int> record(int slot) => [
  for (var index = 0; index < 13; index++) ...[
    (index + slot) % 2,
    (slot + 7 * index) % 128,
  ],
  slot,
  127 - slot,
  58,
  9,
  0x54 | (slot % 2),
  slot % 80,
];

/// Fixture builder with precomputed XOR residues for the nine-byte headers.
/// Derive neither command layout nor checksum from the codec under test.
List<int> frame(int command, List<int> payload, {bool amp = false}) {
  final residue = (amp ? 0x0e : 0x0d) ^ command;
  return [
    0xf0,
    0,
    0x20,
    0x44,
    0,
    0x10,
    0,
    amp ? 10 : 9,
    0,
    command,
    ...payload,
    payload.fold<int>(residue, (a, b) => a ^ b),
    0xf7,
  ];
}
