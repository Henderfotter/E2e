import 'package:flutter/material.dart';
import 'features/chat/presentation/chat_list_screen.dart';
import 'theme/gost_theme.dart';
class GostApp extends StatelessWidget {
  const GostApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Gost',
    debugShowCheckedModeBanner: false,
    theme: GostTheme.dark,
    home: const ChatListScreen(),
  );
}
