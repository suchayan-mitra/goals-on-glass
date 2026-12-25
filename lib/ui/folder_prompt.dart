import 'package:flutter/material.dart';
import '../data/folder.dart';

class FolderPrompt extends StatefulWidget {
  const FolderPrompt(this.link, {super.key});
  final String link;
  @override
  State<FolderPrompt> createState() => _FolderPromptState();
}

class _FolderPromptState extends State<FolderPrompt> {
  late final controller = TextEditingController(text: widget.link);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = driveFolderId(controller.text);
    return AlertDialog(
      title: const Text('Refresh photo folder'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Paste a folder link from My Drive. Only JPEG, PNG and WebP photos directly inside it are imported. Keep the folder private.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: controller,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Google Drive folder link',
              errorText: id == null && controller.text.isNotEmpty
                  ? 'Copy a folder link from Drive.'
                  : null,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'This optional feature requests permission to read all Drive files.',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            'The editor reads photos in this folder only and remembers the link on this phone. You review changes before import. Publishing is separate.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: id == null ? null : () => Navigator.pop(context, id),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}
