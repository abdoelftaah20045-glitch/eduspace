import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:file_picker/file_picker.dart';

import '../../core/attachment_viewer.dart';
import '../../core/l10n.dart';
import '../tenancy/limit_messages.dart';
import 'data/support_repo.dart';
import 'ticket_student_card.dart';

/// One ticket thread with a reply box. Used by students and admins.
class TicketScreen extends StatefulWidget {
  const TicketScreen({super.key, required this.ticket, required this.asAdmin});

  final SupportTicket ticket;
  final bool asAdmin;

  @override
  State<TicketScreen> createState() => _TicketScreenState();
}

class _TicketScreenState extends State<TicketScreen> {
  final _reply = TextEditingController();
  List<SupportMessage>? _messages;
  late String _status = widget.ticket.status;
  bool _sending = false;
  String? _fileName;
  List<int>? _fileBytes;

  Future<void> _pickFile() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || !mounted) return;
    final f = picked.first;
    final b = await f.readAsBytes();
    if (!mounted) return;
    if (b.length > 5 * 1024 * 1024) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(S.of(context).t('file_too_big'))));
      return;
    }
    setState(() {
      _fileName = f.name;
      _fileBytes = b;
    });
  }

  Future<void> _openAttachment(String path) async {
    try {
      final url = await SupportRepository.signedAttachmentUrl(path);
      if (!mounted) return;
      // Inside the app, read by the app itself: a support attachment is a
      // private file and is never handed to an outside viewer.
      openAttachment(context, url: url, title: '');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(S.of(context).t('generic_error'))));
      }
    }
  }

  String get _kDraft => 'draft_ticket_${widget.ticket.id}';

  Future<void> _saveDraft() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (_reply.text.isEmpty) {
        await p.remove(_kDraft);
      } else {
        await p.setString(_kDraft, _reply.text);
      }
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    // The device copy of the thread first, then the live one.
    SupportRepository.savedMessages(widget.ticket.id).then((saved) {
      if (!mounted || _messages != null || saved.isEmpty) return;
      setState(() => _messages = saved);
    }).catchError((_) {});
    _load();
    SharedPreferences.getInstance().then((p) {
      if (mounted && _reply.text.isEmpty) _reply.text = p.getString(_kDraft) ?? '';
      _reply.addListener(_saveDraft);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _reply.removeListener(_saveDraft);
    _reply.dispose();
    super.dispose();
  }

  bool _failed = false;

  Future<void> _load() async {
    try {
      final messages =
          await SupportRepository.fetchMessages(widget.ticket.id);
      if (mounted) {
        setState(() {
          _messages = messages;
          _failed = false;
        });
      }
    } catch (_) {
      // A failed load must not look like an empty conversation, and it does
      // not throw away the copy already on the device.
      if (mounted) {
        setState(() {
          if (_messages == null || _messages!.isEmpty) _messages = const [];
          _failed = true;
        });
      }
    }
  }

  Future<void> _send() async {
    if (_reply.text.trim().isEmpty && _fileBytes == null) return;
    setState(() => _sending = true);
    try {
      final now = await SupportRepository.reply(
          ticket: widget.ticket,
          body: _reply.text.trim().isEmpty
              ? (_fileName ?? '')
              : _reply.text.trim(),
          asAdmin: widget.asAdmin,
          fileName: _fileName,
          fileBytes: _fileBytes);
      _reply.clear();
      _fileName = null;
      _fileBytes = null;
      await _load();
      // Show the status the server holds, not the one we hoped for.
      if (mounted && now != null) setState(() => _status = now);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(limitOrGeneric(context, e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _setStatus(String status) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await SupportRepository.setStatus(widget.ticket.id, status);
    } catch (_) {
      // A refused update used to leave the screen showing the new status while
      // the ticket kept its old one.
      messenger.showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
      return;
    }
    if (mounted) setState(() => _status = status);
  }

  /// Messages plus, for the student only, an automatic acknowledgement
  /// while no admin has replied yet. Text editable in admin Texts
  /// (key support_auto_reply). Display only, nothing is stored.
  List<SupportMessage> _shown() {
    final list = _messages ?? const <SupportMessage>[];
    if (widget.asAdmin || list.isEmpty || list.any((m) => m.isAdmin)) {
      return list;
    }
    final text = S.of(context).t('support_auto_reply').trim();
    if (text.isEmpty) return list;
    return [
      list.first,
      SupportMessage(
          id: 'auto',
          senderId: 'system',
          body: text,
          isAdmin: true,
          createdAt: list.first.createdAt.add(const Duration(seconds: 1))),
      ...list.skip(1),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.ticket.subject,
            maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (widget.asAdmin)
            PopupMenuButton<String>(
              onSelected: _setStatus,
              itemBuilder: (_) => [
                'new',
                'in_progress',
                'waiting_user',
                'resolved',
                'closed'
              ]
                  .map((st) => PopupMenuItem(
                      value: st, child: Text(s.t('status_$st'))))
                  .toList(),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                child: Text(s.t('status_$_status'),
                    style: const TextStyle(fontSize: 13)),
              ),
            )
          else
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              child: Text(s.t('status_$_status'),
                  style: const TextStyle(fontSize: 13)),
            ),
        ],
      ),
      body: Column(
        children: [
          if (widget.asAdmin) TicketStudentCard(userId: widget.ticket.userId),
          Expanded(
            child: _messages == null
                ? const Center(child: CircularProgressIndicator())
                : (_failed && _shown().isEmpty)
                    ? Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.error_outline,
                              size: 48, color: Colors.grey),
                          const SizedBox(height: 8),
                          Text(s.t('generic_error')),
                          TextButton(
                              onPressed: _load, child: Text(s.t('retry'))),
                        ]),
                      )
                    : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
                    itemCount: _shown().length,
                    itemBuilder: (context, i) {
                      final m = _shown()[i];
                      final mine = !m.isAdmin && !widget.asAdmin ||
                          m.isAdmin && widget.asAdmin;
                      return Align(
                        alignment: mine
                            ? AlignmentDirectional.centerEnd
                            : AlignmentDirectional.centerStart,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          constraints: BoxConstraints(
                              maxWidth:
                                  MediaQuery.of(context).size.width * 0.8),
                          decoration: BoxDecoration(
                            color: mine
                                ? theme.colorScheme.primary
                                    .withValues(alpha: .12)
                                : theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (m.isAdmin)
                                Text(s.t('support_team'),
                                    style: theme.textTheme.labelSmall),
                              Text(m.body),
                              if (m.attachmentPath != null)
                                InkWell(
                                  onTap: () =>
                                      _openAttachment(m.attachmentPath!),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 4),
                                    child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.attach_file,
                                              size: 16),
                                          Flexible(
                                              child: Text(
                                                  m.attachmentName ?? '',
                                                  style: TextStyle(
                                                      color: theme
                                                          .colorScheme
                                                          .primary,
                                                      decoration:
                                                          TextDecoration
                                                              .underline))),
                                        ]),
                                  ),
                                ),
                              Text(
                                DateFormat('d MMM, h:mm a',
                                        s.locale.languageCode)
                                    .format(m.createdAt),
                                style: theme.textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: Row(
                children: [
                  IconButton(
                    onPressed: _sending ? null : _pickFile,
                    icon: Icon(Icons.attach_file,
                        color: _fileBytes == null
                            ? null
                            : theme.colorScheme.primary),
                    tooltip: _fileName,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _reply,
                      decoration:
                          InputDecoration(hintText: s.t('reply_label')),
                      minLines: 1,
                      maxLines: 4,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child:
                                CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
