/// All drafts, for an app that wants more than its own.
library;

import 'dart:async';
import 'dart:convert';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/draft_api.dart';
import 'package:draft_studio/src/draft_link.dart';
import 'package:draft_studio/src/draft_parts.dart';
import 'package:draft_studio/src/draft_studio_view.dart';
import 'package:draft_studio/src/link_card.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lists the drafts, opens one on a page of its own, starts new ones and puts
/// them in the trash. It fills its place, so give it the body of a page.
class DraftListView extends StatefulWidget {
  /// Creates the view.
  const new({required this.link, super.key});

  /// The way to the server.
  final DraftLink link;

  @override
  State<DraftListView> createState() => _DraftListViewState();
}

class _DraftListViewState extends State<DraftListView> {
  /// Where the last list is kept, for the time without a connection.
  static const _place = 'draft_studio.list';

  List<DraftItem>? _items;
  LinkState? _link;
  DraftNotice? _trouble;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _items = _kept(prefs.getString(_place)));
    await _load();
  }

  List<DraftItem>? _kept(String? kept) {
    try {
      return kept == null ? null : _read(jsonDecode(kept));
    } on FormatException {
      return null;
    }
  }

  List<DraftItem> _read(Object? json) => switch (json) {
    {'drafts': final List<Object?> all} => [
      for (final item in all) DraftItem.fromJson(item),
    ],
    _ => throw const FormatException('not a list'),
  };

  /// Does [task] on the server, or shows why not.
  Future<void> _call(Future<void> Function(DraftApi api) task) async {
    setState(() => _isBusy = true);
    final link = await widget.link.check();
    DraftNotice? trouble;
    try {
      if (link == LinkState.open) await task(DraftApi(widget.link.client));
      if (link == LinkState.offline) trouble = DraftNotice.offline;
    } on DraftApiException catch (error) {
      trouble = DraftNotice.fromCode(error.code);
    } on FormatException {
      trouble = DraftNotice.failed;
    } on Exception {
      trouble = DraftNotice.offline;
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _link = link;
      _trouble = trouble;
    });
  }

  Future<void> _load() => _call(_fetch);

  Future<void> _fetch(DraftApi api) async {
    final json = await api.list();
    final items = _read(json);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_place, jsonEncode(json));
    if (mounted) setState(() => _items = items);
  }

  Future<void> _create({required bool isMail}) async {
    DraftItem? made;
    await _call((api) async => made = await api.create(isMail: isMail));
    if (made case final item? when mounted) await _open(item);
  }

  Future<void> _open(DraftItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        // Not an AppPage: its floating back button would cover the ask bar.
        // Where the system has no way back, the view's tools hold one.
        builder: (context) => Semantics(
          namesRoute: true,
          explicitChildNodes: true,
          label: item.title,
          child: Scaffold(
            body: DraftStudioView(
              seed: item.seed,
              link: widget.link,
              leading: kIsWeb || defaultTargetPlatform != TargetPlatform.android
                  ? const BackButton()
                  : null,
            ),
          ),
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _delete(DraftItem item) async {
    final isSure = await confirmDestructive(
      context,
      title: 'Trash',
      message: item.title,
      confirmLabel: 'Trash',
    );
    if (!isSure || !mounted) return;
    await _call((api) async {
      await api.delete(item.id);
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(item.seed.place);
      await prefs.remove(DraftSeed.placeOf(item.key));
      await _fetch(api);
    });
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kProseMaxWidth),
        child: Column(
          children: [
            Expanded(child: _list(context)),
            if (_isBusy) const AppProgress(semanticsLabel: 'Working'),
            // Under the list, not over it: no bar on top of the page.
            Row(
              children: [
                AppTip(
                  word: 'Refresh',
                  demo: AppDemo.sync,
                  child: IconButton(
                    onPressed: _isBusy ? null : () => unawaited(_load()),
                    icon: const Icon(Icons.refresh),
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Mail',
                  onPressed: _isBusy
                      ? null
                      : () => unawaited(_create(isMail: true)),
                  icon: const Icon(Icons.mail_outline),
                ),
                IconButton(
                  tooltip: 'Text',
                  onPressed: _isBusy
                      ? null
                      : () => unawaited(_create(isMail: false)),
                  icon: const Icon(Icons.note_add_outlined),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _list(BuildContext context) {
    final items = _items ?? const [];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          if (LinkCard.isNeeded(_link))
            LinkCard(
              state: _link,
              link: widget.link,
              onOpen: () => unawaited(_load()),
            ),
          if (_trouble case final trouble?)
            AppCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                leading: Icon(
                  Icons.cloud_off,
                  color: context.statusColors.warning,
                ),
                title: Text(trouble.text),
              ),
            ),
          if (items.isEmpty && _link == LinkState.open && _trouble == null)
            const EmptyState(
              icon: Icons.edit_note,
              title: 'Empty',
              message: '',
            ),
          for (final item in items)
            ListTile(
              leading: Icon(
                item.isMail ? Icons.mail_outline : Icons.notes,
                semanticLabel: item.isMail ? 'Mail' : 'Text',
              ),
              title: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(momentOf(context, item.updated)),
              onTap: () => unawaited(_open(item)),
              trailing: AppTip(
                word: 'Trash',
                demo: AppDemo.remove,
                child: IconButton(
                  onPressed: _isBusy ? null : () => unawaited(_delete(item)),
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
