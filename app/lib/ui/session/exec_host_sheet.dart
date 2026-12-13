// 执行在: where this session's tools run (DSH 0.3 execution hosts). A row in
// the conversation overview, and a sheet to choose this Host or a registered
// SSH host, then a folder on it.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/connection_state.dart' show activeConnectionProvider;
import '../../state/exec_host_state.dart';
import '../../state/session_search.dart' show folderLabel;
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// The overview's 执行在 row; nothing when the Host offers no execution hosts.
class ExecHostRow extends ConsumerWidget {
  const ExecHostRow({super.key, required this.sessionId, required this.under, required this.readOnly});

  final String sessionId;

  /// The value goes under the title on a narrow panel.
  final bool under;
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final state = ref.watch(execHostStateProvider(sessionId)).value;
    if (state == null || state.hosts.isEmpty) return const SizedBox.shrink();
    final value = execHostLabel(l10n, state);
    return ListPageRow(
      key: const ValueKey('overview-exec-host'),
      icon: AppIcons.terminal,
      title: l10n.execHostTitle,
      value: under ? null : value,
      subtitle: under ? value : null,
      onTap: readOnly
          ? null
          : () {
              Feel.tick();
              unawaited(
                showAppSheet<void>(context, heightFactor: 0.75, builder: (_) => ExecHostSheet(sessionId: sessionId)),
              );
            },
    );
  }
}

/// 「这台主机」, or 「构建机 · api」.
String execHostLabel(L10n l10n, ExecHostState state) {
  final selection = state.selection;
  if (selection == null) return l10n.execHostLocal;
  final host = state.hosts.where((h) => h.handle == selection.host).firstOrNull?.displayName ?? selection.host;
  return '$host · ${folderLabel(selection.cwd) ?? selection.cwd}';
}

/// Choose where the session's tools run: this Host, or a host and then a
/// folder on it. The two steps slide between each other.
class ExecHostSheet extends ConsumerStatefulWidget {
  const ExecHostSheet({super.key, required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<ExecHostSheet> createState() => _ExecHostSheetState();
}

class _ExecHostSheetState extends ConsumerState<ExecHostSheet> {
  /// The host whose folders are being browsed; null on the host list.
  ExecHostInfo? _browsing;
  bool _busy = false;

  Future<void> _commit(Future<void> Function(DshClient client) change) async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    try {
      await change(client);
      ref.invalidate(execHostStateProvider(widget.sessionId));
      Feel.moment(Haptic.success);
      if (mounted) Navigator.pop(context);
    } on DshRemoteException catch (e) {
      messenger?.showBriefNotice(e.message.isEmpty ? l10n.execHostFailed : e.message);
    } catch (_) {
      messenger?.showBriefNotice(l10n.execHostFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(execHostStateProvider(widget.sessionId)).value;
    final browsing = _browsing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitleBar(browsing?.displayName ?? l10n.execHostTitle),
        Expanded(
          child: AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.standard),
            switchInCurve: AppMotion.enter,
            switchOutCurve: AppMotion.exit,
            transitionBuilder: (child, animation) {
              final forward = child.key != const ValueKey('hosts');
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween(begin: Offset(forward ? 0.06 : -0.06, 0), end: Offset.zero).animate(animation),
                  child: child,
                ),
              );
            },
            child: browsing == null
                ? _Hosts(
                    key: const ValueKey('hosts'),
                    state: state,
                    busy: _busy,
                    onLocal: () => _commit((c) => c.clearExecHostSelection(widget.sessionId)),
                    onHost: (host) => setState(() => _browsing = host),
                  )
                : _Folders(
                    key: ValueKey(browsing.handle),
                    host: browsing,
                    start: state?.selection?.host == browsing.handle ? state?.selection?.cwd : null,
                    busy: _busy,
                    onBack: () => setState(() => _browsing = null),
                    onChoose: (cwd) =>
                        _commit((c) => c.setExecHostSelection(widget.sessionId, handle: browsing.handle, cwd: cwd)),
                  ),
          ),
        ),
      ],
    );
  }
}

class _Hosts extends StatelessWidget {
  const _Hosts({super.key, required this.state, required this.busy, required this.onLocal, required this.onHost});

