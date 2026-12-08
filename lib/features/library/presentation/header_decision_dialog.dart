import 'package:material_ui/material_ui.dart';
import 'package:reading_assistant/features/listening/presentation/reading_settings_dialog.dart';

import '../data/page_ocr_layout.dart';
import '../data/repeated_header_detector.dart';

class HeaderDecisionDialog extends StatefulWidget {
  const HeaderDecisionDialog({
    super.key,
    required this.candidates,
    required this.decisions,
    this.title = 'Sesli okumada atlanacaklar',
    this.description =
        'Seçtiklerin yalnızca sesli okumadan çıkarılır. '
        'Sayfalardaki kayıtlı metin değişmez.',
    this.showUnverified = false,
  });

  final List<HeaderCandidate> candidates;
  final List<HeaderDecision> decisions;
  final String title;
  final String description;
  final bool showUnverified;

  @override
  State<HeaderDecisionDialog> createState() => _HeaderDecisionDialogState();
}

class _HeaderDecisionDialogState extends State<HeaderDecisionDialog> {
  late final Map<String, bool> _values = {
    for (final decision in widget.decisions) decision.key: decision.excluded,
  };

  List<HeaderCandidate> get _headerCandidates => widget.candidates
      .where(
        (candidate) =>
            candidate.decision.kind != 'page_number' &&
            candidate.decision.kind != 'footnote',
      )
      .toList();

  /// Detected footnotes in document order.
  List<HeaderCandidate> get _footnotes =>
      widget.candidates
          .where((candidate) => candidate.decision.kind == 'footnote')
          .toList()
        ..sort((a, b) {
          final first = a.occurrences.first;
          final second = b.occurrences.first;
          final byPage = first.pageNumber.compareTo(second.pageNumber);
          return byPage != 0
              ? byPage
              : first.range.start.compareTo(second.range.start);
        });

  String _footnoteText(HeaderCandidate candidate) {
    final text = candidate.occurrences
        .map((occurrence) => occurrence.text)
        .join(' ');
    return text.length > 100 ? '${text.substring(0, 100)}…' : text;
  }

  /// Every detected page number once, in document page order.
  List<({HeaderCandidate candidate, HeaderOccurrence occurrence})>
  get _numbers {
    final seen = <String>{};
    final result =
        <({HeaderCandidate candidate, HeaderOccurrence occurrence})>[];
    for (final candidate in widget.candidates) {
      if (candidate.decision.kind != 'page_number') continue;
      for (final occurrence in candidate.occurrences) {
        if (seen.add(pageNumberItemKey(occurrence))) {
          result.add((candidate: candidate, occurrence: occurrence));
        }
      }
    }
    return result..sort(
      (a, b) => a.occurrence.pageNumber.compareTo(b.occurrence.pageNumber),
    );
  }

  /// Own decision of the number, else the older group decision.
  bool _numberSelected(
    HeaderCandidate candidate,
    HeaderOccurrence occurrence,
  ) =>
      _values[pageNumberItemKey(occurrence)] ??
      _values[candidate.decision.key] ??
      false;

