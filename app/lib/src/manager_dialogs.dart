import 'package:ardestan/ardestan.dart';
import 'package:flutter/material.dart';

import 'common_dialogs.dart';
import 'picker_dialogs.dart';

/// Board/Library manager with Install and Upgrade/Uninstall tabs,
/// mirroring the Java dialogs.
Future<void> showManagerDialog(
  BuildContext context, {
  required String title,
  required Future<List<PickerItem>> Function(String keyword) search,
  required Future<void> Function(PickerItem item) install,
  required void Function(String line) log,
  Future<List<PickerItem>> Function()? listInstalled,
  Future<void> Function(PickerItem item)? uninstall,
  Future<void> Function(PickerItem item)? upgrade,
  String installedTabLabel = 'Upgrade/Uninstall',
  bool versionSelection = false,
  Future<void> Function(PickerItem item, String? version)? installVersion,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _ManagerDialog(
      title: title,
      search: search,
      install: install,
      log: log,
      listInstalled: listInstalled,
      uninstall: uninstall,
      upgrade: upgrade,
      installedTabLabel: installedTabLabel,
      versionSelection: versionSelection,
      installVersion: installVersion,
    ),
  );
}

class _ManagerDialog extends StatefulWidget {
  const _ManagerDialog({
    required this.title,
    required this.search,
    required this.install,
    required this.log,
    this.listInstalled,
    this.uninstall,
    this.upgrade,
    this.installedTabLabel = 'Upgrade/Uninstall',
    this.versionSelection = false,
    this.installVersion,
  });
  final String title;
  final Future<List<PickerItem>> Function(String keyword) search;
  final Future<void> Function(PickerItem item) install;
  final void Function(String line) log;
  final Future<List<PickerItem>> Function()? listInstalled;
  final Future<void> Function(PickerItem item)? uninstall;
  final Future<void> Function(PickerItem item)? upgrade;
  final String installedTabLabel;
  final bool versionSelection;
  final Future<void> Function(PickerItem item, String? version)? installVersion;

  @override
  State<_ManagerDialog> createState() => _ManagerDialogState();
}

class _ManagerDialogState extends State<_ManagerDialog> {
  final TextEditingController _keyword = TextEditingController();
  List<PickerItem> _results = <PickerItem>[];
  List<PickerItem> _installed = <PickerItem>[];
  bool _busy = false;
  int _loadGeneration = 0;
  bool _searched = false;
  String? _error;
  String? _actingId;

  @override
  void initState() {
    super.initState();
    _loadInstalled();
  }

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  Future<void> _loadInstalled() async {
    final loader = widget.listInstalled;
    if (loader == null) return;
    // Generation guard (L4): a slow earlier load must not
    // overwrite a newer post-action reload.
    final generation = ++_loadGeneration;
    try {
      final items = await loader();
      if (mounted && generation == _loadGeneration) {
        setState(() => _installed = items);
      }
    } catch (e) {
      final text = describeError(e, action: 'Could not list installed items');
      widget.log(text);
      if (mounted && generation == _loadGeneration) {
        setState(() => _error = text);
      }
    }
  }

  Future<void> _doSearch() async {
    final keyword = _keyword.text.trim();
    if (keyword.isEmpty) {
      setState(() {
        _searched = true;
        _results = <PickerItem>[];
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    widget.log('Searching ...');
    try {
      final results = await widget.search(keyword);
      widget.log('done.');
      if (!mounted) return;
      setState(() {
        _results = results;
        _searched = true;
      });
    } catch (e) {
      final text = describeError(e, action: 'Search failed', path: keyword);
      widget.log('error!');
      widget.log(text);
      if (!mounted) return;
      setState(() => _error = text);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _act(
    PickerItem item,
    Future<void> Function(PickerItem) action,
    String verb,
  ) async {
    setState(() {
      _busy = true;
      _actingId = item.id;
      _error = null;
    });
    try {
      await action(item);
      widget.log('$verb: ${item.label}');
      widget.log('done.');
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(widget.title),
            content: Text('$verb succeeded: ${item.label}'),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
      await _loadInstalled();
    } catch (e) {
      final text = describeError(e, action: '$verb failed', path: item.label);
      widget.log('error!');
      widget.log(text);
      if (mounted) setState(() => _error = text);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _actingId = null;
        });
      }
    }
  }

  Future<void> _doInstall(PickerItem item) async {
    if (widget.versionSelection && item.versions.isNotEmpty) {
      final version = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Select version: ${item.label}'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(''),
              child: const Text('Latest'),
            ),
            for (final v in item.versions.reversed)
              SimpleDialogOption(
                onPressed: () => Navigator.of(context).pop(v),
                child: Text(v),
              ),
          ],
        ),
      );
      if (version == null || !mounted) return;
      await _act(
        item,
        (i) => widget.installVersion != null
            ? widget.installVersion!(i, version.isEmpty ? null : version)
            : widget.install(i),
        'Installing',
      );
      return;
    }
    await _act(item, widget.install, 'Installing');
  }

  Widget _itemList(
    List<PickerItem> items,
    String emptyText,
    List<Widget> Function(PickerItem) actions,
  ) {
    if (items.isEmpty) return Center(child: Text(emptyText));
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return ListTile(
          dense: true,
          title: Text(item.label),
          subtitle: item.detail.isEmpty
              ? null
              : Text(item.detail, maxLines: 3, overflow: TextOverflow.ellipsis),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: actions(item),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final installTab = Column(
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _keyword,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Keyword',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _busy ? null : _doSearch(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _busy ? null : _doSearch,
              child: const Text('Search'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _itemList(
            _results,
            _searched
                ? 'no search result.'
                : 'Search to list installable items.',
            (item) => [
              FilledButton.tonal(
                onPressed: _busy ? null : () => _doInstall(item),
                child: Text(_actingId == item.id ? 'Installing...' : 'Install'),
              ),
            ],
          ),
        ),
      ],
    );
    final installedTab = _itemList(
      _installed,
      'Nothing installed.',
      (item) => [
        if (widget.upgrade != null)
          FilledButton.tonal(
            onPressed: _busy
                ? null
                : () => _act(item, widget.upgrade!, 'Upgrading'),
            child: const Text('Upgrade'),
          ),
        if (widget.uninstall != null) ...[
          const SizedBox(width: 6),
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _act(item, widget.uninstall!, 'Uninstalling'),
            child: const Text('Uninstall'),
          ),
        ],
      ],
    );
    // Not closable mid-install (L4): the operation has no
    // cancellation, so closing only orphaned it.
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: dialogContentWidth(context, 640),
          height: dialogContentHeight(context, 520),
          child: DefaultTabController(
            length: 2,
            child: Column(
              children: [
                TabBar(
                  tabs: [
                    const Tab(text: 'Install'),
                    Tab(text: widget.installedTabLabel),
                  ],
                ),
                if (_busy) const LinearProgressIndicator(),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 12,
                        ),
                        maxLines: 6,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Expanded(
                  child: TabBarView(children: [installTab, installedTab]),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(_busy ? 'Working...' : 'Close'),
          ),
        ],
      ),
    );
  }
}