  final ExecHostState? state;
  final bool busy;
  final VoidCallback onLocal;
  final void Function(ExecHostInfo host) onHost;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final selection = state?.selection;
    Widget mark(bool on) => AnimatedOpacity(
      opacity: on ? 1 : 0,
      duration: AppMotion.of(context, AppMotion.quick),
      child: Icon(AppIcons.done, size: 18, color: theme.colorScheme.primary),
    );
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
          child: Text(
            l10n.execHostHint,
            style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.5),
          ),
        ),
        SheetGroup(
          children: FadeInList.wrap([
            ListPageRow(
              icon: AppIcons.computer,
              title: l10n.execHostLocal,
              subtitle: l10n.execHostLocalHint,
              trailing: mark(selection == null),
              onTap: busy || selection == null ? null : onLocal,
            ),
            for (final host in state?.hosts ?? const <ExecHostInfo>[])
              ListPageRow(
                icon: AppIcons.terminal,
                title: host.displayName,
                subtitle: selection?.host == host.handle ? selection!.cwd : l10n.execHostPickFolder,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    mark(selection?.host == host.handle),
                    const SizedBox(width: 4),
                    Icon(AppIcons.disclosure, size: 16, color: dsh.textTertiary),
                  ],
                ),
                onTap: busy ? null : () => onHost(host),
              ),
          ]),
        ),
      ],
    );
  }
}

/// A folder browser on [host]: crumbs to step back up, its folders, and a
/// button to run here.
class _Folders extends ConsumerStatefulWidget {
  const _Folders({
    super.key,
    required this.host,
    required this.start,
    required this.busy,
    required this.onBack,
    required this.onChoose,
  });

  final ExecHostInfo host;

  /// The folder chosen before, to open on.
  final String? start;
  final bool busy;
  final VoidCallback onBack;
  final void Function(String cwd) onChoose;

  @override
  ConsumerState<_Folders> createState() => _FoldersState();
}

class _FoldersState extends ConsumerState<_Folders> {
  ExecHostDirectoryListing? _listing;
  Object? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open(widget.start));
  }

  Future<void> _open(String? path) async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final seq = ++_seq;
    setState(() => _error = null);
    try {
      final listing = await client.listExecHostDirectories(widget.host.handle, path: path);
      if (mounted && seq == _seq) setState(() => _listing = listing);
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final listing = _listing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Crumbs: the host's home and each folder down to this one.
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset - 4),
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: l10n.commonBack,
                onPressed: widget.onBack,
                icon: const Icon(AppIcons.back, size: 18),
              ),
              for (final (i, crumb) in [...?listing?.crumbs].indexed) ...[
                if (i > 0) Icon(AppIcons.disclosure, size: 14, color: dsh.textTertiary),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    foregroundColor: i == listing!.crumbs.length - 1 ? colors.onSurface : dsh.textTertiary,
                  ),
                  onPressed: i == listing.crumbs.length - 1 ? null : () => unawaited(_open(crumb.path)),
                  child: Text(crumb.name.isEmpty ? '/' : crumb.name),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.quick),
            child: switch ((listing, _error)) {
              (_, final error?) => Center(
                key: const ValueKey('error'),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    error is DshRemoteException && error.message.isNotEmpty ? error.message : l10n.execHostListFailed,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall!.copyWith(color: dsh.warning),
                  ),
                ),
              ),
              (null, _) => const Center(
                key: ValueKey('loading'),
                child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              ),
              (final listing?, _) => ListView(
                key: ValueKey(listing.path),
                padding: const EdgeInsets.only(bottom: 12),
                children: [
                  if (listing.directories.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        l10n.execHostNoFolders,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: dsh.textTertiary),
                      ),
                    )
                  else
                    SheetGroup(
                      children: FadeInList.wrap([
                        for (final dir in listing.directories)
                          ListPageRow(
                            icon: AppIcons.folder,
                            title: dir.name,
                            chevron: true,
                            onTap: () => unawaited(_open(dir.path)),
                          ),
                      ]),
                    ),
                  if (listing.truncated)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 4, SheetTitleBar.inset, 0),
                      child: Text(
                        l10n.execHostTruncated,
                        style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary),
                      ),
                    ),
                ],
              ),
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 8, SheetTitleBar.inset, 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
              onPressed: listing == null || widget.busy ? null : () => widget.onChoose(listing.path),
              icon: widget.busy
                  ? SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: colors.onPrimary),
                    )
                  : const Icon(AppIcons.folderOpen, size: 18),
              label: Text(
                listing == null
                    ? l10n.execHostRunHereEmpty
                    : l10n.execHostRunHere(folderLabel(listing.path) ?? listing.path),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
