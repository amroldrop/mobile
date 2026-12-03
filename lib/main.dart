import 'package:flutter/material.dart';

import 'screens/home_screen.dart';
import 'services/droplink_app_controller.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DropLinkApp());
}

class DropLinkApp extends StatefulWidget {
  const DropLinkApp({super.key, this.controller});

  final DropLinkAppController? controller;

  @override
  State<DropLinkApp> createState() => _DropLinkAppState();
}

class _DropLinkAppState extends State<DropLinkApp> {
  late final DropLinkAppController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? DropLinkAppController();
    if (_ownsController) {
      _controller.initialize();
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'AmrolDrop',
          debugShowCheckedModeBanner: false,
          theme: DropLinkTheme.light(),
          darkTheme: DropLinkTheme.dark(),
          themeMode: _controller.settings.themeMode,
          home: HomeScreen(controller: _controller),
        );
      },
    );
  }
}
