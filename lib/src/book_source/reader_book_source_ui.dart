import 'dart:async';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../reader_controller.dart';
import 'book_source_utils.dart';
import 'reader_book_source.dart';
import 'reader_book_source_controller.dart';
import 'reader_book_source_service.dart';

const XTypeGroup _bookSourceFileTypeGroup = XTypeGroup(
  label: 'book source',
  extensions: <String>['json', 'txt'],
  uniformTypeIdentifiers: <String>['public.json', 'public.plain-text'],
);

Future<void> showReaderBookSourceManagerDialog(
  BuildContext context, {
  required ReaderBookSourceController controller,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _BookSourceManagerDialog(controller: controller),
  );
}

Future<void> showReaderOnlineSearchDialog(
  BuildContext context, {
  required ReaderBookSourceController sourceController,
  required ReaderController readerController,
  required ValueChanged<String> onMessage,
  VoidCallback? onOpenSourceManager,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _OnlineSearchDialog(
      sourceController: sourceController,
      readerController: readerController,
      onMessage: onMessage,
      onOpenSourceManager: onOpenSourceManager,
    ),
  );
}

String _shortIssueDetails(List<BookSourceImportIssue> issues) {
  const maxShown = 3;
  final visible = issues
      .take(maxShown)
      .map((issue) => issue.describe())
      .join('；');
  if (issues.length <= maxShown) {
    return visible;
  }
  return '$visible；…';
}

// -----------------------------------------------------------------------------
// Source manager
// -----------------------------------------------------------------------------

class _BookSourceManagerDialog extends StatefulWidget {
  const _BookSourceManagerDialog({required this.controller});

  final ReaderBookSourceController controller;

  @override
  State<_BookSourceManagerDialog> createState() =>
      _BookSourceManagerDialogState();
}

class _BookSourceManagerDialogState extends State<_BookSourceManagerDialog> {
  final TextEditingController _urlController = TextEditingController();
  bool _isImportingFile = false;
  bool _isImportingUrl = false;
  bool _isImportingClipboard = false;
  bool _isBulkUpdating = false;
  String? _statusMessage;
  bool _statusIsError = false;

  bool get _isBusy =>
      _isImportingFile ||
      _isImportingUrl ||
      _isImportingClipboard ||
      _isBulkUpdating;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  void _setStatus(String? message, {bool isError = false}) {
    if (!mounted) {
      return;
    }
    setState(() {
      _statusMessage = message;
      _statusIsError = isError;
    });
  }

