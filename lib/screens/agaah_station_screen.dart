import 'package:flutter/material.dart';

/// Primary workspace after induction. Sharp edges per design system.
class AgaahStationScreen extends StatelessWidget {
  const AgaahStationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Agaah Station'),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: const Border(
          bottom: BorderSide(color: Colors.black, width: 1),
        ),
      ),
      body: const Center(
        child: Text('Agaah Station'),
      ),
    );
  }
}
