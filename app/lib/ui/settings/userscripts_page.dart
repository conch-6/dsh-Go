// UserScript management: install from a direct link, list, check updates,
// delete. The scripts themselves only run in the 网页界面 (web_view_page.dart).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../l10n/l10n.dart';
import '../../userscripts/userscripts.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'settings_widgets.dart';

/// 通用 rows' identity hue (settings_screen.dart's [SettingsHues.general]).
const _generalHue = 5;

class UserScriptsPage extends StatefulWidget {
  const UserScriptsPage({super.key});

  @override
  State<UserScriptsPage> createState() => _UserScriptsPageState();
}

class _UserScriptsPageState extends State<UserScriptsPage> {
  List<InstalledUserScript>? _scripts;
  final _checking = <String>{}; // script names with an update check in flight

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final scripts = await UserScripts.list();
    if (!mounted) return;
    setState(() => _scripts = scripts);
  }

  void _toast(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _addDialog() async {
    final l10n = context.l10n;
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.userScriptsAdd),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(hintText: l10n.userScriptsAddHint),
          onSubmitted: (value) => Navigator.of(dialog).pop(value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(), child: Text(l10n.commonCancel)),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(controller.text.trim()),
            child: Text(l10n.commonConfirm),
          ),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;
    _toast(l10n.userScriptsDownloading);
    try {
      final script = await UserScripts.install(url);
      await _reload();
      if (!mounted) return;
      _toast(l10n.userScriptsInstalled(script.name, script.version.isEmpty ? '—' : script.version));
    } on UserScriptDownloadError catch (error) {
      if (mounted) _toast(l10n.userScriptsInstallFailed(error.reason));
    } catch (error) {
      if (mounted) _toast(l10n.userScriptsInstallFailed(error.toString()));
    }
  }

  /// Fetches the script's URL again and compares versions. Same version:
  /// reinstall; different: update; the dialog wording follows.
  Future<void> _checkUpdate(InstalledUserScript script) async {
    final l10n = context.l10n;
    if (script.url.isEmpty) {
      _toast(l10n.userScriptsNoSourceUrl);
      return;
    }
    setState(() => _checking.add(script.name));
    final local = script.version;
    String? remote;
    String? remoteSource;
    try {
      final response = await http.get(Uri.parse(script.url)).timeout(const Duration(seconds: 30));
      if (response.statusCode == 200) {
        remoteSource = utf8.decode(response.bodyBytes, allowMalformed: true);
        remote = UserScripts.parseHeader(remoteSource)?.version ?? '';
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() => _checking.remove(script.name));
    if (remoteSource == null) {
      _toast(l10n.userScriptsUpdateFailed);
      return;
    }
    final same = remote == local;
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(same ? l10n.userScriptsReinstallTitle : l10n.userScriptsUpdateTitle(script.name)),
        content: Text(
          same
              ? l10n.userScriptsReinstallBody(local.isEmpty ? '—' : local)
              : l10n.userScriptsUpdateBody(local.isEmpty ? '—' : local, remote!.isEmpty ? '—' : remote!),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.of(dialog).pop(true), child: Text(l10n.commonConfirm)),
        ],
      ),
    );
    if (answer != true) return;
    try {
      await UserScripts.save(url: script.url, source: remoteSource);
      await _reload();
      if (mounted) _toast(same ? l10n.userScriptsReinstalled : l10n.userScriptsUpdated);
    } catch (_) {
      if (mounted) _toast(l10n.userScriptsUpdateFailed);
    }
  }

  Future<void> _deleteDialog(InstalledUserScript script) async {
    final l10n = context.l10n;
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.userScriptsDeleteTitle),
        content: Text(l10n.userScriptsDeleteBody(script.name)),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(false), child: Text(l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(dialog).colorScheme.error),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(l10n.commonDelete),
          ),
        ],
      ),
    );
    if (answer != true) return;
    await UserScripts.delete(script);
    await _reload();
    if (mounted) _toast(l10n.userScriptsDeleted);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scripts = _scripts;
    return AppPage.list(
      title: l10n.userScriptsTitle,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: FilledButton.icon(
            key: const ValueKey('userscripts-add'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _addDialog,
            icon: const Icon(AppIcons.fileNew),
            label: Text(l10n.userScriptsAdd),
          ),
        ),
        if (scripts == null)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
        else if (scripts.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
            child: Text(l10n.userScriptsEmpty, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
          )
        else
          SettingsSection(
            children: [
              for (final script in scripts)
                SettingsTile(
                  title: script.name,
                  subtitle: script.version.isEmpty ? null : Text('${l10n.userScriptsVersion} ${script.version}'),
                  icon: AppIcons.code,
                  tint: _generalHue,
                  trailing: _checking.contains(script.name)
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: l10n.userScriptsCheckUpdate,
                              icon: const Icon(AppIcons.refresh),
                              onPressed: () => unawaited(_checkUpdate(script)),
                            ),
                            IconButton(
                              tooltip: l10n.commonDelete,
                              icon: Icon(AppIcons.close, color: Theme.of(context).colorScheme.error),
                              onPressed: () => unawaited(_deleteDialog(script)),
                            ),
                          ],
                        ),
                  onTap: () => unawaited(_checkUpdate(script)),
                ),
            ],
          ),
      ],
    );
  }
}
