import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/chat_state.dart' show CommandLog;
import '../chat/render/markdown_image.dart' show MarkdownImageScope;
import '../replay/replay_frame.dart';
import '../replay/replay_list.dart';

/// Passive history only: no live follow, pending interactions or composer.
class ArchiveHistory extends StatefulWidget {
  const ArchiveHistory({super.key, required this.client, required this.session, required this.isCurrent});

  final DshClient client;
  final SessionSummary session;
  final bool Function() isCurrent;

  @override
  State<ArchiveHistory> createState() => _ArchiveHistoryState();
}

class _ArchiveHistoryState extends State<ArchiveHistory> {
  final _log = ChatTranscript();
  ReplayFrame? _frame;
  int? _through;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _current => mounted && widget.isCurrent();

  Future<void> _load() async {
    if (_loading || !_current) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final id = widget.session.sessionId;
      final client = widget.client;
      // Hold the same cut for older pages; never read from a replacement Host.
      _through ??= (await client.projections(id))?.asOfSeq;
      if (!_current) return;
      final through = _through;
      if (through == null) throw StateError('session/not-found');
      if (through >= 0) {
        final before = _log.oldestSeq;
        final page = await client.history(id, throughSeq: through, beforeSeq: before, maxMessages: 100);
        if (!_current) return;
        if (page.hasMore && !page.events.any((e) => before == null || e.seq < before)) {
          throw StateError('history cursor did not advance');
        }
        _log.prependHistory(page);
      }
      // A command's start and completion can straddle two pages.
      final commands = CommandLog();
      _log.events.forEach(commands.apply);
      _frame = ReplayFrame(
        items: _log.items,
        turns: _log.turns,
        commands: commands.view,
        todos: null,
        goal: null,
        running: false,
        visible: _log.items.length,
      );
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (!widget.isCurrent()) return Center(child: Text(l10n.commonNotConnected));
    final frame = _frame;
    final control = Center(
      child: _loading
          ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator.adaptive())
          : TextButton(
              onPressed: _load,
              child: Text(_failed ? '${l10n.stateChatHistoryFailed} · ${l10n.commonRetry}' : l10n.hubSessionLoadEarlier),
            ),
    );
    if (frame == null) return control;
    if (frame.items.isEmpty && frame.commands.isEmpty && !_log.hasMoreHistory) {
      return Center(child: Text(l10n.chatTimelineChronicleEmpty));
    }
    return MarkdownImageScope(
      sessionId: widget.session.sessionId,
      baseDir: widget.session.cwd,
      child: ReplayList(
        sessionId: widget.session.sessionId,
        leading: _log.hasMoreHistory ? control : null,
        frame: frame,
        live: false,
        topInset: 0,
        bottomInset: 0,
      ),
    );
  }
}
