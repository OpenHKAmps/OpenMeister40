import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:openmeister40/midi/driver.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/midi/wmi_io.dart' as wmi;

import '../research_root.dart';
import 'faceplate.dart';
import 'probe.dart';
import 'slots.dart';
import 'workstation.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    if (arguments.length == 1 && arguments.single == '--preview') {
      final folder = newProbeCapture('preview-');
      stdout.writeln('Synthetic faceplate preview in ${folder.path}');
      final catalog = Catalog(root: folder);
      await catalog.open();
      final studio = Workstation(catalog, MidiTransport(), root: folder);
      await studio.switchConnection(true);
      await studio.amp.requestConfig();
      await PassiveFaceplate(folder).attach(studio);
    } else if (arguments.length == 1 && arguments.single == '--list') {
      final ports = await PluginDriver().discover();
      stdout.writeln(
        jsonEncode([
          for (final port in ports)
            {
              'name': port.name,
              'id': port.id,
              'input': port.canReceive,
              'output': port.canSend,
            },
        ]),
      );
    } else if (arguments.isNotEmpty && arguments.first == '--check-slots') {
      final route = Target.parse(arguments.sublist(1));
      final folder = newProbeCapture('slots-');
      stdout.writeln('Private record check in ${folder.path}');
      await inspectSlots(folder, PluginDriver(), route);
      stdout.writeln(
        'All records matched. Bank, panel and configuration unchanged.',
      );
    } else if (arguments.length >= 2 &&
        const {'--workstation', '--faceplate'}.contains(arguments.first)) {
      final seconds = int.parse(arguments[1]);
      final target = Target.parse(arguments.sublist(2));
      final folder = newProbeCapture('workstation-');
      stdout.writeln('Private workstation session in ${folder.path}');
      await runWorkstation(
        folder,
        PluginDriver(),
        target,
        Duration(seconds: seconds),
        view: arguments.first == '--faceplate'
            ? PassiveFaceplate(folder)
            : null,
      );
      stdout.writeln('Workstation checks passed.');
    } else {
      final target = Target.parse(arguments);
      final probe = Probe(newProbeCapture('run-'), target.options);
      stdout.writeln('Private capture in ${probe.directory.path}');
      Object? failure;
      try {
        if (target.options['--wmi-host'] case final host?) {
          final link = await wmi.open(host, target.port);
          try {
            await probe.run(link.messages, link.write);
          } finally {
            link.close();
          }
        } else {
          await probe.runNative(PluginDriver(), target);
        }
      } catch (error) {
        failure = error;
        rethrow;
      } finally {
        probe.finish(error: failure);
        stdout.writeln(jsonEncode(probe.summary));
      }
      if (!probe.complete) exitCode = 2;
    }
  } catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
  await stdout.flush();
  await stderr.flush();
  exit(exitCode);
}
