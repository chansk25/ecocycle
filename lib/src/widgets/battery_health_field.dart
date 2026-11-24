import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/appraisal_data.dart';

class BatteryHealthField extends StatelessWidget {
  const BatteryHealthField({
    super.key,
    required this.controller,
    required this.unavailable,
    required this.onUnavailableChanged,
    required this.onChanged,
    required this.conditionPicker,
  });

  final TextEditingController controller;
  final bool unavailable;
  final ValueChanged<bool> onUnavailableChanged;
  final ValueChanged<String?> onChanged;
  final Widget conditionPicker;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!unavailable)
        TextFormField(
          key: const Key('battery-health-percent'),
          controller: controller,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: 'Maximum capacity',
            suffixText: '%',
            helperText: 'Enter the maximum capacity shown in Battery Health.',
            helperMaxLines: 3,
          ),
          validator: (value) => batteryConditionForPercent(value ?? '') == null
              ? 'Enter a percentage from 0 to 100.'
              : null,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          onChanged: (value) => onChanged(batteryConditionForPercent(value)),
        ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('Battery health reading unavailable'),
        value: unavailable,
        onChanged: onUnavailableChanged,
      ),
      if (unavailable) conditionPicker,
    ],
  );
}
