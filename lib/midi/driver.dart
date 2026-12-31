import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_midi_command/flutter_midi_command.dart' as midi;

import 'access_stub.dart' if (dart.library.js_interop) 'access_web.dart';

/// Browser discovery failures the editor can explain without exposing raw
/// exceptions. An empty device list is a successful discovery, not a failure.
enum MidiAccessIssue implements Exception {
  unsupported('Web MIDI unavailable'),
  denied('MIDI access blocked'),
  unavailable('Couldn’t start MIDI');

  const MidiAccessIssue(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Directions are from OpenMeister's perspective. IDs are opaque and scoped to
/// the current host. A bidirectional interface can supply both selectors.
final class MidiPort {
  const MidiPort(
    this.id,
    this.name, {
    required this.canReceive,
    required this.canSend,
    this.connected = false,
    this.wired = false,
    this.wireless = false,
  });

  final String id;
  final String name;
  final bool canReceive;
  final bool canSend;
  final bool connected;

  /// A serial endpoint with exactly one input and one output. Drivers may
  /// group ports by name or report virtual links as serial. This is a route
  /// candidate, never proof of the cable or the connected amplifier.
  final bool wired;

  /// Recognized BLE or network MIDI. Both flags are false for unknown types.
  final bool wireless;
}

typedef MidiInput = ({String id, List<int> bytes});

/// Platform boundary. The transport filters inbound sources and validates
/// outgoing messages before handing them to the driver.
abstract interface class MidiDriver {
  Stream<void> get changes;
  Stream<MidiInput> get input;
  Future<List<MidiPort>> discover();
  Future<void> open(String id);
  void close(String id);
  Future<void> write(String id, List<int> message);
}

final class PluginDriver implements MidiDriver {
  /// Reading this flag never initializes the plugin or prompts the user.
  bool get supported => hasMidiApi;

  late final _plugin = midi.MidiCommand();
  final _discovered = <String, midi.MidiDevice>{};
  final _opened = <String, midi.MidiDevice>{};

  @override
  Stream<void> get changes =>
      _plugin.onMidiSetupChanged ?? const Stream.empty();

  @override
  Stream<MidiInput> get input =>
      _plugin.onMidiPacketReceived?.map(
        (packet) => (id: packet.device.id, bytes: packet.data as List<int>),
      ) ??
      const Stream.empty();

  Future<List<midi.MidiDevice>> _devices() async {
    if (!kIsWeb) return await _plugin.devices ?? [];
    if (!supported) throw MidiAccessIssue.unsupported;
    try {
      return await _plugin.devices ?? [];
    } on UnsupportedError {
      throw MidiAccessIssue.unsupported;
    } catch (error) {
      throw isMidiPermissionDenied(error)
          ? MidiAccessIssue.denied
          : MidiAccessIssue.unavailable;
    }
  }

  @override
  Future<List<MidiPort>> discover() async {
    final devices = await _devices();
    _discovered.clear();
    // In plugin 1.4, Darwin and Android name ports from the device's
    // perspective. WinMM, ALSA and Web MIDI use the host's perspective.
    final deviceSide =
        !kIsWeb &&
        const {
          TargetPlatform.macOS,
          TargetPlatform.iOS,
          TargetPlatform.android,
        }.contains(defaultTargetPlatform);
    final ports = <MidiPort>[];
    for (final device in devices) {
      if (device.id.isEmpty || _discovered.containsKey(device.id)) {
        throw StateError('MIDI driver returned an ambiguous device ID.');
      }
      _discovered[device.id] = device;
      ports.add(
        MidiPort(
          device.id,
          device.name,
          canReceive:
              (deviceSide ? device.outputPorts : device.inputPorts).isNotEmpty,
          canSend:
              (deviceSide ? device.inputPorts : device.outputPorts).isNotEmpty,
          connected: device.connected,
          // The plugin opens all ports of a device. Never qualify a group
          // that could broadcast a control to multiple outputs.
          wired:
              device.type == midi.MidiDeviceType.serial &&
              device.inputPorts.length == 1 &&
              device.outputPorts.length == 1,
          wireless:
              device.type == midi.MidiDeviceType.ble ||
              device.type == midi.MidiDeviceType.network,
        ),
      );
    }
    return ports;
  }

  @override
  Future<void> open(String id) async {
    final device = _discovered[id]!;
    _opened[id] = device;
    await _plugin.connectToDevice(
      device,
      awaitConnectionTimeout: const Duration(seconds: 8),
    );
  }

  @override
  void close(String id) {
    final device = _opened.remove(id);
    if (device != null) _plugin.disconnectDevice(device);
  }

  @override
  Future<void> write(String id, List<int> message) => _plugin
      .sendDataAwaitingDelivery(Uint8List.fromList(message), deviceId: id);
}
