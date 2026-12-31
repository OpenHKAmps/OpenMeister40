/// Explicitly permitted CC numbers for opt-in, transient hardware editing.
/// Never infer permissions from a preset or the full amp chart. Excludes power
/// soak, mute, soft pedals, store, mode messages and unknown controllers.
const Set<int> liveControllers = {
  1, 4, 12, // modulation intensity, delay time, modulation type
  21, 22, 23, 24, 25, // EQ, resonance, presence
  26, 27, 28, 29, // modulation rate, feedback, delay and reverb levels
  31, // channel
  52, 53, 54, 55, // effects and loop
  56, 57, 63, 64, // gain, channel volume, noise gate and boost
};