  Widget _newLabel(BuildContext context, int count, {bool showCount = false}) {
    final theme = Theme.of(context);
    final label = showCount ? '$count yeni' : 'Yeni';
    return Semantics(
      label: showCount
          ? '$count yeni aday, henüz karar verilmedi'
          : 'Yeni, henüz karar verilmedi',
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSecondaryContainer,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _labelWithNew(
    BuildContext context,
    String label,
    int newCount, {
    bool showCount = false,
  }) => Wrap(
    spacing: 8,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(label),
      if (newCount > 0) _newLabel(context, newCount, showCount: showCount),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final numbers = _numbers;
    final newKeys = undecidedExclusionKeys(widget.candidates, widget.decisions);
    final newNumberCount = numbers
        .where((item) => newKeys.contains(pageNumberItemKey(item.occurrence)))
        .length;
    final selectedNumbers = numbers
        .where((item) => _numberSelected(item.candidate, item.occurrence))
        .length;
    final candidateKeys = {
      for (final candidate in widget.candidates) candidate.decision.key,
      for (final item in numbers) pageNumberItemKey(item.occurrence),
    };
    final unverified = widget.decisions
        .where(
          (decision) =>
              !candidateKeys.contains(decision.key) && decision.excluded,
        )
        .toList();
    final headers = _headerCandidates;
    final footnotes = _footnotes;
    final newFootnoteCount = footnotes
        .map((candidate) => candidate.decision.key)
        .where(newKeys.contains)
        .toSet()
        .length;
    final selectedFootnotes = footnotes
        .where((candidate) => _values[candidate.decision.key] ?? false)
        .length;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.description),
          if (widget.candidates.isEmpty) ...[
            const SizedBox(height: 12),
            const Text('Atlanabilecek bir aday bulunamadı.'),
          ],
          if (headers.isNotEmpty) ...[
            const SizedBox(height: 12),
            settingsGroup(
              context,
              title: 'Üst başlıklar',
              icon: Icons.title,
              children: [
                for (final candidate in headers)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _values[candidate.decision.key] ?? false,
                    title: _labelWithNew(
                      context,
                      candidate.decision.label,
                      newKeys.contains(candidate.decision.key) ? 1 : 0,
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Sayfalar: ${_pageNumbers(candidate).join(', ')}'),
                        Text('Örnek: ${_examples(candidate)}'),
                        if (candidate.isAmbiguous)
                          const Text(
                            'Benzer bir satırla karışabileceği için önceki '
                            'seçimin uygulanmadı.',
                          ),
                      ],
                    ),
                    onChanged: (value) => setState(
                      () => _values[candidate.decision.key] = value ?? false,
                    ),
                  ),
              ],
            ),
          ],
          if (numbers.isNotEmpty) ...[
            const SizedBox(height: 12),
            settingsGroup(
              context,
              title: 'Sayfa numaraları',
              icon: Icons.numbers,
              children: [
                CheckboxListTile(
                  key: const ValueKey('page-numbers-all'),
                  contentPadding: EdgeInsets.zero,
                  tristate: true,
                  value: selectedNumbers == numbers.length
                      ? true
                      : selectedNumbers == 0
                      ? false
                      : null,
                  title: const Text(
                    'Bulunan sayfa numaralarını sesli okumada atla',
                  ),
                  onChanged: (_) => setState(() {
                    final select = selectedNumbers != numbers.length;
                    for (final item in numbers) {
                      _values[pageNumberItemKey(item.occurrence)] = select;
                    }
                  }),
                ),
                ExpansionTile(
                  key: const ValueKey('page-numbers-review'),
                  tilePadding: EdgeInsets.zero,
                  title: _labelWithNew(
                    context,
                    'Bulunanları incele',
                    newNumberCount,
                    showCount: true,
                  ),
                  children: [
                    for (final item in numbers)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _numberSelected(item.candidate, item.occurrence),
                        title: _labelWithNew(
                          context,
                          '${item.occurrence.pageNumber}. sayfa',
                          newKeys.contains(pageNumberItemKey(item.occurrence))
                              ? 1
                              : 0,
                        ),
                        subtitle: Text(
                          'Algılanan numara: ${item.occurrence.text}',
                        ),
                        onChanged: (value) => setState(
                          () => _values[pageNumberItemKey(item.occurrence)] =
                              value ?? false,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ],
          if (footnotes.isNotEmpty) ...[
            const SizedBox(height: 12),
            settingsGroup(
              context,
              title: 'Dipnotlar',
              icon: Icons.format_list_numbered,
              children: [
                CheckboxListTile(
                  key: const ValueKey('footnotes-all'),
                  contentPadding: EdgeInsets.zero,
                  tristate: true,
                  value: selectedFootnotes == footnotes.length
                      ? true
                      : selectedFootnotes == 0
                      ? false
                      : null,
                  title: const Text('Bulunan dipnotları sesli okumada atla'),
                  onChanged: (_) => setState(() {
                    final select = selectedFootnotes != footnotes.length;
                    for (final candidate in footnotes) {
                      _values[candidate.decision.key] = select;
                    }
                  }),
                ),
                ExpansionTile(
                  key: const ValueKey('footnotes-review'),
                  tilePadding: EdgeInsets.zero,
                  title: _labelWithNew(
                    context,
                    'Bulunanları incele',
                    newFootnoteCount,
                    showCount: true,
                  ),
                  children: [
                    for (final candidate in footnotes)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _values[candidate.decision.key] ?? false,
                        title: _labelWithNew(
                          context,
                          '${candidate.occurrences.first.pageNumber}. sayfa',
                          newKeys.contains(candidate.decision.key) ? 1 : 0,
                        ),
                        subtitle: Text(_footnoteText(candidate)),
                        onChanged: (value) => setState(
                          () =>
                              _values[candidate.decision.key] = value ?? false,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ],
          if (widget.showUnverified && unverified.isNotEmpty) ...[
            const SizedBox(height: 12),
            settingsGroup(
              context,
              title: 'Önceki seçimler',
              icon: Icons.history,
              children: [
                const Text('Bu seçimler şu anda uygulanmıyor.'),
                for (final decision in unverified)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(decision.label),
                    trailing: IconButton(
                      tooltip: 'Onayı geri al',
                      icon: const Icon(Icons.undo),
                      onPressed: () =>
                          setState(() => _values[decision.key] = false),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Vazgeç'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop([
            for (final candidate in widget.candidates)
              HeaderDecision(
                key: candidate.decision.key,
                kind: candidate.decision.kind,
                label: candidate.decision.label,
                // Page-number groups only mark "reviewed"; each number has
                // its own decision, so new numbers are never applied blindly.
                excluded: candidate.decision.kind == 'page_number'
                    ? false
                    : _values[candidate.decision.key] ?? false,
              ),
            for (final item in numbers)
              HeaderDecision(
                key: pageNumberItemKey(item.occurrence),
                kind: 'page_number',
                label: 'Sayfa numarası: ${item.occurrence.text}',
                excluded: _numberSelected(item.candidate, item.occurrence),
              ),
            if (widget.showUnverified)
              for (final decision in widget.decisions)
                if (!candidateKeys.contains(decision.key) &&
                    decision.excluded &&
                    _values[decision.key] == false)
                  HeaderDecision(
                    key: decision.key,
                    kind: decision.kind,
                    label: decision.label,
                    excluded: false,
                  ),
          ]),
          child: const Text('Kaydet'),
        ),
      ],
    );
  }

  List<int> _pageNumbers(HeaderCandidate candidate) {
    final numbers =
        candidate.occurrences
            .map((occurrence) => occurrence.pageNumber)
            .toSet()
            .toList()
          ..sort();
    return numbers;
  }

  String _examples(HeaderCandidate candidate) {
    final occurrences = [...candidate.occurrences]
      ..sort((a, b) => a.pageNumber.compareTo(b.pageNumber));
    return occurrences
        .take(3)
        .map(
          (occurrence) => '${occurrence.pageNumber}. sayfa: ${occurrence.text}',
        )
        .join(' • ');
  }
}
