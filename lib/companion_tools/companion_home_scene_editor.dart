import 'package:flutter/material.dart';

import 'companion_tools_models.dart';

/// A deliberately inert scene editor. It has no transport or device API.
class CompanionHomeSceneEditor extends StatefulWidget {
  const CompanionHomeSceneEditor({super.key, this.actionLabel});
  final String? actionLabel;
  @override
  State<CompanionHomeSceneEditor> createState() =>
      _CompanionHomeSceneEditorState();
}

class _CompanionHomeSceneEditorState extends State<CompanionHomeSceneEditor> {
  CompanionHomeScene _scene = const CompanionHomeScene();
  CompanionHomeScene? _preview;
  void _change({int? brightness, int? temperature, bool? curtains}) =>
      setState(() {
        _scene = CompanionHomeScene(
            brightness: brightness ?? _scene.brightness,
            temperatureC: temperature ?? _scene.temperatureC,
            curtainsOpen: curtains ?? _scene.curtainsOpen);
        _preview = null;
      });
  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text(
            'Try your intended changes in a virtual room before approving a real automation.'),
        if (widget.actionLabel != null)
          Text('Configured action: ${widget.actionLabel}'),
        Text('Lights: ${_scene.brightness}%'),
        Slider(
            value: _scene.brightness.toDouble(),
            max: 100,
            divisions: 20,
            onChanged: (v) => _change(brightness: v.round())),
        Text('Thermostat target: ${_scene.temperatureC} °C'),
        Slider(
            value: _scene.temperatureC.toDouble(),
            min: 16,
            max: 28,
            divisions: 12,
            onChanged: (v) => _change(temperature: v.round())),
        SwitchListTile(
            title: const Text('Curtains open'),
            value: _scene.curtainsOpen,
            onChanged: (v) => _change(curtains: v)),
        FilledButton(
            onPressed: () => setState(() => _preview = _scene),
            child: const Text('Preview scene')),
        if (_preview case final scene?) ...[
          const SizedBox(height: 12),
          Semantics(
              label: 'Virtual scene: ${scene.changes.join(', ')}',
              child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  color: Color.lerp(Colors.indigo.shade900,
                      Colors.amber.shade100, scene.brightness / 100),
                  child: Text('Virtual room\n${scene.changes.join('\n')}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: scene.brightness < 50
                              ? Colors.white
                              : Colors.black)))),
          const Text(
              'These are your proposed targets, not live device readings. Neura cannot inspect the automation behind a Home Assistant webhook. Check that its real targets match before using Run once.'),
          TextButton(
              onPressed: () => setState(() => _preview = null),
              child: const Text('Undo virtual preview')),
        ],
      ]);
}
