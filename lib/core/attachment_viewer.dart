import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:printing/printing.dart';

import 'l10n.dart';

/// Opens a private attachment inside the app, straight from our own storage.
///
/// A PDF is downloaded by the app itself and drawn by the device's own PDF
/// engine, an image is shown from the file's own link, and any other type
/// shows a note. No outside viewer is used, so a student's submission or a
/// teacher's file is never handed to a third party to display.
void openAttachment(BuildContext context,
    {required String url, required String title}) {
  Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AttachmentScreen(url: url, title: title)));
}

String _path(String url) {
  final p = Uri.tryParse(url)?.path;
  return (p ?? url).toLowerCase();
}

bool isPdfLink(String url) => _path(url).endsWith('.pdf');

bool isImageLink(String url) =>
    RegExp(r'\.(png|jpe?g|gif|webp|bmp)$').hasMatch(_path(url));

/// True for a document we can show inside the app without any outside help.
bool canShowInsideApp(String url) => isPdfLink(url) || isImageLink(url);

class AttachmentScreen extends StatefulWidget {
  const AttachmentScreen({super.key, required this.url, required this.title});

  final String url;
  final String title;

  @override
  State<AttachmentScreen> createState() => _AttachmentScreenState();
}

class _AttachmentScreenState extends State<AttachmentScreen> {
  Future<Uint8List>? _bytes;

  @override
  void initState() {
    super.initState();
    if (isPdfLink(widget.url)) _bytes = _fetch();
  }

  /// Reads the file with the app's own connection. The link is used only by
  /// this app, never passed on to a viewer service.
  Future<Uint8List> _fetch() async {
    final r = await http
        .get(Uri.parse(widget.url))
        .timeout(const Duration(seconds: 40));
    if (r.statusCode >= 400) throw Exception('${r.statusCode}');
    return r.bodyBytes;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    Widget body;
    if (isPdfLink(widget.url)) {
      body = FutureBuilder<Uint8List>(
        future: _bytes,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snap.data;
          if (snap.hasError || data == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(s.t('generic_error'), textAlign: TextAlign.center),
                  TextButton(
                    onPressed: () => setState(() => _bytes = _fetch()),
                    child: Text(s.t('retry')),
                  ),
                ]),
              ),
            );
          }
          return PdfPreview(
            build: (_) async => data,
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
          );
        },
      );
    } else if (isImageLink(widget.url)) {
      body = InteractiveViewer(
        child: Center(
          child: Image.network(
            widget.url,
            errorBuilder: (_, __, ___) => Padding(
              padding: const EdgeInsets.all(24),
              child:
                  Text(s.t('generic_error'), textAlign: TextAlign.center),
            ),
          ),
        ),
      );
    } else {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.description_outlined,
                size: 48, color: Colors.grey),
            const SizedBox(height: 12),
            Text(s.t('attach_no_preview'), textAlign: TextAlign.center),
          ]),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
          title:
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: SafeArea(child: body),
    );
  }
}
