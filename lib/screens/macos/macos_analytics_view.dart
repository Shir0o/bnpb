import 'package:flutter/material.dart';

import '../../repositories/analytics_repository.dart';
import '../analytics_page.dart' show FollowUpRemindersCard, PeriodReviewCard;

/// Desktop "Analytics" section: the period review entry point and pending
/// follow-ups, sharing the mobile `AnalyticsPage` cards.
class MacOSAnalyticsView extends StatefulWidget {
  const MacOSAnalyticsView({super.key});

  @override
  State<MacOSAnalyticsView> createState() => _MacOSAnalyticsViewState();
}

class _MacOSAnalyticsViewState extends State<MacOSAnalyticsView> {
  final AnalyticsRepository _repository = AnalyticsRepository();

  AnalyticsSummary? _summary;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    AnalyticsSummary? summary;
    try {
      summary = await _repository.buildSummary(rangeEnd: DateTime.now());
    } catch (_) {
      summary = null;
    }
    if (!mounted) return;
    setState(() {
      _summary = summary;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final summary = _summary;

    return Container(
      color: colorScheme.surface,
      child: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(34, 26, 34, 40),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Analytics',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 27,
                          color: colorScheme.onSurface,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 18),
                      const PeriodReviewCard(),
                      const SizedBox(height: 22),
                      Text(
                        'Follow-up reminders',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (summary == null)
                        Text(
                          'Could not load analytics.',
                          style: TextStyle(color: colorScheme.error),
                        )
                      else
                        FollowUpRemindersCard(summary: summary),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
