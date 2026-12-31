import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSwitch;
import 'package:material_ui/material_ui.dart';

import '../app_version.dart';
import '../session/workstation.dart';
import 'setting_help.dart';

/// Six 44-point rows, a group heading and an arrow at the faceplate's settings
/// button. Anchor to the fitted editor rather than the physical display.
class SettingsPopover extends StatefulWidget {
  const SettingsPopover({super.key, required this.studio});
  final Workstation studio;

  @override
  State<SettingsPopover> createState() => _SettingsPopoverState();
}

class _SettingsPopoverState extends State<SettingsPopover> {
  @override
  Widget build(BuildContext context) {
    final studio = widget.studio;
    final amp = studio.amp;
    final physical = amp.connected && !amp.simulated;
    void more() => Navigator.pop(context, 'more');
    Widget row(Widget label, Widget control, VoidCallback onTap) {
      return InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(child: label),
                control,
              ],
            ),
          ),
        ),
      );
    }

    Widget toggle(
      SettingHelp help,
      bool active,
      ValueChanged<bool> set, {
      bool remote = false,
    }) {
      void change(bool value) {
        if (remote) {
          more();
          return;
        }
        setState(() => set(value));
      }

      return row(
        help.label,
        CupertinoSwitch(value: active, onChanged: change),
        () => change(!active),
      );
    }

    final rows = [
      toggle(SettingHelp.appOmni, amp.omni, (v) => amp.omni = v),
      Tooltip(
        message: 'MIDI channel, connection and device options',
        child: row(
          const SettingLabel('Midi channel', SettingHelp.appChannel),
          Text('${amp.channel}'),
          more,
        ),
      ),
      SizedBox(
        height: 26,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Text(
              physical ? 'AMPLIFIER' : 'APP ONLY',
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xff456481),
                fontWeight: FontWeight.w600,
                letterSpacing: 1,
              ),
            ),
          ),
        ),
      ),
      toggle(
        physical ? SettingHelp.eq : SettingHelp.appEq,
        physical ? amp.config?.globalEq ?? false : studio.globalEq,
        (v) => studio.globalEq = v,
        remote: physical,
      ),
      toggle(
        physical ? SettingHelp.soak : SettingHelp.appSoak,
        physical ? amp.config?.globalSoak ?? false : studio.globalSoak,
        (v) => studio.globalSoak = v,
        remote: physical,
      ),
      InkWell(
        onTap: () => setState(() {
          amp.disableLive();
          amp.channel = 1;
          amp.omni = false;
          studio.globalEq = false;
          studio.globalSoak = false;
        }),
        child: SizedBox(
          height: 44,
          child: Center(
            child: Text(
              physical ? 'Reset APP defaults' : 'Default',
              style: const TextStyle(color: Color(0xffff3030), fontSize: 15),
            ),
          ),
        ),
      ),
      row(
        const Text('Version'),
        const Text(appVersion, style: TextStyle(color: Color(0xff87878c))),
        () => showLicensePage(
          context: context,
          applicationName: 'OpenMeister',
          applicationVersion: appVersion,
        ),
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final scale = math.min(box.maxWidth / 1024, box.maxHeight / 748);
        final x = (box.maxWidth - 1024 * scale) / 2 + 70 * scale;
        final y = (box.maxHeight - 748 * scale) / 2 + 651 * scale;
        const height = 6 * 44.0 + 26;
        final top = (y - 202).clamp(0.0, math.max(0.0, box.maxHeight - height));
        return Stack(
          children: [
            Positioned(
              left: x,
              top: top.toDouble(),
              width: 390,
              height: height,
              child: ClipPath(
                clipper: _Bubble(y - top),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Material(
                    color: const Color(0xe8eaeaed),
                    textStyle: const TextStyle(
                      fontSize: 17,
                      color: Colors.black,
                      letterSpacing: -0.32,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 14),
                      child: Column(
                        children: [
                          for (final (i, child) in rows.indexed)
                            DecoratedBox(
                              decoration: BoxDecoration(
                                border: Border(
                                  top: i == 0
                                      ? BorderSide.none
                                      : const BorderSide(
                                          width: .5,
                                          color: Color(0x40909094),
                                        ),
                                ),
                              ),
                              child: child,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Bubble extends CustomClipper<Path> {
  const _Bubble(this.arrow);
  final double arrow;
  @override
  Path getClip(Size size) => Path.combine(
    PathOperation.union,
    Path()..addRRect(
      RRect.fromLTRBR(
        14,
        0,
        size.width,
        size.height,
        const Radius.circular(13),
      ),
    ),
    Path()
      ..moveTo(15, arrow - 12)
      ..lineTo(0, arrow)
      ..lineTo(15, arrow + 12)
      ..close(),
  );
  @override
  bool shouldReclip(_Bubble oldClipper) => arrow != oldClipper.arrow;
}
