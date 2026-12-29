import 'package:flutter/services.dart';
import 'package:flutter_tinyasr/flutter_tinyasr.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const DictationApp());

const _paper = Color(0xFFF3F6FA);
const _ink = Color(0xFF12233F);
const _wetInk = Color(0xFF7C8DAA); // words that may still change
const _bar = Color(0xFFD5DEEA);
const _voice = Color(0xFF2F6BFF);

class DictationApp extends StatelessWidget {
  const DictationApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Dictation',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: _voice, surface: _paper, onSurface: _ink),
      scaffoldBackgroundColor: _paper,
    ),
    home: const DictationPage(),
  );
}

class DictationPage extends StatefulWidget {
  const DictationPage({super.key, this.asr});

  /// For tests.
  final TinyAsr? asr;

  @override
  State<DictationPage> createState() => _DictationPageState();
}

class _DictationPageState extends State<DictationPage> {
  late final TinyAsr _asr = widget.asr ?? TinyAsr(language: _deviceLanguage());

  static String _deviceLanguage() =>
      TinyAsrModels.resolve(WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag()) ?? 'en';

  @override
  void dispose() {
    _asr.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    try {
      if (_asr.isListening) {
        await _asr.stop();
      } else {
        await _asr.start();
      }
    } on TinyAsrPermissionException {
      _tell('Allow the microphone for this app in the system settings, then try again.');
    } on TinyAsrDownloadException {
      _tell('The model could not be downloaded. Check the connection and try again: it continues where it stopped.');
    } on TinyAsrException catch (e) {
      _tell(e.message);
    }
  }

  void _tell(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _chooseLanguage() async {
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const FractionallySizedBox(heightFactor: 0.85, child: LanguageList()),
    );
    if (code != null) await _asr.setLanguage(code);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: ListenableBuilder(
          listenable: _asr,
          builder: (context, _) {
            final language = TinyAsrModels.languages.firstWhere((l) => l.code == _asr.language);
            final isBusy = _asr.status != TinyAsrStatus.idle && _asr.status != TinyAsrStatus.ready;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: isBusy ? null : _chooseLanguage,
                      icon: const Icon(Icons.expand_more),
                      iconAlignment: IconAlignment.end,
                      label: Text(language.nativeName, style: const TextStyle(fontSize: 18)),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Copy text',
                      onPressed: _asr.text.isEmpty ? null : () => Clipboard.setData(ClipboardData(text: _asr.text)),
                      icon: const Icon(Icons.copy),
                    ),
                  ],
                ),
                Expanded(child: Transcript(asr: _asr)),
                const SizedBox(height: 16),
                VoiceBar(asr: _asr, onTap: _toggle),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// The text so far. Words that may still change are lighter.
class Transcript extends StatelessWidget {
  const Transcript({super.key, required this.asr});

  final TinyAsr asr;

  static const _rightToLeft = {'ar', 'fa', 'he', 'ur', 'ku-Sorani'};

  @override
  Widget build(BuildContext context) {
    if (asr.text.isEmpty) {
      final size = (asr.model.downloadSize / 1e6).round();
      return Center(
        child: Text(
          'Tap below and speak. Your voice stays on this device.\n'
          'The first time, a model of $size MB is downloaded for each language.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, height: 1.6, color: _ink),
        ),
      );
    }
    final settled = asr.words.text;
    final isRightToLeft = _rightToLeft.contains(asr.language) || asr.language.startsWith('ar-');
    return SingleChildScrollView(
      reverse: true, // keeps the newest words in view
      child: SelectableText.rich(
        TextSpan(
          text: settled,
          children: [
            TextSpan(
              text: asr.text.substring(settled.length),
              style: const TextStyle(color: _wetInk),
            ),
          ],
        ),
        textDirection: isRightToLeft ? TextDirection.rtl : TextDirection.ltr,
        style: const TextStyle(fontSize: 28, height: 1.55, color: _ink),
      ),
    );
  }
}

/// Starts and stops. Fills from the start with a download, and from the middle with the voice.
class VoiceBar extends StatelessWidget {
  const VoiceBar({super.key, required this.asr, required this.onTap});

  final TinyAsr asr;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final progress = asr.downloadProgress;
    final (label, icon) = switch (asr.status) {
      TinyAsrStatus.preparing when progress != null => ('Downloading, ${(progress * 100).floor()}%', Icons.download),
      TinyAsrStatus.preparing => ('Loading', Icons.hourglass_empty),
      TinyAsrStatus.listening => ('Stop', Icons.stop),
      TinyAsrStatus.finishing => ('Finishing', Icons.hourglass_empty),
      TinyAsrStatus.idle || TinyAsrStatus.ready => ('Speak', Icons.mic),
    };
    final canTap = asr.isListening || asr.status == TinyAsrStatus.idle || asr.status == TinyAsrStatus.ready;
    final isInviting = canTap && !asr.isListening;
    return Material(
      color: isInviting ? _voice : _bar,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canTap ? onTap : null,
        child: SizedBox(
          height: 76,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ValueListenableBuilder(
                valueListenable: asr.level,
                builder: (_, level, _) => AnimatedFractionallySizedBox(
                  duration: const Duration(milliseconds: 120),
                  alignment: progress == null ? Alignment.center : AlignmentDirectional.centerStart,
                  widthFactor: progress ?? (asr.isListening ? level : 0),
                  child: ColoredBox(color: _voice.withValues(alpha: 0.3)),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: isInviting ? Colors.white : _ink),
                  const SizedBox(width: 10),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: isInviting ? Colors.white : _ink,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LanguageList extends StatefulWidget {
  const LanguageList({super.key});

  @override
  State<LanguageList> createState() => _LanguageListState();
}

class _LanguageListState extends State<LanguageList> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final found = [
      for (final language in TinyAsrModels.languages)
        if ('${language.name} ${language.nativeName} ${language.code}'.toLowerCase().contains(query)) language,
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search languages'),
            onChanged: (text) => setState(() => _query = text),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: found.length,
            itemBuilder: (context, i) => ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(found[i].nativeName),
              subtitle: found[i].nativeName == found[i].name ? null : Text(found[i].name),
              onTap: () => Navigator.pop(context, found[i].code),
            ),
          ),
        ),
      ],
    );
  }
}
