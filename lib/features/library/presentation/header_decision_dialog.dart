import 'package:material_ui/material_ui.dart';

import '../data/page_ocr_layout.dart';
import '../data/repeated_header_detector.dart';

class HeaderDecisionDialog extends StatefulWidget {
  const HeaderDecisionDialog({
    super.key,
    required this.candidates,
    required this.decisions,
    this.title = 'Tekrarlanan üst satırlar',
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

  @override
  Widget build(BuildContext context) {
    final candidateKeys = widget.candidates
        .map((candidate) => candidate.decision.key)
        .toSet();
    final unverified = widget.decisions
        .where(
          (decision) =>
              !candidateKeys.contains(decision.key) && decision.excluded,
        )
        .toList();
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.description),
            const SizedBox(height: 8),
            if (widget.candidates.isEmpty)
              const Text('Tekrar eden bir üst satır bulunamadı.')
            else
              for (final candidate in widget.candidates)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _values[candidate.decision.key] ?? false,
                  title: Text(candidate.decision.label),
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
            if (widget.showUnverified && unverified.isNotEmpty) ...[
              const Divider(),
              const Text('Önceki seçimler şu anda uygulanmıyor:'),
              for (final decision in unverified)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(decision.label),
                  subtitle: const Text('Bu satır artık başka sayfalarda yok.'),
                  trailing: IconButton(
                    tooltip: 'Onayı geri al',
                    icon: const Icon(Icons.undo),
                    onPressed: () =>
                        setState(() => _values[decision.key] = false),
                  ),
                ),
            ],
          ],
        ),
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
                excluded: _values[candidate.decision.key] ?? false,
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
