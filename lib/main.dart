import 'dart:isolate';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'asr.dart';

void main() => runApp(MaterialApp(
      title: 'گفتار به متن',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          colorSchemeSeed: const Color(0xff0f6b66), fontFamily: 'Segoe UI'),
      builder: (_, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: const Home(),
    ));

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final text = TextEditingController();
  String? path;
  String lang = 'fa', status = 'یک آهنگ یا فیلم انتخاب کنید';
  double progress = 0;
  bool busy = false;

  Future<void> pick() async {
    final r = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: [
          'mp3', 'wav', 'm4a', 'aac', 'ogg', 'opus', 'flac', 'wma',
          'mp4', 'mkv', 'avi', 'mov', 'webm', 'wmv'
        ]);
    if (r != null) {
      setState(() {
        path = r.files.single.path;
        status = 'آماده تبدیل';
      });
    }
  }

  void run() {
    final port = ReceivePort();
    setState(() {
      busy = true;
      progress = 0;
      text.clear();
    });
    port.listen((m) {
      setState(() {
        if (m['status'] != null) status = m['status'];
        if (m['progress'] != null) progress = m['progress'];
        if (m['words'] != null) {
          final s = (m['words'] as List).map((w) => w['text']).join(' ');
          text.text = '${text.text} $s'
              .replaceAll(RegExp(r' *\n *'), '\n')
              .trimLeft();
        }
        if (m['done'] == true || m['error'] != null) {
          busy = false;
          status = m['error'] ??
              (text.text.isEmpty ? 'گفتاری تشخیص داده نشد' : 'تمام شد');
          port.close();
        }
      });
    });
    start(Job(path!, lang, port.sendPort));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(24),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 12, runSpacing: 12, children: [
              OutlinedButton.icon(
                  onPressed: busy ? null : pick,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('انتخاب آهنگ یا فیلم')),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'fa', label: Text('فارسی')),
                  ButtonSegment(value: 'en', label: Text('انگلیسی')),
                ],
                selected: {lang},
                onSelectionChanged:
                    busy ? null : (v) => setState(() => lang = v.first),
              ),
              FilledButton(
                  onPressed: busy || path == null ? null : run,
                  child: const Text('تبدیل به متن')),
            ]),
            const SizedBox(height: 12),
            if (path != null)
              Text(path!.split('\\').last, textDirection: TextDirection.ltr),
            Text(status),
            if (busy)
              LinearProgressIndicator(value: progress == 0 ? null : progress),
            const SizedBox(height: 12),
            Expanded(
              child: TextField(
                controller: text,
                expands: true,
                maxLines: null,
                textAlignVertical: TextAlignVertical.top,
                textDirection:
                    lang == 'fa' ? TextDirection.rtl : TextDirection.ltr,
                style: const TextStyle(fontSize: 18, height: 1.9),
                decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: 'متن اینجا نمایش داده می‌شود'),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.copy),
              label: const Text('کپی همه متن'),
              onPressed: () async {
                if (text.text.isEmpty) return;
                await Clipboard.setData(ClipboardData(text: text.text));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('متن کپی شد')));
                }
              },
            ),
          ]),
        ),
      );
}
