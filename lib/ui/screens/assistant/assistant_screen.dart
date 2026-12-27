import 'package:flutter/material.dart';

import '../../app_shell.dart';
import '../../help/ivo_chat.dart';

/// Ivo em tela cheia, pelo menu. É a mesma conversa do botão "Como fazer?".
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key});
  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final _chat = GlobalKey<IvoChatState>();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: ShellMenuButton.maybe(context),
      title: const Text('Ivo, seu assistente'),
      actions: [
        IconButton(
          tooltip: 'Nova conversa',
          icon: const Icon(Icons.refresh),
          onPressed: () => _chat.currentState?.clear(),
        ),
      ],
    ),
    body: IvoChat(key: _chat, onNavigate: (id) => AppShell.goTo(context, id)),
  );
}