  Future<void> _importWith(
    Future<BookSourceImportResult> Function() action, {
    required void Function(bool value) setBusy,
  }) async {
    if (_isBusy) {
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      setBusy(true);
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final result = await action();
      if (!mounted) {
        return;
      }
      final parts = <String>[];
      if (result.hasChanges) {
        parts.add(
          l10n.bookSourceImportSuccess(result.addedCount, result.updatedCount),
        );
      }
      if (result.rejectedCount > 0) {
        parts.add(
          l10n.bookSourceImportRejected(
            result.rejectedCount,
            _shortIssueDetails(result.issues),
          ),
        );
      }
      if (parts.isEmpty) {
        parts.add(l10n.bookSourceImportSuccess(0, 0));
      }
      _setStatus(
        parts.join('；'),
        isError: !result.hasChanges && result.rejectedCount > 0,
      );
    } catch (error) {
      _setStatus(
        l10n.bookSourceImportFailure(describeBookSourceError(error)),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          setBusy(false);
        });
      }
    }
  }

  Future<void> _importFromFile() async {
    if (_isBusy) {
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    XFile? file;
    try {
      file = await openFile(
        acceptedTypeGroups: const <XTypeGroup>[_bookSourceFileTypeGroup],
      );
    } catch (_) {
      _setStatus(l10n.bookSourceFilePickFailure, isError: true);
      return;
    }
    if (file == null) {
      return;
    }
    await _importWith(
      () => widget.controller.importFromFile(file!.path),
      setBusy: (value) => _isImportingFile = value,
    );
  }

  Future<void> _importFromUrl() async {
    if (_isBusy) {
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    final url = _urlController.text.trim();
    if (!isHttpBookSourceUrl(url)) {
      _setStatus(l10n.bookSourceUrlInvalid, isError: true);
      return;
    }
    await _importWith(
      () => widget.controller.importFromUrl(url),
      setBusy: (value) => _isImportingUrl = value,
    );
    if (mounted && _statusIsError == false && _statusMessage != null) {
      _urlController.clear();
    }
  }

  Future<void> _importFromClipboard() async {
    if (_isBusy) {
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    String text = '';
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text?.trim() ?? '';
    } catch (_) {
      text = '';
    }
    if (text.isEmpty) {
      _setStatus(l10n.bookSourceClipboardEmpty, isError: true);
      return;
    }
    await _importWith(
      () => widget.controller.importFromJsonText(text),
      setBusy: (value) => _isImportingClipboard = value,
    );
  }

  Future<void> _setAllEnabled(bool enabled) async {
    if (_isBusy || widget.controller.sources.isEmpty) {
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _isBulkUpdating = true;
    });
    try {
      await widget.controller.setAllEnabled(enabled);
    } catch (error) {
      _setStatus(
        l10n.bookSourceImportFailure(describeBookSourceError(error)),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isBulkUpdating = false;
        });
      }
    }
  }

  Future<void> _setSourceEnabled(ReaderBookSource source, bool enabled) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      await widget.controller.setSourceEnabled(source.url, enabled);
    } catch (error) {
      _setStatus(
        l10n.bookSourceImportFailure(describeBookSourceError(error)),
        isError: true,
      );
    }
  }

  Future<void> _removeSource(ReaderBookSource source) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(l10n.bookSourceDeleteTooltip),
          content: Text(source.displayLabel),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.searchBooksCancelAction),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.bookSourceDeleteTooltip),
            ),
          ],
        );
      },
    );
    if (confirmed != true) {
      return;
    }
    try {
      await widget.controller.removeSource(source.url);
    } catch (error) {
      _setStatus(
        l10n.bookSourceImportFailure(describeBookSourceError(error)),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final viewport = MediaQuery.sizeOf(context);

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: colorScheme.surface,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 680,
          maxHeight: math.max(320, math.min(760, viewport.height - 48)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.bookSourceManagerTitle,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                    iconSize: 20,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _isBusy ? null : _importFromFile,
                    icon: _isImportingFile
                        ? const _SmallProgress()
                        : const Icon(Icons.file_open_outlined),
                    label: Text(l10n.bookSourceImportFileAction),
                  ),
                  OutlinedButton.icon(
                    onPressed: _isBusy ? null : _importFromClipboard,
                    icon: _isImportingClipboard
                        ? const _SmallProgress()
                        : const Icon(Icons.content_paste_rounded),
                    label: Text(l10n.bookSourceImportClipboardAction),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _urlController,
                      enabled: !_isBusy,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _importFromUrl(),
                      decoration: InputDecoration(
                        hintText: l10n.bookSourceUrlHint,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: _isBusy ? null : _importFromUrl,
                    icon: _isImportingUrl
                        ? const _SmallProgress()
                        : const Icon(Icons.cloud_download_outlined),
                    label: Text(l10n.bookSourceImportUrlAction),
                  ),
                ],
              ),
              if (_isImportingUrl) ...[
                const SizedBox(height: 8),
                Text(
                  l10n.bookSourceImportingUrl,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (_statusMessage case final message?) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: _statusIsError
                        ? colorScheme.errorContainer
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    message,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: _statusIsError
                          ? colorScheme.onErrorContainer
                          : colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Expanded(
                child: AnimatedBuilder(
                  animation: widget.controller,
                  builder: (context, _) {
                    final sources = widget.controller.sources;
                    final enabled = widget.controller.enabledCount;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                l10n.onlineBookSourcesSummary(
                                  sources.length,
                                  enabled,
                                ),
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            ),
                            TextButton(
                              onPressed: _isBusy || sources.isEmpty
                                  ? null
                                  : () => _setAllEnabled(true),
                              child: Text(l10n.bookSourceEnableAllAction),
                            ),
                            TextButton(
                              onPressed: _isBusy || sources.isEmpty
                                  ? null
                                  : () => _setAllEnabled(false),
                              child: Text(l10n.bookSourceDisableAllAction),
                            ),
                          ],
                        ),
                        const Divider(height: 1),
                        const SizedBox(height: 8),
                        Expanded(
                          child: sources.isEmpty
                              ? _BookSourceEmptyState(l10n: l10n)
                              : ListView.separated(
                                  padding: EdgeInsets.zero,
                                  itemCount: sources.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 4),
                                  itemBuilder: (context, index) {
                                    final source = sources[index];
                                    return Card(
                                      margin: EdgeInsets.zero,
                                      color: colorScheme.surfaceContainer,
                                      child: ListTile(
                                        dense: true,
                                        contentPadding: const EdgeInsets.only(
                                          left: 8,
                                          right: 4,
                                        ),
                                        leading: Switch(
                                          value: source.enabled,
                                          onChanged: _isBusy
                                              ? null
                                              : (value) => _setSourceEnabled(
                                                  source,
                                                  value,
                                                ),
                                        ),
                                        title: Text(
                                          source.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        subtitle: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            if (source.group.isNotEmpty)
                                              Text(
                                                source.group,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            Text(
                                              source.url,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                        ),
                                        trailing: IconButton(
                                          tooltip: l10n.bookSourceDeleteTooltip,
                                          onPressed: () =>
                                              _removeSource(source),
                                          icon: const Icon(
                                            Icons.delete_outline_rounded,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BookSourceEmptyState extends StatelessWidget {
  const _BookSourceEmptyState({required this.l10n});

  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.auto_stories_outlined,
              size: 36,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              l10n.bookSourceEmpty,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: colorScheme.onSurface),
            ),
            const SizedBox(height: 8),
            Text(
              l10n.bookSourceEmptyHint,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Online search
// -----------------------------------------------------------------------------

class _OnlineSearchDialog extends StatefulWidget {
  const _OnlineSearchDialog({
    required this.sourceController,
    required this.readerController,
    required this.onMessage,
    this.onOpenSourceManager,
  });

  final ReaderBookSourceController sourceController;
  final ReaderController readerController;
  final ValueChanged<String> onMessage;
  final VoidCallback? onOpenSourceManager;

  @override
  State<_OnlineSearchDialog> createState() => _OnlineSearchDialogState();
}

class _OnlineSearchDialogState extends State<_OnlineSearchDialog> {
  final TextEditingController _queryController = TextEditingController();
  List<ReaderBookSearchOutcome?> _outcomes = const <ReaderBookSearchOutcome?>[];
  bool _isSearching = false;
  bool _hasSearched = false;
  int _completed = 0;
  int _total = 0;
  int _searchToken = 0;
  String? _validationMessage;

  @override
  void dispose() {
    _searchToken += 1;
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _startSearch() async {
    if (_isSearching) {
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    final query = _queryController.text.trim();
    if (query.isEmpty) {
      setState(() {
        _validationMessage = l10n.searchBooksNoQuery;
      });
      return;
    }
    final sources = widget.sourceController.enabledSources;
    if (sources.isEmpty) {
      setState(() {
        _validationMessage = l10n.searchBooksNoSources;
      });
      return;
    }

    final token = ++_searchToken;
    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _completed = 0;
      _total = sources.length;
      _outcomes = List<ReaderBookSearchOutcome?>.filled(sources.length, null);
      _validationMessage = null;
    });

    try {
      final report = await widget.sourceController.searchSources(
        sources,
        query,
        onProgress: (completed, total, outcomes) {
          if (!mounted || token != _searchToken) {
            return;
          }
          setState(() {
            _completed = completed;
            _total = total;
            _outcomes = List<ReaderBookSearchOutcome?>.of(outcomes);
          });
        },
      );
      if (!mounted || token != _searchToken) {
        return;
      }
      setState(() {
        _isSearching = false;
        _outcomes = List<ReaderBookSearchOutcome?>.of(report.outcomes);
        _completed = report.outcomes.length;
        _total = sources.length;
      });
    } catch (error) {
      if (!mounted || token != _searchToken) {
        return;
      }
      setState(() {
        _isSearching = false;
        _validationMessage = describeBookSourceError(error);
      });
    }
  }

  void _cancelSearch() {
    if (!_isSearching) {
      return;
    }
    setState(() {
      _searchToken += 1;
      _isSearching = false;
      _validationMessage = null;
    });
  }

  Future<void> _openSourceManager() async {
    final callback = widget.onOpenSourceManager;
    if (callback == null) {
      return;
    }
    callback();
  }

  Future<void> _openBook(ReaderBookSearchResult result) async {
    final message = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return _OnlineBookDialog(
          sourceController: widget.sourceController,
          readerController: widget.readerController,
          result: result,
        );
      },
    );
    if (!mounted || message == null) {
      return;
    }
    widget.onMessage(message);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final viewport = MediaQuery.sizeOf(context);

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: colorScheme.surface,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 760,
          maxHeight: math.max(360, math.min(820, viewport.height - 48)),
        ),
        child: SizedBox(
          height: math.max(360, math.min(720, viewport.height - 48)),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: AnimatedBuilder(
              animation: widget.sourceController,
              builder: (context, _) {
                final enabledSources = widget.sourceController.enabledSources;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.searchBooksTitle,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(color: colorScheme.onSurface),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close),
                          iconSize: 20,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).closeButtonTooltip,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _queryController,
                            autofocus: true,
                            enabled: !_isSearching,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) => _startSearch(),
                            decoration: InputDecoration(
                              hintText: l10n.searchBooksHint,
                              prefixIcon: const Icon(Icons.search_rounded),
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: _isSearching ? null : _startSearch,
                          icon: const Icon(Icons.travel_explore_rounded),
                          label: Text(l10n.searchBooksAction),
                        ),
                        if (_isSearching) ...[
                          const SizedBox(width: 6),
                          TextButton(
                            onPressed: _cancelSearch,
                            child: Text(l10n.searchBooksCancelAction),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (enabledSources.isEmpty) ...[
                      Expanded(
                        child: Center(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.travel_explore_rounded,
                                  size: 38,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  l10n.searchBooksNoSources,
                                  textAlign: TextAlign.center,
                                ),
                                if (widget.onOpenSourceManager != null) ...[
                                  const SizedBox(height: 12),
                                  OutlinedButton.icon(
                                    onPressed: _openSourceManager,
                                    icon: const Icon(Icons.source_outlined),
                                    label: Text(
                                      l10n.searchBooksOpenSourcesAction,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ] else ...[
                      if (_isSearching) ...[
                        LinearProgressIndicator(
                          value: _total > 0 ? _completed / _total : null,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          l10n.searchBooksSearching(_completed, _total),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ] else if (_hasSearched) ...[
                        _SearchSummaryBar(l10n: l10n, outcomes: _outcomes),
                      ],
                      if (_validationMessage case final message?) ...[
                        const SizedBox(height: 8),
                        Text(
                          message,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.error),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Expanded(
                        child: _buildResults(context, l10n, colorScheme),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildResults(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme colorScheme,
  ) {
    if (!_hasSearched) {
      return Center(
        child: Text(
          l10n.searchBooksHint,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
      );
    }

    final outcomes = _outcomes.whereType<ReaderBookSearchOutcome>().toList();
    final results = <ReaderBookSearchResult>[
      for (final outcome in outcomes) ...outcome.results,
    ];
    final failed = outcomes.where((outcome) => outcome.hasError).toList();

    if (_isSearching && results.isEmpty) {
      return const SizedBox.shrink();
    }
    if (results.isEmpty && failed.isEmpty && !_isSearching) {
      return Center(
        child: Text(
          l10n.searchBooksNoResults,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (failed.isNotEmpty) ...[
          _SearchFailuresPanel(l10n: l10n, failedOutcomes: failed),
          const SizedBox(height: 6),
        ],
        Expanded(
          child: results.isEmpty
              ? Center(
                  child: Text(
                    l10n.searchBooksNoResults,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: EdgeInsets.zero,
                  itemCount: results.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final result = results[index];
                    return _SearchResultTile(
                      result: result,
                      readLabel: l10n.searchBooksReadAction,
                      onRead: _isSearching ? null : () => _openBook(result),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _SearchSummaryBar extends StatelessWidget {
  const _SearchSummaryBar({required this.l10n, required this.outcomes});

  final AppLocalizations l10n;
  final List<ReaderBookSearchOutcome?> outcomes;

  @override
  Widget build(BuildContext context) {
    final completed = outcomes.whereType<ReaderBookSearchOutcome>().toList();
    final totalResults = completed.fold<int>(
      0,
      (sum, outcome) => sum + outcome.results.length,
    );
    final success = completed.where((outcome) => !outcome.hasError).length;
    final failed = completed.where((outcome) => outcome.hasError).length;
    return Text(
      l10n.searchBooksProgressSummary(totalResults, success, failed),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _SearchFailuresPanel extends StatelessWidget {
  const _SearchFailuresPanel({
    required this.l10n,
    required this.failedOutcomes,
  });

  final AppLocalizations l10n;
  final List<ReaderBookSearchOutcome> failedOutcomes;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 12),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(
          l10n.searchBooksFailuresTitle(failedOutcomes.length),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final outcome in failedOutcomes)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        '${outcome.source.name}：${outcome.error ?? ''}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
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

class _SearchResultTile extends StatelessWidget {
  const _SearchResultTile({
    required this.result,
    required this.readLabel,
    required this.onRead,
  });

  final ReaderBookSearchResult result;
  final String readLabel;
  final VoidCallback? onRead;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      color: colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    result.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _SourceBadge(label: result.source.name),
                      if (result.author.isNotEmpty)
                        Text(
                          result.author,
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (result.kind.isNotEmpty)
                        Text(
                          result.kind,
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  if (result.lastChapter.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      result.lastChapter,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (result.intro.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      result.intro,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(onPressed: onRead, child: Text(readLabel)),
          ],
        ),
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: colorScheme.onSecondaryContainer,
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Online book details / chapters
// -----------------------------------------------------------------------------

class _OnlineBookDialog extends StatefulWidget {
  const _OnlineBookDialog({
    required this.sourceController,
    required this.readerController,
    required this.result,
  });

  final ReaderBookSourceController sourceController;
  final ReaderController readerController;
  final ReaderBookSearchResult result;

  @override
  State<_OnlineBookDialog> createState() => _OnlineBookDialogState();
}

class _OnlineBookDialogState extends State<_OnlineBookDialog> {
  ReaderOnlineBook? _book;
  String? _loadError;
  bool _isLoading = true;
  bool _isLoadingChapter = false;
  bool _isDownloading = false;
  bool _cancelRequested = false;
  int _downloadToken = 0;
  int _downloadCompleted = 0;
  int _downloadTotal = 0;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    unawaited(_loadBook());
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _downloadToken += 1;
    super.dispose();
  }

  Future<void> _loadBook() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
      _actionError = null;
    });
    try {
      final book = await widget.sourceController.loadBook(
        widget.result.source,
        widget.result,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _book = book;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loadError = describeBookSourceError(error);
        _isLoading = false;
      });
    }
  }

  Future<void> _readChapter(
    ReaderOnlineBook book,
    ReaderOnlineChapterRef chapter,
  ) async {
    if (_isLoadingChapter || _isDownloading) {
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _isLoadingChapter = true;
      _actionError = null;
    });
    try {
      final fetched = await widget.sourceController.loadChapter(
        book.source,
        book,
        chapter,
      );
      if (!mounted) {
        return;
      }
      final openError = await widget.readerController.openOnlineBook(
        sourceUrl: book.source.url,
        bookUrl: book.bookUrl,
        displayName: book.title,
        content: buildOnlineChapterText(fetched),
      );
      if (!mounted) {
        return;
      }
      if (openError != null) {
        setState(() {
          _actionError = l10n.onlineBookOpenFailure(openError);
        });
        return;
      }
      Navigator.of(context).pop(l10n.onlineBookOpenedMessage(book.title));
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _actionError = l10n.onlineBookChapterFetchFailure(
          describeBookSourceError(error),
        );
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingChapter = false;
        });
      }
    }
  }

  Future<void> _downloadAll(ReaderOnlineBook book) async {
    if (_isDownloading || _isLoadingChapter) {
      return;
    }
    if (book.chapters.isEmpty) {
      setState(() {
        _actionError = AppLocalizations.of(context)!.onlineBookDownloadEmpty;
      });
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    final token = ++_downloadToken;
    setState(() {
      _isDownloading = true;
      _cancelRequested = false;
      _downloadCompleted = 0;
      _downloadTotal = book.chapters.length;
      _actionError = null;
    });

    try {
      final download = await widget.sourceController.downloadBook(
        book.source,
        book,
        onProgress: (completed, total) {
          if (!mounted || token != _downloadToken || _cancelRequested) {
            return;
          }
          setState(() {
            _downloadCompleted = completed;
            _downloadTotal = total;
          });
        },
        isCancelled: () => _cancelRequested || token != _downloadToken,
      );
      if (!mounted || token != _downloadToken || _cancelRequested) {
        return;
      }
      final failedCount = download.failedIndexes.length;
      if (failedCount >= book.chapters.length) {
        final firstError = download.errors.values.isEmpty
            ? '未知错误'
            : download.errors.values.first;
        setState(() {
          _isDownloading = false;
          _actionError = l10n.onlineBookDownloadFailure(firstError);
        });
        return;
      }

      final content = buildOnlineBookText(download);
      final openError = await widget.readerController.openOnlineBook(
        sourceUrl: book.source.url,
        bookUrl: book.bookUrl,
        displayName: book.title,
        content: content,
      );
      if (!mounted || token != _downloadToken || _cancelRequested) {
        return;
      }
      if (openError != null) {
        setState(() {
          _isDownloading = false;
          _actionError = l10n.onlineBookOpenFailure(openError);
        });
        return;
      }
      final message = failedCount > 0
          ? l10n.onlineBookDownloadPartial(book.title, failedCount)
          : l10n.onlineBookOpenedMessage(book.title);
      Navigator.of(context).pop(message);
    } catch (error) {
      if (!mounted || token != _downloadToken || _cancelRequested) {
        return;
      }
      setState(() {
        _isDownloading = false;
        _actionError = l10n.onlineBookDownloadFailure(
          describeBookSourceError(error),
        );
      });
    }
  }

  void _cancelDownload() {
    if (!_isDownloading) {
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    _downloadToken += 1;
    setState(() {
      _cancelRequested = true;
      _isDownloading = false;
      _actionError = l10n.onlineBookDownloadCancelled;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final viewport = MediaQuery.sizeOf(context);
    final title = _book?.title ?? widget.result.title;

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: colorScheme.surface,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 700,
          maxHeight: math.max(360, math.min(780, viewport.height - 48)),
        ),
        child: SizedBox(
          height: math.max(360, math.min(700, viewport.height - 48)),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                      iconSize: 20,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(child: _buildBody(context, l10n, colorScheme)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme colorScheme,
  ) {
    if (_isLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 14),
            Text(l10n.onlineBookLoading),
          ],
        ),
      );
    }
    if (_loadError case final error?) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 38,
                color: colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(
                l10n.onlineBookLoadFailure(error),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              FilledButton.tonalIcon(
                onPressed: _loadBook,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(l10n.onlineBookRetry),
              ),
            ],
          ),
        ),
      );
    }
    final book = _book;
    if (book == null) {
      return const SizedBox.shrink();
    }

    final textTheme = Theme.of(context).textTheme;
    final canInteract = !_isDownloading && !_isLoadingChapter;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            if (book.author.isNotEmpty)
              Text(
                l10n.onlineBookInfoAuthor(book.author),
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            Text(
              l10n.onlineBookInfoSource(book.source.name),
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (book.searchResult.kind.isNotEmpty)
              Text(
                book.searchResult.kind,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.onlineBookInfoIntro,
                  style: textTheme.labelLarge?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  book.intro.isEmpty ? l10n.onlineBookNoIntro : book.intro,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: canInteract && book.chapters.isNotEmpty
                  ? () => _readChapter(book, book.chapters.first)
                  : null,
              icon: const Icon(Icons.menu_book_rounded),
              label: Text(l10n.onlineBookReadFirstChapter),
            ),
            OutlinedButton.icon(
              onPressed: canInteract && book.chapters.isNotEmpty
                  ? () => _downloadAll(book)
                  : null,
              icon: const Icon(Icons.download_rounded),
              label: Text(l10n.onlineBookDownloadAll),
            ),
            if (_isLoadingChapter) ...[
              const _SmallProgress(),
              Text(
                l10n.onlineBookChapterLoading,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        if (_isDownloading) ...[
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: _downloadTotal > 0
                ? _downloadCompleted / _downloadTotal
                : null,
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.onlineBookDownloading(
                    _downloadCompleted,
                    _downloadTotal,
                  ),
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton(
                onPressed: _cancelDownload,
                child: Text(l10n.onlineBookDownloadCancel),
              ),
            ],
          ),
        ],
        if (_actionError case final error?) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              error,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          l10n.onlineBookChapterListTitle(book.chapters.length),
          style: textTheme.titleSmall?.copyWith(color: colorScheme.onSurface),
        ),
        const SizedBox(height: 6),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            padding: EdgeInsets.zero,
            itemCount: book.chapters.length,
            itemBuilder: (context, index) {
              final chapter = book.chapters[index];
              return ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                enabled: canInteract,
                leading: SizedBox(
                  width: 36,
                  child: Text(
                    '${index + 1}',
                    textAlign: TextAlign.right,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                title: Text(
                  chapter.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: canInteract ? () => _readChapter(book, chapter) : null,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SmallProgress extends StatelessWidget {
  const _SmallProgress();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
}
