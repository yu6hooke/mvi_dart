import 'package:material_ui/material_ui.dart';
import 'package:mvi_dart/mvi_dart.dart';

import 'composer_contract.dart';
import 'composer_feature.dart';

class ComposerPage extends StatefulWidget {
  const ComposerPage(this.composer, {super.key});
  final ComposerFeature composer;

  @override
  State<ComposerPage> createState() => _ComposerPageState();
}

class _ComposerPageState extends State<ComposerPage> {
  final _text = TextEditingController();

  ComposerFeature get composer => widget.composer;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _showMessage(BuildContext context, String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) => EffectListener<ComposerEffect>(
    composer,
    onEffect: (context, effect) {
      switch (effect) {
        case ShowMessage(:final message):
          _showMessage(context, message);
        case Posted():
          _text.clear();
          _showMessage(context, 'Posted');
      }
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text('New post'),
        actions: [
          Select(
            composer.state,
            selector: (s) => s.canPublish,
            builder: (_, canPublish) => TextButton(
              key: const Key('publish'),
              onPressed: canPublish ? () => composer.send(const ComposerAction.publishTapped()) : null,
              child: const Text('Post'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Select(
            composer.state,
            selector: (s) => s.publishing,
            builder: (_, publishing) => publishing ? const LinearProgressIndicator() : const SizedBox(height: 4),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Select(
              composer.state,
              selector: (s) => s.editable,
              builder: (_, editable) => TextField(
                key: const Key('text'),
                controller: _text,
                enabled: editable,
                maxLines: null,
                decoration: const InputDecoration(hintText: 'What is new?'),
                onChanged: (text) => composer.send(ComposerAction.textChanged(text)),
              ),
            ),
          ),
          Select(
            composer.state,
            selector: (s) => (attachment: s.attachment, canAttach: s.canAttach, editable: s.editable),
            builder: (_, row) =>
                _AttachmentRow(composer, row.attachment, canAttach: row.canAttach, editable: row.editable),
          ),
        ],
      ),
    ),
  );
}

class _AttachmentRow extends StatelessWidget {
  const _AttachmentRow(this.composer, this.attachment, {required this.canAttach, required this.editable});
  final ComposerFeature composer;
  final Attachment attachment;
  final bool canAttach;
  final bool editable;

  VoidCallback? get _remove => editable ? () => composer.send(const ComposerAction.removePhotoTapped()) : null;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: switch (attachment) {
      NoPhoto() => Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('attach'),
          onPressed: canAttach ? () => composer.send(const ComposerAction.attachTapped()) : null,
          icon: const Icon(Icons.photo),
          label: const Text('Add photo'),
        ),
      ),
      Uploading(:final name, :final sent) => ListTile(
        title: Text(name),
        subtitle: LinearProgressIndicator(value: sent),
        trailing: IconButton(
          key: const Key('remove'),
          tooltip: 'Cancel upload',
          onPressed: _remove,
          icon: const Icon(Icons.close),
        ),
      ),
      Attached(:final name) => ListTile(
        leading: const Icon(Icons.photo),
        title: Text(name),
        trailing: IconButton(
          key: const Key('remove'),
          tooltip: 'Remove photo',
          onPressed: _remove,
          icon: const Icon(Icons.close),
        ),
      ),
    },
  );
}
