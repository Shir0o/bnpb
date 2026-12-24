import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../main.dart' show CrispColorScheme;
import '../repositories/analytics_repository.dart';
import '../widgets/skeleton_loader.dart';
import '../widgets/hide_on_scroll_scaffold.dart';
import 'review_page.dart';

/// Insights tab: the period review entry point and pending follow-ups.
class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({super.key});

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage>
    with AutomaticKeepAliveClientMixin {
  final AnalyticsRepository _repository = AnalyticsRepository();

  AnalyticsSummary? _summary;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    setState(() {
      _isLoading = true;
    });
    final stopwatch = Stopwatch()..start();

    AnalyticsSummary? summary;
    try {
      summary = await _repository.buildSummary(rangeEnd: DateTime.now());
    } catch (_) {
      // Surface the error state instead of leaving the page spinning.
    }

    final elapsed = stopwatch.elapsedMilliseconds;
    if (elapsed < 300) {
      await Future.delayed(Duration(milliseconds: 300 - elapsed));
    }

    if (!mounted) return;
    setState(() {
      _summary = summary;
      _isLoading = false;
    });
  }

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colorScheme = Theme.of(context).colorScheme;
    final double screenWidth = MediaQuery.of(context).size.width;
    final bool isSmallScreen = screenWidth < 390;
    final double titleSize = isSmallScreen ? 26.0 : 34.0;

    return HideOnScrollScaffold(
      appBar: AppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            'Analytics',
            style: TextStyle(
              fontSize: titleSize,
              fontWeight: FontWeight.w800,
              color: colorScheme.onSurface,
              letterSpacing: -0.6,
            ),
          ),
        ),
        centerTitle: false,
        elevation: 0,
        backgroundColor: Colors.transparent,
        toolbarHeight: 64,
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const _AnalyticsSkeleton(key: ValueKey('loading'));
    }

    final summary = _summary;
    if (summary == null) {
      return const Center(
        key: ValueKey('error'),
        child: Text('Unable to load analytics.'),
      );
    }

    return RefreshIndicator(
      key: const ValueKey('content'),
      onRefresh: _loadSummary,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
        children: [
          const PeriodReviewCard(),
          const SizedBox(height: 16),
          FollowUpRemindersCard(summary: summary),
        ],
      ),
    );
  }
}

/// Opens the period review.
class PeriodReviewCard extends StatelessWidget {
  const PeriodReviewCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.surfaceContainerHighest),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const ReviewPage()));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.bar_chart_rounded,
                  color: colorScheme.primary,
                  size: 19,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Period review',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Month, semester, year — who actually moved',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: colorScheme.outline,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 16,
                color: colorScheme.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Contacts with a pending follow-up, longest gap first.
class FollowUpRemindersCard extends StatelessWidget {
  const FollowUpRemindersCard({super.key, required this.summary});

  final AnalyticsSummary summary;

  @override
  Widget build(BuildContext context) {
    final gaps =
        summary.contactGaps.where((gap) => gap.hasFollowUp).take(6).toList();
    if (gaps.isEmpty) {
      return const _EmptyAnalyticsCard(
        title: 'Follow-up reminders',
        message: 'No pending follow-ups. Add a follow-up date when logging '
            'an interaction to see reminders here.',
      );
    }

    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colorScheme.surfaceContainerHighest),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Follow-up reminders',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            ...gaps.map((gap) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Icon(
                      gap.hasNeverInteracted
                          ? Icons.new_releases_outlined
                          : Icons.hourglass_bottom_rounded,
                      color: gap.hasNeverInteracted
                          ? colorScheme.error
                          : colorScheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            gap.contactName,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            gap.hasNeverInteracted
                                ? 'No interactions logged yet'
                                : 'Last contact ${DateFormat.yMMMd().format(gap.lastInteractionAt!)}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      _formatGap(gap.gap),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: gap.hasNeverInteracted
                            ? colorScheme.error
                            : colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  static String _formatGap(Duration? gap) {
    if (gap == null) {
      return '—';
    }
    if (gap.inDays >= 1) {
      return '${gap.inDays}d';
    }
    if (gap.inHours >= 1) {
      return '${gap.inHours}h';
    }
    return '${math.max(1, gap.inMinutes)}m';
  }
}

class _EmptyAnalyticsCard extends StatelessWidget {
  const _EmptyAnalyticsCard({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colorScheme.surfaceContainerHighest),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              message,
              style: TextStyle(fontSize: 14, color: colorScheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnalyticsSkeleton extends StatelessWidget {
  const _AnalyticsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonLoader(
      child: ListView(
        padding: const EdgeInsets.all(16),
        physics: const NeverScrollableScrollPhysics(),
        children: const [
          SkeletonBox(height: 72), // Period review
          SizedBox(height: 16),
          SkeletonBox(height: 280), // Follow-up reminders
        ],
      ),
    );
  }
}
